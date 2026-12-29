#!/usr/bin/env nu
# Differential test runner: compare typed-nginx.nix verdicts against real `nginx -t`.

def inject-sandbox-access-log [text: string, log_path: string]: nothing -> string {
  let has_http_access_log = (
    $text | lines | any {|l| $l =~ '^  access_log ' }
  )
  if ($text | str contains "http {") and (not $has_http_access_log) {
    $text | str replace "http {" $"http {\n  access_log ($log_path);"
  } else {
    $text
  }
}

def main [
  cases_path: path   # Path to JSON file of differential test cases
  report_path?: path # Optional path to write summary report
]: nothing -> nothing {
  let cases = (open $cases_path)
  let tmp = (mktemp --directory)

  let disagreements = try {
    mkdir ($tmp | path join "logs")
    let error_log = ($tmp | path join "logs" "error.log")
    let access_log = ($tmp | path join "logs" "access.log")
    let pid_file = ($tmp | path join "nginx.pid")

    mut found = []
    for case in $cases {
      let cfg_path = ($tmp | path join $"($case.name).conf")
      let test_text = (inject-sandbox-access-log $case.text $access_log)
      $test_text | save --force $cfg_path

      let proc = (^nginx -t -c $cfg_path -p $tmp -e $error_log -g $"pid ($pid_file);" | complete)
      let nginx_valid = ($proc.exit_code == 0)
      let our_valid = $case.ourValid

      if $nginx_valid != $our_valid {
        let kind = if (not $our_valid) and $nginx_valid { "TOO STRICT " } else { "TOO LENIENT" }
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
