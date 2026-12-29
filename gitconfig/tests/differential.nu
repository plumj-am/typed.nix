#!/usr/bin/env nu
# Differential test runner: compare typed-gitconfig.nix verdicts against real
# `git config --file <file> --list` and `git config --file <file> --type=<type>`.

def main [
  cases_path: path    # Path to JSON file of differential test cases
  report_path?: path  # Optional path to write summary report
]: nothing -> nothing {
  let cases = (open --raw $cases_path | from json)
  let tmp = (mktemp --directory)

  let disagreements = try {
    mut found = []
    for case in $cases {
      let cfg_file = ($tmp | path join $"($case.name).gitconfig")
      $case.text | save --force $cfg_file

      let proc = if $case.kind == "list" {
        ^git config --file $cfg_file --list | complete
      } else if $case.kind == "type" {
        ^git config --file $cfg_file $"--type=($case.gitType)" $case.key | complete
      } else {
        error make { msg: $"unknown case kind: ($case.kind)" }
      }

      let git_valid = ($proc.exit_code == 0)
      let our_valid = $case.ourValid

      if $git_valid != $our_valid {
        let tag = if (not $our_valid) and $git_valid { "TOO STRICT " } else { "TOO LENIENT" }
        let detail = if (not $our_valid) {
          $case.ourErrors | str join "; "
        } else {
          $proc.stderr | str trim | str replace --all "\n" " | "
        }
        $found ++= [ $"($tag) [($case.kind):($case.name)]: ($detail)" ]
      }
    }
    $found
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }

  rm --recursive --force $tmp

  let summary = $"($cases | length) differential cases: ($disagreements | length) disagreements"
  let output = (($disagreements ++ [ $summary ] | str join "\n") + "\n")

  if $report_path != null {
    $output | save --force $report_path
  }
  print --no-newline $output

  if ($disagreements | is-not-empty) {
    exit 1
  }
}
