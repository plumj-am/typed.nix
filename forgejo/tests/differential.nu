#!/usr/bin/env nu
# Differential test runner: compare typed-forgejo.nix verdicts against the real
# `forgejo` binary's INI loader (`forgejo doctor check --list`).

def main [
  cases_path: path    # Path to JSON file of differential test cases
  report_path?: path  # Optional path to write summary report
]: nothing -> nothing {
  let cases = (open --raw $cases_path | from json)
  let tmp = (mktemp --directory)
  let work_dir = ($tmp | path join "work")
  mkdir $work_dir

  let disagreements = try {
    mut found = []
    for case in $cases {
      let our_valid = $case.ourValid
      let ini_path = ($tmp | path join $"($case.name).ini")
      $case.text | save --force $ini_path

      let proc = (^forgejo --work-path $work_dir --config $ini_path doctor check --list | complete)
      let fj_valid = ($proc.exit_code == 0)

      if $fj_valid != $our_valid {
        let tag = if (not $our_valid) and $fj_valid { "TOO STRICT " } else { "TOO LENIENT" }
        let detail = if (not $our_valid) {
          $case.ourErrors | str join "; "
        } else {
          ($"($proc.stdout)\n($proc.stderr)" | str trim | str replace --all "\n" " | ")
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
