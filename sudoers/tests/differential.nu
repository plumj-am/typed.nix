#!/usr/bin/env nu
# Differential test runner: compare typed-sudoers.nix verdicts against real
# `visudo --check --strict --file`.

def main [
  cases_path?: path   # Path to JSON file of differential test cases (optional when run standalone)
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
      in import \"($repo)/sudoers/tests/differential-cases.nix\" { lib = pkgs.lib; }
    "
    ^nix eval --impure --json --expr $expr | from json
  }

  let tmp = (mktemp --directory)

  let disagreements = try {
    mut found = []
    for case in $cases {
      let cfg_path = ($tmp | path join $"($case.name).sudoers")
      $case.text | save --force $cfg_path

      let proc = (^visudo --check --strict --file $cfg_path | complete)
      let visudo_valid = ($proc.exit_code == 0)
      let our_valid = $case.ourValid

      if $visudo_valid != $our_valid {
        let kind = if (not $our_valid) and $visudo_valid { "TOO STRICT " } else { "TOO LENIENT" }
        let detail = if (not $our_valid) {
          $case.ourErrors | str join "; "
        } else {
          let err_text = if ($proc.stderr | str trim | is-not-empty) { $proc.stderr } else { $proc.stdout }
          $err_text | str trim | str replace --all "\n" " | "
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
