#!/usr/bin/env nu
# Update versioned nginx schemas (`schema/nginx-<major>.<minor>.json`) from
# nixpkgs (`pkgs.nginx` and `pkgs.nginxMainline`).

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

def parse-major-minor [raw_version: string]: nothing -> string {
  let trimmed = ($raw_version | str trim)
  let parsed = ($trimmed | parse --regex '^(?<major>\d+)\.(?<minor>\d+)')
  if ($parsed | is-empty) {
    error make { msg: $"Could not parse major.minor version from '($trimmed)'" }
  }
  $"($parsed.0.major).($parsed.0.minor)"
}

def main [
  --dry-run           # Check what would be updated without modifying files
  --nixpkgs: string   # Flake reference for nixpkgs (defaults to flake.lock)
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD
  let repo_root = ($schema_dir | path dirname | path dirname)
  let nixpkgs_ref = (resolve-nixpkgs-ref $repo_root $nixpkgs)
  let generate_script = ($schema_dir | path join "generate.nu")

  print $"nixpkgs: ($nixpkgs_ref)"

  let attrs = [ "nginx" "nginxMainline" ]
  mut seen_versions = []

  for attr in $attrs {
    let ver_proc = (^nix eval --raw $"($nixpkgs_ref)#($attr).version" | complete)
    if $ver_proc.exit_code != 0 {
      continue
    }
    let full_version = ($ver_proc.stdout | str trim)
    let version = (parse-major-minor $full_version)
    if $version in $seen_versions {
      continue
    }
    $seen_versions ++= [ $version ]

    let target_path = ($schema_dir | path join $"nginx-($version).json")
    let action = if ($target_path | path exists) { "refresh" } else { "add" }
    print $"  - ($attr) \(($full_version)\) -> nginx-($version).json [($action)]"

    if $dry_run {
      continue
    }

    let src_proc = (^nix build --no-link --print-out-paths $"($nixpkgs_ref)#($attr).src" | complete)
    if $src_proc.exit_code != 0 {
      error make { msg: $"nix build failed for ($attr).src: ($src_proc.stderr | str trim)" }
    }
    let src_path = ($src_proc.stdout | str trim)

    let gen_proc = (^nu $generate_script --src $src_path --version $version --output $target_path | complete)
    if $gen_proc.exit_code != 0 {
      error make { msg: $"generate.nu failed for ($attr): ($gen_proc.stderr | str trim)" }
    }
    if ($gen_proc.stdout | str trim | is-not-empty) {
      print ($gen_proc.stdout | str trim)
    }
  }

  if $dry_run {
    print "Dry run: no schema files modified."
  }
}
