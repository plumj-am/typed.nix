#!/usr/bin/env nu
# Refresh or add the Git configuration schema (`schema/git-<major>.<minor>.json`)
# from this flake's `nixpkgs` input (`pkgs.git.src`).

def discover-git-package [
  repo_root: path
]: nothing -> record<version: string, major_minor: string> {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
      ver = pkgs.git.version;
      m = builtins.match \"\([0-9]+[.][0-9]+\).*\" ver;
    in
    {
      version = ver;
      major_minor = builtins.elemAt m 0;
    }
  "

  let proc = (^nix eval --json --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix eval failed while discovering git package: ($proc.stderr | str trim)" }
  }

  $proc.stdout | from json
}

def build-git-src [
  repo_root: path
]: nothing -> path {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
    in
    pkgs.git.src
  "

  let proc = (^nix build --no-link --print-out-paths --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix build failed for pkgs.git.src: ($proc.stderr | str trim)" }
  }

  let out_path = ($proc.stdout | str trim | lines | get --optional 0)
  if ($out_path == null) or ($out_path | is-empty) {
    error make { msg: "nix build returned no output path for pkgs.git.src" }
  }
  $out_path
}

def main [
  --dry-run                # Print planned schema update without building or writing files
  --output-dir: path       # Directory to write git-<major>.<minor>.json (defaults to schema/)
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD
  let repo_root = ($schema_dir | path dirname | path dirname)
  let generate_script = ($schema_dir | path join "generate.nu")
  let out_dir = if $output_dir != null { $output_dir } else { $schema_dir }

  let info = (discover-git-package $repo_root)
  let target = ($out_dir | path join $"git-($info.major_minor).json")
  let action = if ($target | path exists) { "refresh" } else { "add" }

  print $"Found pkgs.git ($info.version) -> ($target) [($action)]"

  if $dry_run {
    print "Dry run: no packages built and no schema files modified."
    return
  }

  mkdir $out_dir
  print $"Fetching pkgs.git.src \(($info.version)\)..."
  let src_path = (build-git-src $repo_root)

  print $"Generating ($target) from ($src_path)..."
  let gen = (
    ^nu $generate_script
      --git-src $src_path
      --version $info.major_minor
      --git-version $info.version
      --output $target
    | complete
  )
  if $gen.exit_code != 0 {
    error make { msg: $"generate.nu failed: ($gen.stderr | str trim)" }
  }
  if ($gen.stdout | str trim | is-not-empty) {
    print ($gen.stdout | str trim)
  }
}
