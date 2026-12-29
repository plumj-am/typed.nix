#!/usr/bin/env nu
# Check nixpkgs Linux kernel and util-linux versions and regenerate the fstab schema.
#
# Usage:
#   nu fstab/schema/update.nu            # regenerate fstab/schema/fstab-<ver>.json
#   nu fstab/schema/update.nu --dry-run  # check versions and preview extraction

def parse-major-minor [raw: string]: nothing -> string {
  let m = ($raw | str trim | parse --regex '^([0-9]+\.[0-9]+)')
  if ($m | is-empty) {
    error make { msg: $"Cannot parse major.minor kernel version from: ($raw)" }
  }
  $m | first | get capture0
}

def shipped-versions [schema_dir: path]: nothing -> list<string> {
  ls $schema_dir
  | where type == "file"
  | get name
  | each {|p| $p | path basename }
  | each {|name|
    let m = ($name | parse --regex '^fstab-([0-9]+\.[0-9]+)\.json$')
    if ($m | is-empty) { null } else { $m | first | get capture0 }
  }
  | compact
  | sort
}

def main [
  --dry-run  # Check versions and run generator in dry-run mode without writing files
]: nothing -> nothing {
  let script_dir = ($env.CURRENT_FILE | path dirname | path expand)
  let repo_root = ($script_dir | path dirname | path dirname)
  let generate_script = ($script_dir | path join "generate.nu")

  let k_res = (
    ^nix eval --raw --inputs-from $repo_root "nixpkgs#legacyPackages.x86_64-linux.linuxPackages_latest.kernel.version"
    | complete
  )
  if $k_res.exit_code != 0 {
    error make { msg: $"Failed to evaluate kernel version: ($k_res.stderr)" }
  }

  let ul_res = (
    ^nix eval --raw --inputs-from $repo_root "nixpkgs#legacyPackages.x86_64-linux.util-linux.version"
    | complete
  )
  if $ul_res.exit_code != 0 {
    error make { msg: $"Failed to evaluate util-linux version: ($ul_res.stderr)" }
  }

  let k_ver = ($k_res.stdout | str trim)
  let k_mm = (parse-major-minor $k_ver)
  let ul_ver = ($ul_res.stdout | str trim)
  let shipped = (shipped-versions $script_dir)

  print $"nixpkgs Linux kernel: ($k_ver) \(schema: ($k_mm)\), util-linux: ($ul_ver)"
  print $"Shipped fstab schemas: ($shipped | str join ', ')"

  if $dry_run {
    print $"[dry-run] Would run: nu ($generate_script)"
    ^nu $generate_script --dry-run
    return
  }

  ^nu $generate_script
}
