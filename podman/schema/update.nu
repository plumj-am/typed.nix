#!/usr/bin/env nu
# Refresh or add the versioned Podman schema (`schema/podman-<major>.<minor>.json`)
# from this flake's `nixpkgs` input (`pkgs.podman`).

def parse-major-minor [raw: string]: nothing -> string {
  let m = ($raw | str trim | parse --regex '^([0-9]+\.[0-9]+)')
  if ($m | is-empty) {
    error make { msg: $"Cannot parse major.minor version from `($raw)`" }
  }
  $m | first | get capture0
}

def main [
  --dry-run            # Print what would be updated without writing files
  --output-dir: path   # Directory to write podman-<major>.<minor>.json (defaults to schema/)
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD
  let repo_root = ($schema_dir | path dirname | path dirname)
  let generate_script = ($schema_dir | path join "generate.nu")
  let out_dir = if $output_dir != null { $output_dir } else { $schema_dir }

  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
    in
    {
      version = pkgs.podman.version;
      src = \"\${pkgs.podman.src}\";
    }
  "

  let proc = (^nix eval --json --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix eval failed for pkgs.podman: ($proc.stderr | str trim)" }
  }

  let info = ($proc.stdout | from json)
  let mm = (parse-major-minor $info.version)
  let target = ($out_dir | path join $"podman-($mm).json")
  let action = if ($target | path exists) { "refresh" } else { "add" }

  print $"Found pkgs.podman ($info.version) -> ($target) [($action)]"

  if $dry_run {
    print "Dry run: no schema files modified."
    return
  }

  mkdir $out_dir
  let gen = (^nu $generate_script --podman-src $info.src --version $info.version --output $target | complete)
  if $gen.exit_code != 0 {
    error make { msg: $"generate.nu failed: ($gen.stderr | str trim)" }
  }
  if ($gen.stdout | str trim | is-not-empty) {
    print ($gen.stdout | str trim)
  }
}
