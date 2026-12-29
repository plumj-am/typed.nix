#!/usr/bin/env nu
# Differential verification for typed-limits.nix.
#
# Checks:
#   1. Cross-checks the shipped schema JSON against upstream `linux-pam` source
#      (`modules/pam_limits/pam_limits.c`) when `--pam-src` is supplied.
#   2. Parses every provided generated `limits.conf` file using the exact
#      tokenization, domain-range, type, item, and value rules of `pam_limits.c`.
#
# Usage:
#   nu limits/tests/differential.nu --schema limits/schema/pam-1.7.4.json \
#     [--pam-src /path/to/linux-pam] [--report /path/to/out] <limits.conf> ...

def extract-c-items [c_text: string]: nothing -> list<string> {
  $c_text
  | lines
  | each {|line|
    let m = ($line | parse --regex 'strcmp\s*\(\s*lim_item\s*,\s*"([a-z0-9_]+)"\s*\)\s*==\s*0')
    if ($m | is-empty) { null } else { $m | first | get capture0 }
  }
  | compact
  | uniq
  | sort
}

def extract-c-types [c_text: string]: nothing -> list<string> {
  $c_text
  | lines
  | each {|line|
    let m = ($line | parse --regex 'strcmp\s*\(\s*lim_type\s*,\s*"([^"]+)"\s*\)\s*==\s*0')
    if ($m | is-empty) { null } else { $m | first | get capture0 }
  }
  | compact
  | uniq
}

def validate-domain [domain: string, item: string]: nothing -> string {
  if $domain == "*" {
    return ""
  }
  if $domain == "%" {
    if $item != "maxlogins" {
      return $"`%` domain only valid for maxlogins, got `($item)`"
    }
    return ""
  }
  if ($domain | str starts-with "%:") {
    if $item != "maxlogins" {
      return $"`($domain)` domain only valid for maxlogins, got `($item)`"
    }
    if ($domain | parse --regex '^%:[0-9]+$' | is-empty) {
      return $"invalid %:gid domain `($domain)`"
    }
    return ""
  }
  if ($domain | str starts-with "%") {
    if $item != "maxlogins" {
      return $"`($domain)` domain only valid for maxlogins, got `($item)`"
    }
    if ($domain | str contains ":") {
      return $"range unsupported for %group domain `($domain)`"
    }
    return ""
  }
  if ($domain | str contains ":") {
    let body = if ($domain | str starts-with "@") {
      $domain | str substring 1..
    } else {
      $domain
    }
    let m = ($body | parse --regex '^([0-9]*):([0-9]*)$')
    if ($m | is-empty) {
      return $"invalid uid/gid range `($domain)`"
    }
    let row = ($m | first)
    if ($row.capture0 | is-empty) and ($row.capture1 | is-empty) {
      return $"empty uid/gid range `($domain)`"
    }
    if ($row.capture0 | is-not-empty) and ($row.capture1 | is-not-empty) {
      if ($row.capture0 | into int) > ($row.capture1 | into int) {
        return $"inverted uid/gid range `($domain)`"
      }
    }
    return ""
  }
  ""
}

