#!/usr/bin/env nu
# Differential test runner: compare typed-postgres.nix verdicts against real
# PostgreSQL 17 (`postgres -D ... -C config_file` for postgresql.conf and
# `pg_hba_file_rules` for pg_hba.conf).

def main [
  cases_path: path    # Path to JSON file of differential test cases
  report_path?: path  # Optional path to write summary report
]: nothing -> nothing {
  let cases = (open --raw $cases_path | from json)
  let tmp = (mktemp --directory)
  let pgdata = ($tmp | path join "pgdata")
  let sockdir = ($tmp | path join "sock")
  let logfile = ($tmp | path join "pg.log")
  mkdir $sockdir

  let has_hba_cases = ($cases | any {|c| $c.kind == "hba" })

  let disagreements = try {
    if $has_hba_cases {
      let init = (^initdb --pgdata $pgdata --auth trust --no-sync --username postgres | complete)
      if $init.exit_code != 0 {
        error make { msg: $"initdb failed: ($init.stderr)" }
      }
      let start = (^pg_ctl --pgdata $pgdata --options $"-k ($sockdir) -c listen_addresses=''" --log $logfile start | complete)
      if $start.exit_code != 0 {
        error make { msg: $"pg_ctl start failed: ($start.stderr)" }
      }
    }

    mut found = []
    for case in $cases {
      let our_valid = $case.ourValid

      if $case.kind == "conf" {
        let case_dir = ($tmp | path join $"conf_($case.name)")
        mkdir $case_dir
        $case.text | save --force ($case_dir | path join "postgresql.conf")

        let proc = (^postgres -D $case_dir -C config_file | complete)
        let pg_valid = ($proc.exit_code == 0)

        if $pg_valid != $our_valid {
          let tag = if (not $our_valid) and $pg_valid { "TOO STRICT " } else { "TOO LENIENT" }
          let detail = if (not $our_valid) {
            $case.ourErrors | str join "; "
          } else {
            $proc.stderr | str trim | str replace --all "\n" " | "
          }
          $found ++= [ $"($tag) [conf:($case.name)]: ($detail)" ]
        }
      } else if $case.kind == "hba" {
        $case.text | save --force ($pgdata | path join "pg_hba.conf")
        let proc = (
          ^psql --host $sockdir --username postgres --dbname postgres --tuples-only --no-align --command
            "SELECT COALESCE(string_agg('line ' || line_number || ': ' || error, ' | '), '') FROM pg_hba_file_rules WHERE error IS NOT NULL AND error NOT LIKE '%cannot match because SSL is disabled%' AND error NOT LIKE '%GSSAPI%';"
          | complete
        )
        if $proc.exit_code != 0 {
          error make { msg: $"psql failed on case ($case.name): ($proc.stderr)" }
        }
        let err_out = ($proc.stdout | str trim)
        let pg_valid = ($err_out == "")

        if $pg_valid != $our_valid {
          let tag = if (not $our_valid) and $pg_valid { "TOO STRICT " } else { "TOO LENIENT" }
          let detail = if (not $our_valid) {
            $case.ourErrors | str join "; "
          } else {
            $err_out
          }
          $found ++= [ $"($tag) [hba:($case.name)]: ($detail)" ]
        }
      } else {
        error make { msg: $"unknown case kind: ($case.kind)" }
      }
    }

    if $has_hba_cases {
      ^pg_ctl --pgdata $pgdata --mode fast --wait stop | complete | ignore
    }
    $found
  } catch {|err|
    if $has_hba_cases {
      ^pg_ctl --pgdata $pgdata --mode immediate stop | complete | ignore
    }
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
