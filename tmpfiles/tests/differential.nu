#!/usr/bin/env nu
# Differential test runner: compare typed-tmpfiles.nix verdicts against real
# `systemd-tmpfiles --dry-run --create --remove --clean --boot --graceful`.

def main [
  cases_path?: path   # Path to JSON file of differential test cases (optional when run standalone)
  report_path?: path  # Optional path to write summary report
]: nothing -> nothing {
  let cases = if $cases_path != null {
    open $cases_path
  } else {
    let repo = ($env.FILE_PWD | path dirname | path expand)
    let expr = $"
      let
        flake = builtins.getFlake \"($repo)\";
        pkgs = flake.inputs.nixpkgs;
      in import \"($repo)/tests/differential-cases.nix\" { lib = pkgs.lib; }
    "
    ^nix eval --impure --json --expr $expr | from json
  }

  let tmp = (mktemp --directory)
  let root_dir = ($tmp | path join "root")
  mkdir ($root_dir | path join "etc")
  "0123456789abcdef0123456789abcdef\n" | save --force ($root_dir | path join "etc" "machine-id")

  let disagreements = try {
    mut found = []
    for case in $cases {
      let conf_path = ($tmp | path join $"($case.name).conf")
      ($case.text + "\n") | save --force $conf_path

      let proc = (
        ^systemd-tmpfiles
          --dry-run
          --create
          --remove
          --clean
          --boot
          --graceful
          $"--root=($root_dir)"
          $conf_path
        | complete
      )
      # Exit 0 = clean; exit 73 (EX_CANTCREAT) = config parsed cleanly (`invalid_config == false`)
      # but dry-run hit a missing parent directory in the empty temp root.
      # Exit 65 (EX_DATAERR) or other non-zero codes mean systemd-tmpfiles rejected the config.
      let systemd_valid = ($proc.exit_code == 0 or $proc.exit_code == 73)
      let our_valid = $case.ourValid

      if $systemd_valid != $our_valid {
        let kind = if (not $our_valid) and $systemd_valid { "TOO STRICT " } else { "TOO LENIENT" }
        let detail = if (not $our_valid) {
          $case.ourErrors | str join "; "
        } else {
          $proc.stderr | str trim | str replace --all "\n" " | "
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
