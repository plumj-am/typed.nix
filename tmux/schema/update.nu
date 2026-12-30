#!/usr/bin/env nu
# Update versioned tmux schemas from nixpkgs for typed-tmux.nix.
#
# Resolves `tmux` from `--nixpkgs` (defaulting to the root `flake.lock`),
# extracts `options-table.c` from `tmux.src`, and generates
# `tmux/schema/tmux-<ver>.json`.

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

def parse-tmux-version [raw_version: string]: nothing -> string {
  let trimmed = ($raw_version | str trim)
  let parsed = ($trimmed | parse --regex '^(?<ver>\d+\.\d+[a-z]?)')
  if ($parsed | is-empty) {
    error make { msg: $"Could not parse tmux version from '($trimmed)'" }
  }
  $parsed.0.ver
}

def extract-src-dir [src_path: path, work_dir: path]: nothing -> path {
  if ($src_path | path type) == "dir" {
    if ($src_path | path join "options-table.c" | path exists) {
      return $src_path
    }
    let found = (glob ($src_path | path join "**" "options-table.c"))
    if ($found | is-empty) {
      error make { msg: $"Could not locate options-table.c in ($src_path)" }
    }
    return ($found.0 | path dirname)
  }

  let proc = (^tar --extract --file $src_path --directory $work_dir | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"Failed to extract ($src_path): ($proc.stderr | str trim)" }
  }

  let found = (glob ($work_dir | path join "**" "options-table.c"))
  if ($found | is-empty) {
    error make { msg: $"Extracted archive ($src_path) did not contain options-table.c" }
  }
  $found.0 | path dirname
}

# Update tmux option schemas from nixpkgs.
def main [
  --dry-run         # Check what would be updated without modifying files
  --nixpkgs: string # Flake reference for nixpkgs (defaults to flake.lock)
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD
  let repo_root = ($schema_dir | path dirname | path dirname)
  let nixpkgs_ref = (resolve-nixpkgs-ref $repo_root $nixpkgs)

  let full_version = (^nix eval --raw $"($nixpkgs_ref)#tmux.version" | str trim)
  let version = (parse-tmux-version $full_version)
  let src_path = (^nix build --no-link --print-out-paths $"($nixpkgs_ref)#tmux.src" | str trim)

  let target_path = ($schema_dir | path join $"tmux-($version).json")
  let generate_script = ($schema_dir | path join "generate.nu")

  print $"nixpkgs: ($nixpkgs_ref)"
  print $"tmux: ($full_version) -> schema ($version) \(($src_path)\)"

  let tmp = (mktemp --directory)
  try {
    let src_dir = (extract-src-dir $src_path $tmp)
    let out_path = if $dry_run {
      $tmp | path join $"tmux-($version).json"
    } else {
      $target_path
    }
    ^nu $generate_script --src $src_dir --version $version --output $out_path

    if $dry_run {
      if ($target_path | path exists) {
        let old = (open --raw $target_path)
        let new = (open --raw $out_path)
        if $old == $new {
          print $"Dry run: ($target_path | path basename) is up to date with tmux ($full_version)."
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
