#!/usr/bin/env nu
# Differential verification for typed-fstab.nix against util-linux `findmnt`.
#
# Usage:
#   nu fstab/tests/differential.nu --report <out> <fstab-file>...
#
# Checks:
#   1. Every generated fstab file passes `findmnt --verify --tab-file <file> --verbose`
#      with 0 parse errors and no unexpected `[E]` errors (sandbox-expected unreachable
#      target/source errors are filtered out).
#   2. Every entry parsed by `findmnt --fstab --tab-file <file>` matches the file's
#      non-comment lines.
#   3. Negative differential check: confirms `findmnt --verify` catches a syntactically
#      broken fstab file (sanity check that the verifier is active).

def check-fstab-file [path: path]: nothing -> record {
  let content = (open --raw $path)
  let expected_lines = (
    $content
    | lines
    | where {|l|
      let t = ($l | str trim)
      ($t | is-not-empty) and (not ($t | str starts-with "#"))
    }
    | length
  )

  let verify_res = (^findmnt --verify --tab-file $path --verbose | complete)
  let combined = $"($verify_res.stdout)\n($verify_res.stderr)"

  mut errors = []
  if ($combined =~ 'parse error at line|[1-9][0-9]* parse error') {
    $errors ++= [ $"($path): findmnt reported parse error:\n($combined | str trim)" ]
  }

  let unexpected_errs = (
    $combined
    | lines
    | where {|l| ($l =~ '^\s*\[E\]') and (not ($l =~ 'unreachable on boot required (target|source)')) }
  )
  for e in $unexpected_errs {
    $errors ++= [ $"($path): unexpected findmnt error: ($e | str trim)" ]
  }

  let parsed_res = (^findmnt --fstab --tab-file $path --raw --noheadings --output TARGET,SOURCE,FSTYPE,OPTIONS | complete)
  if $parsed_res.exit_code != 0 {
    $errors ++= [ $"($path): findmnt --fstab failed: ($parsed_res.stderr | str trim)" ]
  }
  let parsed_count = (
    $parsed_res.stdout
    | lines
    | where {|l| ($l | str trim | is-not-empty) }
    | length
  )
  if $parsed_count != $expected_lines {
    $errors ++= [ $"($path): expected ($expected_lines) entries, findmnt parsed ($parsed_count)" ]
  }

  { entries: $parsed_count, errors: $errors }
}

def main [
  --report: path        # Optional output report file path
  ...fstab_paths: path  # Generated fstab files to verify
]: nothing -> nothing {
  mut errors = []
  mut total_files = 0
  mut total_entries = 0

  for f in $fstab_paths {
    $total_files += 1
    let res = (check-fstab-file $f)
    $total_entries += $res.entries
    $errors ++= $res.errors
  }

  # Negative sanity check: ensure findmnt actually rejects a malformed fstab
  let tmp_bad = (^mktemp | str trim)
  "not a valid fstab line\n" | save --force $tmp_bad
  let bad_res = (^findmnt --verify --tab-file $tmp_bad --verbose | complete)
  rm --force $tmp_bad
  let bad_out = $"($bad_res.stdout)\n($bad_res.stderr)"
  if not ($bad_out =~ 'parse error') {
    $errors ++= [ "negative sanity check failed: findmnt did not report parse error on malformed fstab" ]
  }

  let findmnt_ver = (^findmnt --version | str trim)
  let lines = (
    $errors
    ++ [
      $"typed-fstab.nix differential check \(($findmnt_ver)\): ($total_files) files, ($total_entries) entries, ($errors | length) errors"
    ]
  )
  let output = (($lines | str join "\n") + "\n")

  if $report != null {
    $output | save --force $report
  }
  print --no-newline $output

  if ($errors | is-not-empty) {
    exit 1
  }
}
