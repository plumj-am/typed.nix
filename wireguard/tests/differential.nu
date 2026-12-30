#!/usr/bin/env nu
# Differential test runner: compare typed-wireguard.nix verdicts against real
# `wg-quick strip` + `wg setconf` parsing.

def prepare-wg-quick [work_dir: path]: nothing -> path {
  let wg_quick_bin = (which wg-quick | get 0.path)
  let bin_dir = ($wg_quick_bin | path dirname)
  let wrapped = ($bin_dir | path join ".wg-quick-wrapped")
  let src = if ($wrapped | path exists) { $wrapped } else { $wg_quick_bin }

  let dst = ($work_dir | path join "wg-quick-strip")
  open --raw $src
  | str replace "# ~~ function override insertion point ~~" "auto_su() { :; }"
  | save --force $dst
  ^chmod +x $dst
  $dst
}

def check-upstream [wg_quick_strip: path, work_dir: path, iface: string, text: string]: nothing -> record {
  let conf_path = ($work_dir | path join $"($iface).conf")
  $text | save --force $conf_path
  ^chmod 600 $conf_path

  let strip_proc = (^$wg_quick_strip strip $conf_path | complete)
  if $strip_proc.exit_code != 0 {
    return {
      valid: false
      detail: ($strip_proc.stderr | str trim | str replace --all "\n" " | ")
    }
  }

  let stripped_path = ($work_dir | path join $"($iface).stripped.conf")
  $strip_proc.stdout | save --force $stripped_path

  let wg_proc = (
    with-env { WG_ENDPOINT_RESOLUTION_RETRIES: "0" } {
      ^wg setconf $iface $stripped_path | complete
    }
  )
  let stderr = ($wg_proc.stderr | str trim)
  let valid = ($wg_proc.exit_code == 0) or ($stderr | str contains "Unable to modify interface")

  {
    valid: $valid
    detail: ($stderr | str replace --all "\n" " | ")
  }
}

def main [
  cases_path?: path   # Path to JSON file of differential test cases
  report_path?: path  # Optional path to write summary report
]: nothing -> nothing {
  let cases = if $cases_path != null {
    open $cases_path
  } else {
    let repo = ($env.FILE_PWD | path dirname | path dirname | path expand)
    let expr = $"
      let
        flake = builtins.getFlake \"($repo)\";
        pkgs = flake.inputs.nixpkgs;
      in import \"($repo)/wireguard/tests/differential-cases.nix\" { lib = pkgs.lib; }
    "
    ^nix eval --impure --json --expr $expr | from json
  }

  let tmp = (mktemp --directory)

  let disagreements = try {
    let wg_quick_strip = (prepare-wg-quick $tmp)
    mut found = []

    for case in $cases {
      let case_dir = ($tmp | path join $case.name)
      mkdir $case_dir

      let upstream = (check-upstream $wg_quick_strip $case_dir $case.interfaceName $case.text)
      let our_valid = $case.ourValid

      if $upstream.valid != $our_valid {
        let kind = if (not $our_valid) and $upstream.valid { "TOO STRICT " } else { "TOO LENIENT" }
        let detail = if (not $our_valid) {
          $case.ourErrors | str join "; "
        } else {
          $upstream.detail
        }
        $found ++= [$"($kind) [($case.name)]: ($detail)"]
      }
    }
    $found
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }

  rm --recursive --force $tmp

  let summary = $"($cases | length) differential cases: ($disagreements | length) disagreements"
  let output = (($disagreements ++ [$summary] | str join "\n") + "\n")

  if $report_path != null {
    $output | save --force $report_path
  }
  print --no-newline $output

  if ($disagreements | is-not-empty) {
    exit 1
  }
}
