#!/usr/bin/env nu
# Differential test runner: compare typed-valkey.nix verdicts against real
# `valkey-server`.

def main [
  cases_path: path    # Path to JSON file of differential test cases
  report_path?: path  # Optional path to write summary report
]: nothing -> nothing {
  let cases = (open --raw $cases_path | from json)
  let tmp = (mktemp --directory)
  let work_dir = ($tmp | path join "data")
  mkdir $work_dir

  let disagreements = try {
    mut found = []
    for case in $cases {
      let our_valid = $case.ourValid
      let conf_file = ($tmp | path join $"($case.name).conf")
      $case.text | save --force $conf_file

      let proc = (
        ^valkey-server $conf_file
          --port 0
          --tls-port 0
          --unixsocket ""
          --dir $work_dir
          --daemonize no
          --supervised no
          --logfile ""
          --pidfile ""
          --bind ""
          --cluster-enabled no
          --syslog-enabled no
          --requirepass ""
          --aclfile ""
          --replicaof no one
        | complete
      )

      let combined = $"($proc.stdout)\n($proc.stderr)"
      let valkey_valid = ($combined | str contains "Configuration loaded")

      if $valkey_valid != $our_valid {
        let tag = if (not $our_valid) and $valkey_valid { "TOO STRICT " } else { "TOO LENIENT" }
        let detail = if (not $our_valid) {
          $case.ourErrors | str join "; "
        } else {
          $combined
          | lines
          | where {|l| ($l | str trim | is-not-empty) }
          | last 4
          | str join " | "
        }
        $found = ($found | append $"($tag) [($case.name)]: ($detail)")
      }
    }
    $found
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }

  rm --recursive --force $tmp

  let summary = $"($cases | length) differential cases: ($disagreements | length) disagreements"
  let output = (($disagreements | append $summary | str join "\n") + "\n")

  if $report_path != null {
    $output | save --force $report_path
  }
  print --no-newline $output

  if ($disagreements | is-not-empty) {
    exit 1
  }
}
