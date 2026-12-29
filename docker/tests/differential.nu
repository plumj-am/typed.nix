#!/usr/bin/env nu
# Differential test runner: compare typed-docker.nix verdicts against real
# `dockerd --validate --config-file`.

def main [
  cases_path: path    # Path to JSON file of differential test cases
  report_path?: path  # Optional path to write summary report
]: nothing -> nothing {
  let cases = (open --raw $cases_path | from json)
  let tmp = (mktemp --directory)

  let disagreements = try {
    mut found = []
    for case in $cases {
      let our_valid = $case.ourValid
      let cfg_file = ($tmp | path join $"($case.name).json")
      $case.json | save --force $cfg_file

      let proc = (^dockerd --validate --config-file $cfg_file | complete)
      let docker_valid = ($proc.exit_code == 0)

      if $docker_valid != $our_valid {
        let tag = if (not $our_valid) and $docker_valid { "TOO STRICT " } else { "TOO LENIENT" }
        let detail = if (not $our_valid) {
          $case.ourErrors | str join "; "
        } else {
          ($proc.stderr + $proc.stdout) | str trim | str replace --all "\n" " | "
        }
        $found ++= [ $"($tag) [($case.name)]: ($detail)" ]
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
