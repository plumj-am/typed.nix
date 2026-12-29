#!/usr/bin/env nu
# Update versioned sudoers schemas from nixpkgs for typed-sudoers.nix.
#
# Resolves `pkgs.sudo` from the given `--nixpkgs` flake reference (defaulting to
# this repository's `flake.lock`), extracts `plugins/sudoers/def_data.in` from
# `sudo.src`, generates `sudoers/schema/sudo-<ver>.json`, and verifies all
# extracted Defaults options against `visudo --check --strict`.

def resolve-nixpkgs-ref [repo_root: path, override?: string]: nothing -> string {
  if $override != null {
    return $override
  }

  let lock_path = ($repo_root | path join "flake.lock")
  if not ($lock_path | path exists) {
    return "nixpkgs"
  }

  let lock = (open --raw $lock_path | from json)
  let locked = ($lock | get --optional nodes | get --optional nixpkgs | get --optional locked)
  if $locked == null {
    return "nixpkgs"
  }

  let kind = ($locked | get --optional type | default "" | str lowercase)
  match $kind {
    "path" => ($locked | get --optional path | default "nixpkgs")
    "github" => $"github:($locked.owner)/($locked.repo)/($locked.rev)"
    "gitlab" => $"gitlab:($locked.owner)/($locked.repo)/($locked.rev)"
    "tarball" => ($locked | get --optional url | default "nixpkgs")
    "git" => {
      let url = ($locked | get --optional url | default "")
      let rev = ($locked | get --optional rev)
      if $rev != null { $"git+($url)?rev=($rev)" } else { $"git+($url)" }
    }
    _ => "nixpkgs"
  }
}

def parse-sudo-version [raw_version: string]: nothing -> string {
  let trimmed = ($raw_version | str trim)
  let parsed = ($trimmed | parse --regex '^(?<ver>\d+\.\d+(?:\.\d+)?)')
  if ($parsed | is-empty) {
    error make { msg: $"Could not parse sudo version from '($trimmed)'" }
  }
  $parsed.0.ver
}

def extract-def-data [src_path: path, work_dir: path]: nothing -> path {
  if ($src_path | path type) == "dir" {
    let found = (glob ($src_path | path join "**" "def_data.in"))
    if ($found | is-empty) {
      error make { msg: $"Could not locate def_data.in in ($src_path)" }
    }
    return $found.0
  }

  let proc = (do { cd $work_dir; ^tar --extract --gzip --file $src_path } | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"Failed to extract ($src_path): ($proc.stderr | str trim)" }
  }

  let found = (glob ($work_dir | path join "**" "def_data.in"))
  if ($found | is-empty) {
    error make { msg: $"Extracted archive ($src_path) did not contain def_data.in" }
  }
  $found.0
}

def main [
  --dry-run           # Check what would be updated without modifying files
  --nixpkgs: string   # Flake reference for nixpkgs (defaults to flake.lock)
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD
  let repo_root = ($schema_dir | path dirname | path dirname)
  let nixpkgs_ref = (resolve-nixpkgs-ref $repo_root $nixpkgs)

  let full_version = (^nix eval --raw $"($nixpkgs_ref)#sudo.version" | str trim)
  let version = (parse-sudo-version $full_version)
  let sudo_out = (^nix build --no-link --print-out-paths $"($nixpkgs_ref)#sudo.out" | str trim)
  let src_path = (^nix build --no-link --print-out-paths $"($nixpkgs_ref)#sudo.src" | str trim)

  let visudo_bin = ($sudo_out | path join "bin" "visudo")
  let target_path = ($schema_dir | path join $"sudo-($version).json")
  let generate_script = ($schema_dir | path join "generate.nu")

  print $"nixpkgs: ($nixpkgs_ref)"
  print $"sudo: ($full_version) -> schema ($version) \(($sudo_out)\)"

  let tmp = (mktemp --directory)
  try {
    let def_data_path = (extract-def-data $src_path $tmp)
    let out_path = if $dry_run {
      $tmp | path join $"sudo-($version).json"
    } else {
      $target_path
    }

    ^nu $generate_script --def-data $def_data_path --version $version --output $out_path --visudo $visudo_bin --verify-live

    if $dry_run {
      if ($target_path | path exists) {
        let existing = (open --raw $target_path)
        let generated = (open --raw $out_path)
        if $existing == $generated {
          print $"Dry run: ($target_path | path basename) is up to date with sudo ($full_version)."
        } else {
          print $"Dry run: ($target_path | path basename) would be updated."
        }
      } else {
        print $"Dry run: would write ($target_path | path basename)."
      }
    }
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }
  rm --recursive --force $tmp
}
