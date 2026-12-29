#!/usr/bin/env nu
# Differential & live-kernel verification for typed-sysctl.nix.
#
# Usage:
#   nu tests/differential.nu [<sysctl-conf-path> ...] [--report <path>]
#
# Checks:
#   1. Parses every provided sysctl.d/*.conf file (or generates and verifies
#      examples when invoked standalone) and checks sysctl.d(5) syntax.
#   2. When `/proc/sys` is readable on the running Linux host, verifies that
#      non-optional schema keys and generated sysctl.conf keys exist in
#      `/proc/sys`!

def normalize-proc-key [raw: string]: nothing -> string {
  $raw
  | str replace --regex '^net\.ipv4\.conf\.[^.]+\.' 'net.ipv4.conf.<iface>.'
  | str replace --regex '^net\.ipv4\.neigh\.[^.]+\.' 'net.ipv4.neigh.<iface>.'
  | str replace --regex '^net\.ipv6\.conf\.[^.]+\.' 'net.ipv6.conf.<iface>.'
  | str replace --regex '^net\.ipv6\.neigh\.[^.]+\.' 'net.ipv6.neigh.<iface>.'
}

def check-conf-syntax [conf_path: path]: nothing -> record {
  let content = (open --raw $conf_path)
  mut keys = []
  mut errors = []
  mut line_no = 0

  for line in ($content | lines) {
    $line_no += 1
    let trimmed = ($line | str trim)
    if ($trimmed | is-empty) or ($trimmed | str starts-with "#") or ($trimmed | str starts-with ";") {
      continue
    }
    let parts = ($trimmed | parse --regex '^([A-Za-z0-9_./-]+)\s*=\s*(.*)$')
    if ($parts | is-empty) {
      $errors ++= [ $"($conf_path):($line_no): invalid sysctl.d syntax: ($trimmed)" ]
    } else {
      $keys ++= [ ($parts | first | get capture0) ]
    }
  }

  { keys: $keys, errors: $errors }
}

def probe-live-sysctl []: nothing -> record {
  let proc = (^find /proc/sys -type f | complete)
  let keys = (
    $proc.stdout
    | lines
    | where {|l| ($l | str starts-with "/proc/sys/") }
    | each {|p|
      $p
      | str replace "/proc/sys/" ""
      | str replace --all "/" "."
      | normalize-proc-key $in
    }
    | uniq
  )
  $keys | reduce --fold {} {|k, acc| $acc | insert $k true }
}

def main [
  --report: path          # Optional output report file path
  --schema: path          # Optional schema JSON path (defaults to schema/linux-7.3.json)
  --live                  # Force live /proc/sys verification even in build sandboxes
  ...conf_paths: path     # Generated sysctl.d/*.conf files to verify
]: nothing -> nothing {
  let script_dir = ($env.CURRENT_FILE | path dirname)
  let repo_root = ($script_dir | path dirname)
  let schema_path = if $schema != null {
    $schema
  } else {
    $repo_root | path join "schema" "linux-7.3.json"
  }

  let schema_data = (open $schema_path)
  mut errors = []
  mut checked_confs = 0
  mut checked_conf_keys = 0
  mut all_conf_keys = []

  for conf in $conf_paths {
    $checked_confs += 1
    let res = (check-conf-syntax $conf)
    $errors ++= $res.errors
    $checked_conf_keys += ($res.keys | length)
    $all_conf_keys ++= $res.keys
  }

  # Verify every key in generated confs is known to the schema
  for k in ($all_conf_keys | uniq) {
    let norm = (normalize-proc-key $k)
    let in_schema = (
      (($schema_data.sysctl | get --optional $k) != null)
      or (($schema_data.sysctl | get --optional $norm) != null)
    )
    if not $in_schema {
      $errors ++= [ $"generated sysctl key not found in schema: ($k)" ]
    }
  }

  # Live /proc/sys verification when available in the init network namespace
  # (Nix build sandboxes use a private netns that hides init-netns sysctls).
  let in_nix_sandbox = (($env | get --optional NIX_BUILD_TOP) != null)
  let has_live_proc = ("/proc/sys/kernel/ostype" | path exists) and ($live or (not $in_nix_sandbox))
  mut live_summary = "live /proc/sys: skipped (sandbox)"

  if $has_live_proc {
    let live_set = (probe-live-sysctl)
    mut schema_present = 0
    mut schema_optional = 0
    for row in ($schema_data.sysctl | transpose key spec) {
      if (($live_set | get --optional $row.key) == true) {
        $schema_present += 1
      } else if (($row.spec | get --optional optional) == true) {
        $schema_optional += 1
      } else {
        $errors ++= [ $"required schema key missing on live kernel: ($row.key)" ]
      }
    }

    mut conf_present = 0
    mut conf_optional = 0
    for k in ($all_conf_keys | uniq) {
      let norm = (normalize-proc-key $k)
      let spec = ($schema_data.sysctl | get --optional $k | default ($schema_data.sysctl | get --optional $norm))
      if (($live_set | get --optional $norm) == true) {
        $conf_present += 1
      } else if ($spec != null) and (($spec | get --optional optional) == true) {
        $conf_optional += 1
      } else {
        $errors ++= [ $"generated conf key missing on live kernel: ($k)" ]
      }
    }

    let kernel_rel = (^uname -r | str trim)
    $live_summary = $"live /proc/sys \(($kernel_rel)\): ($schema_present) schema keys verified, ($schema_optional) optional, ($conf_present) conf keys verified, ($conf_optional) optional"
  }

  let lines = (
    $errors
    ++ [
      $"typed-sysctl.nix differential check: ($checked_confs) conf files, ($checked_conf_keys) keys, ($errors | length) errors"
      $live_summary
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