def check-limits-conf [conf_path: path, schema_data: record]: nothing -> record {
  let content = (open --raw $conf_path)
  mut entries = 0
  mut errors = []
  mut line_no = 0
  let valid_types = $schema_data.types
  let valid_items = ($schema_data.items | columns)
  let unlimited = $schema_data.unlimitedKeywords

  for line in ($content | lines) {
    $line_no += 1
    let stripped = ($line | split row "#" | first | str trim)
    if ($stripped | is-empty) {
      continue
    }
    let fields = ($stripped | split row --regex '[ \t]+')
    if ($fields | length) != 4 {
      $errors ++= [ $"($conf_path):($line_no): expected 4 fields, got ($fields | length): ($stripped)" ]
      continue
    }

    let domain = $fields.0
    let ltype = $fields.1
    let item = $fields.2
    let val = $fields.3
    $entries += 1

    if $ltype not-in $valid_types {
      $errors ++= [ $"($conf_path):($line_no): invalid type `($ltype)`" ]
    }

    if $item not-in $valid_items {
      $errors ++= [ $"($conf_path):($line_no): unknown item `($item)`" ]
      continue
    }

    let dom_err = (validate-domain $domain $item)
    if ($dom_err | is-not-empty) {
      $errors ++= [ $"($conf_path):($line_no): ($dom_err)" ]
    }

    let spec = ($schema_data.items | get $item)
    let val_lower = ($val | str lowercase)
    if $spec.parser == "rlimitUint" {
      let is_unlim = (($spec.allowUnlimited == true) and ($val_lower in $unlimited))
      let is_uint = ($val | parse --regex '^[0-9]+$' | is-not-empty)
      if (not $is_unlim) and (not $is_uint) {
        $errors ++= [ $"($conf_path):($line_no): invalid rlimit value `($val)` for `($item)`" ]
      }
    } else if $spec.parser == "intRange" {
      if ($val | parse --regex '^-?[0-9]+$' | is-empty) {
        $errors ++= [ $"($conf_path):($line_no): expected integer for `($item)`, got `($val)`" ]
      } else {
        let n = ($val | into int)
        if $n < $spec.min or $n > $spec.max {
          $errors ++= [ $"($conf_path):($line_no): value ($n) out of range [($spec.min), ($spec.max)] for `($item)`" ]
        }
      }
    } else if $spec.parser == "absPath" {
      if not ($val | str starts-with "/") {
        $errors ++= [ $"($conf_path):($line_no): expected absolute path for `($item)`, got `($val)`" ]
      }
    }
  }

  { entries: $entries, errors: $errors }
}

def main [
  --schema: path          # Path to limits schema JSON
  --pam-src: path         # Optional path to linux-pam source tree for upstream cross-check
  --report: path          # Optional output report file path
  ...conf_paths: path     # Generated limits.conf files to verify
]: nothing -> nothing {
  let script_dir = ($env.FILE_PWD | path expand)
  let mod_root = ($script_dir | path dirname)
  let schema_path = if $schema != null {
    $schema
  } else {
    $mod_root | path join "schema" "pam-1.7.4.json"
  }

  let schema_data = (open $schema_path)
  let schema_items = ($schema_data.items | columns)
  mut errors = []
  mut pam_summary = "upstream pam_limits.c: skipped"

  if $pam_src != null {
    let pam_c = ($pam_src | path join "modules" "pam_limits" "pam_limits.c")
    if not ($pam_c | path exists) {
      $errors ++= [ $"pam_limits.c not found at ($pam_c)" ]
    } else {
      let c_text = (open --raw $pam_c)
      let c_items = (extract-c-items $c_text)
      let c_types = (extract-c-types $c_text)

      for it in $c_items {
        if $it not-in $schema_items {
          $errors ++= [ $"upstream pam_limits.c item `($it)` missing from schema" ]
        }
      }
      for t in $c_types {
        if $t not-in $schema_data.types {
          $errors ++= [ $"upstream pam_limits.c type `($t)` missing from schema" ]
        }
      }
      $pam_summary = $"upstream pam_limits.c: ($c_items | length) items and ($c_types | length) types verified against schema"
    }
  }

  mut checked_files = 0
  mut checked_entries = 0
  for conf in $conf_paths {
    $checked_files += 1
    let res = (check-limits-conf $conf $schema_data)
    $checked_entries += $res.entries
    $errors ++= $res.errors
  }

  let summary_lines = (
    $errors
    ++ [
      $"typed-limits.nix differential check: ($checked_files) conf files, ($checked_entries) entries, ($errors | length) errors"
      $pam_summary
    ]
  )
  let output = (($summary_lines | str join "\n") + "\n")

  if $report != null {
    $output | save --force $report
  }
  print --no-newline $output

  if ($errors | is-not-empty) {
    exit 1
  }
}
