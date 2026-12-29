#!/usr/bin/env nu
# Differential test runner: compare typed-openssh.nix verdicts against real `sshd -t`.

def main [
  cases_path: path  # Path to JSON file of differential test cases
  report_path?: path # Optional path to write summary report
]: nothing -> nothing {
  let cases = (open $cases_path)
  let tmp = (mktemp --directory)

  let disagreements = try {
    let hostkey = ($tmp | path join "ssh_host_ed25519_key")
    ^ssh-keygen -t ed25519 -N "" -f $hostkey -q

    mut found = []
    for case in $cases {
      let cfg_path = ($tmp | path join $"($case.name).conf")
      $case.text | save --force $cfg_path

      let proc = (^sshd -t -f $cfg_path -h $hostkey | complete)
      let sshd_valid = ($proc.exit_code == 0)
      let our_valid = $case.ourValid

      if $sshd_valid != $our_valid {
        let kind = if (not $our_valid) and $sshd_valid { "TOO STRICT " } else { "TOO LENIENT" }
        let detail = if (not $our_valid) {
          $case.ourErrors | str join "; "
        } else {
          $proc.stderr | str trim | str replace --all "\n" " | "
        }
        $found ++= [ $"($kind) [($case.name)]: ($detail)" ]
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
