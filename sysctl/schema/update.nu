#!/usr/bin/env nu
# Check for newer Linux kernel versions in the flake's `nixpkgs` input and
# regenerate versioned schemas for typed-sysctl.nix.

def version-gt [a: string, b: string]: nothing -> bool {
  let pa = ($a | split row "." | each { into int })
  let pb = ($b | split row "." | each { into int })
  if ($pa.0 != $pb.0) {
    $pa.0 > $pb.0
  } else {
    $pa.1 > $pb.1
  }
}

def sort-versions [versions: list<string>]: nothing -> list<string> {
  $versions
  | each {|v|
    let parts = ($v | split row "." | each { into int })
    { ver: $v, major: $parts.0, minor: $parts.1 }
  }
  | sort-by major minor
  | get ver
}

def parse-major-minor [raw: string]: nothing -> string {
  let parsed = ($raw | str trim | parse --regex '^([0-9]+\.[0-9]+)')
  if ($parsed | is-empty) {
    error make { msg: $"Cannot parse major.minor kernel version from: ($raw)" }
  }
  $parsed | first | get capture0
}

def shipped-schema-versions [schema_dir: path]: nothing -> list<string> {
  let files = (
    ls $schema_dir
    | where type == "file"
    | get name
    | each {|p| $p | path basename }
  )
  let versions = (
    $files
    | each {|name|
      let m = ($name | str lowercase | parse --regex '^linux-([0-9]+\.[0-9]+)\.json$')
      if ($m | is-empty) { null } else { $m | first | get capture0 }
    }
    | compact
  )
  sort-versions $versions
}

def main [
  --dry-run       # Check for new kernel versions without regenerating schemas
  --verify-live   # Also run schema/generate.nu --verify-live against /proc/sys
]: nothing -> nothing {
  let script_dir = ($env.CURRENT_FILE | path dirname)
  let repo_root = ($script_dir | path dirname | path dirname)
  let generate_script = ($script_dir | path join "generate.nu")

  let eval_res = (
    ^nix eval --raw --inputs-from $repo_root "nixpkgs#legacyPackages.x86_64-linux.linuxPackages_latest.kernel.version"
    | complete
  )
  if $eval_res.exit_code != 0 {
    let err = ($eval_res | get --optional stderr | default "" | str trim)
    error make { msg: $"Failed to evaluate nixpkgs linuxPackages_latest.kernel.version: ($err)" }
  }

  let latest_full = ($eval_res.stdout | str trim)
  let latest_mm = (parse-major-minor $latest_full)
  let shipped = (shipped-schema-versions $script_dir)
  let newest_shipped = if ($shipped | is-empty) { null } else { $shipped | last }

  print $"nixpkgs linuxPackages_latest.kernel.version: ($latest_full) \(major.minor: ($latest_mm)\)"
  print $"Shipped schemas: ($shipped | str join ', ')"

  let is_new = (
    ($newest_shipped == null)
    or (($latest_mm not-in $shipped) and (version-gt $latest_mm $newest_shipped))
  )

  if $is_new {
    print $"New Linux major.minor version available: ($latest_mm) \(newest shipped: ($newest_shipped | default 'none')\)"
    print "Consider adding it to VERSIONS in schema/generate.nu after auditing kernel sysctl/kernelParams changes."
  } else {
    print $"Schemas are up to date with nixpkgs \(($latest_mm)\)."
  }

  if $dry_run {
    print $"[dry-run] Would run: nu ($generate_script)"
    if $verify_live {
      print $"[dry-run] Would run: nu ($generate_script) --verify-live"
    }
    return
  }

  ^nu $generate_script
  if $verify_live {
    ^nu $generate_script --verify-live
  }
}
