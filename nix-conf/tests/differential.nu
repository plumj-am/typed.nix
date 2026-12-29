#!/usr/bin/env nu
# Differential test suite: compare typed-nix-conf.nix eval-time verdicts against the
# real `nix` binary (`nix config show`).

const CASES = [
  {
    label: "valid standard config"
    expr: '{ experimental-features = [ "nix-command" "flakes" ]; max-jobs = "auto"; cores = 0; sandbox = true; accept-flake-config = true; min-free = "1G"; sandbox-dev-shm-size = "50%"; }'
    expect_ours: true
    expect_real: true
  }
  {
    label: "valid extra-substituters"
    expr: '{ extra-substituters = [ "https://cache.nixos.org" ]; extra-trusted-public-keys = [ "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=" ]; }'
    expect_ours: true
    expect_real: true
  }
  {
    label: "valid sandbox relaxed + eval-profiler + lint"
    expr: '{ sandbox = "relaxed"; eval-profiler = "flamegraph"; lint-url-literals = "warn"; use-cgroups = true; }'
    expect_ours: true
    expect_real: true
  }
  {
    label: "unknown setting"
    expr: '{ bogus-setting = 1; }'
    expect_ours: false
    expect_real: false
  }
  {
    label: "extra-* on scalar setting"
    expr: '{ extra-max-jobs = 4; }'
    expect_ours: false
    expect_real: false
  }
  {
    label: "invalid sandbox value"
    expr: '{ sandbox = "maybe"; }'
    expect_ours: false
    expect_real: false
  }
  {
    label: "invalid max-jobs value"
    expr: '{ max-jobs = "nope"; }'
    expect_ours: false
    expect_real: false
  }
  {
    label: "invalid size suffix GiB"
    expr: '{ min-free = "1GiB"; }'
    expect_ours: false
    expect_real: false
  }
  {
    label: "invalid eval-profiler"
    expr: '{ eval-profiler = "bogus"; }'
    expect_ours: false
    expect_real: false
  }
  {
    label: "invalid lint-url-literals"
    expr: '{ lint-url-literals = "bogus"; }'
    expect_ours: false
    expect_real: false
  }
  {
    label: "unknown experimental feature"
    expr: '{ experimental-features = [ "not-a-real-feature" ]; }'
    expect_ours: false
    expect_real: false
  }
  {
    label: "missing experimental feature gate (accept-flake-config)"
    expr: '{ accept-flake-config = true; }'
    expect_ours: false
    expect_real: false
  }
]

const BAD_MARKERS = [
  "warning: unknown setting"
  "warning: unknown experimental feature"
  "warning: Ignoring setting"
  "error:"
]

def eval-typed-nix-conf [repo: path, attrset_expr: string]: nothing -> record {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo)\";
      r = \(flake.lib.nix-conf.forVersion \"2.37\"\).checkConfig \(($attrset_expr)\);
    in {
      ok = r.errors == [];
      errors = r.errors;
      warnings = r.warnings;
      text = r.text;
      rawText = builtins.concatStringsSep \"\" \(
        builtins.map \(k: \"\${k} = \${
          let v = \(($attrset_expr)\).\${k}; in
          if builtins.isBool v then \(if v then \"true\" else \"false\"\)
          else if builtins.isList v then builtins.concatStringsSep \" \" \(map toString v\)
          else toString v
        }\\n\"\) \(builtins.attrNames \(($attrset_expr)\)\)
      \);
    }
  "
  ^nix eval --impure --json --expr $expr | from json
}

def check-real-nix [conf_text: string]: nothing -> record<ok: bool, stderr: string> {
  let conf_path = (mktemp --suffix .conf)
  let result = try {
    $conf_text | save --force $conf_path
    let res = (
      with-env { NIX_CONF_DIR: "/nonexistent", NIX_USER_CONF_FILES: $conf_path } {
        ^nix --extra-experimental-features nix-command config show | complete
      }
    )
    let stderr = ($res.stderr | str trim)
    let has_marker = ($BAD_MARKERS | any {|m| $stderr | str contains $m })
    let has_problem = ($res.exit_code != 0) or $has_marker
    { ok: (not $has_problem), stderr: $stderr }
  } catch {|err|
    rm --force $conf_path
    error make $err
  }
  rm --force $conf_path
  $result
}

def main []: nothing -> nothing {
  let repo = ($env.FILE_PWD | path dirname | path dirname | path expand)
  mut failures = []

  for case in $CASES {
    let ours = (eval-typed-nix-conf $repo $case.expr)
    let conf_text = ($ours.text | default $ours.rawText)
    let real = (check-real-nix $conf_text)

    if $ours.ok != $case.expect_ours or $real.ok != $case.expect_real or $ours.ok != $real.ok {
      $failures ++= [
        $"FAIL [($case.label)]: ours=($ours.ok) \(expected ($case.expect_ours), errors=($ours.errors | to json --raw)\), real=($real.ok) \(expected ($case.expect_real), stderr=($real.stderr)\)"
      ]
    } else {
      let status = (
        (if $ours.ok { "PASS (valid)" } else { "PASS (rejected by both)" })
        | fill --alignment left --width 25
      )
      print $"  ($status) ($case.label)"
    }
  }

  let total = ($CASES | length)
  let passed = ($total - ($failures | length))
  print $"\nDifferential test summary: ($passed)/($total) passed"

  if ($failures | is-not-empty) {
    for f in $failures {
      print --stderr $f
    }
    exit 1
  }
}
