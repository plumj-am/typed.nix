#!/usr/bin/env nu
# Refresh Valkey config schema (`valkey/schema/valkey-<major>.<minor>.json`)
# directly from `pkgs.valkey.src` in this flake's `nixpkgs` input.

def inspect-valkey-package [repo_root: path]: nothing -> record<version: string, schema_version: string> {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
      ver = pkgs.valkey.version;
      parts = builtins.splitVersion ver;
      schemaVer = \"\${builtins.elemAt parts 0}.\${builtins.elemAt parts 1}\";
    in
    { version = ver; schema_version = schemaVer; }
  "

  let proc = (^nix eval --json --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix eval failed while inspecting pkgs.valkey: ($proc.stderr | str trim)" }
  }
  $proc.stdout | from json
}

def build-valkey-src [repo_root: path]: nothing -> path {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
    in
    pkgs.valkey.src
  "

  let proc = (^nix build --no-link --print-out-paths --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix build failed for pkgs.valkey.src: ($proc.stderr | str trim)" }
  }
  let out_path = ($proc.stdout | str trim | lines | get --optional 0)
  if ($out_path == null) or ($out_path | is-empty) {
    error make { msg: "nix build returned no output path for pkgs.valkey.src" }
  }
  $out_path
}

def main [
  --dry-run                # Print planned schema updates without building or writing files
  --output-dir: path       # Directory to write valkey-<ver>.json (defaults to valkey/schema/)
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD
  let repo_root = ($schema_dir | path dirname | path dirname)
  let generate_script = ($schema_dir | path join "generate.nu")
  let out_dir = if $output_dir != null { $output_dir } else { $schema_dir }

  let info = (inspect-valkey-package $repo_root)
  let target = ($out_dir | path join $"valkey-($info.schema_version).json")
  let action = if ($target | path exists) { "refresh" } else { "add" }
  print $"Found Valkey ($info.version) in nixpkgs -> ($target) [($action)]"

  if $dry_run {
    print "Dry run: no source built and no schema files modified."
    return
  }

  mkdir $out_dir
  let src_path = (build-valkey-src $repo_root)
  let gen = (^nu $generate_script --valkey-src $src_path --version $info.schema_version --output $target | complete)
  if $gen.exit_code != 0 {
    error make { msg: $"generate.nu failed: ($gen.stderr | str trim)" }
  }
  if ($gen.stdout | str trim | is-not-empty) {
    print ($gen.stdout | str trim)
  }
}
