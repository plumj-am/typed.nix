#!/usr/bin/env nu
# Refresh and add versioned PostgreSQL GUC schemas (`schema/postgres-<major>.json`)
# by inspecting available `postgresql_<major>` packages in this flake's `nixpkgs`
# input, building each package, and running `schema/generate.nu` against it.

# Discover buildable `postgresql_<major>` packages from the repo's `nixpkgs` input.
def discover-postgres-packages [
  repo_root: path
  min_major: int
]: nothing -> table<attr: string, major: int, version: string> {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
      names = builtins.filter \(n: builtins.match \"postgresql_[0-9]+\" n != null\) \(builtins.attrNames pkgs\);
      extract = n:
        let
          m = builtins.match \"postgresql_\([0-9]+\)\" n;
          major = builtins.fromJSON \(builtins.elemAt m 0\);
          evaled = builtins.tryEval \(
            let
              p = pkgs.${n};
              broken = p.meta.broken or false;
              ver = p.version or null;
            in
            if broken || ver == null then null else builtins.seq p.drvPath ver
          \);
        in
        if major >= ($min_major) && evaled.success && evaled.value != null then
          { attr = n; inherit major; version = evaled.value; }
        else
          null;
    in
    builtins.filter \(x: x != null\) \(map extract names\)
  "

  let proc = (^nix eval --json --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix eval failed while discovering postgresql packages: ($proc.stderr | str trim)" }
  }

  $proc.stdout
  | from json
  | sort-by major
}

# Build a single `postgresql_<major>` attribute from the repo's `nixpkgs` input
# and return its store output path.
def build-postgres-package [
  repo_root: path
  attr: string
]: nothing -> path {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
    in
    pkgs.($attr)
  "

  let proc = (^nix build --no-link --print-out-paths --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix build failed for ($attr): ($proc.stderr | str trim)" }
  }

  let out_path = ($proc.stdout | str trim | lines | get --optional 0)
  if ($out_path == null) or ($out_path | is-empty) {
    error make { msg: $"nix build returned no output path for ($attr)" }
  }
  $out_path
}

def main [
  --dry-run                # Discover available PostgreSQL packages and print planned updates without building or writing files
  --min-major: int = 14    # Minimum PostgreSQL major version to include
  --output-dir: path       # Directory to write postgres-<major>.json files (defaults to schema/)
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD
  let repo_root = ($schema_dir | path dirname | path dirname)
  let generate_script = ($schema_dir | path join "generate.nu")
  let out_dir = if $output_dir != null { $output_dir } else { $schema_dir }

  let packages = (discover-postgres-packages $repo_root $min_major)
  if ($packages | is-empty) {
    error make { msg: $"no postgresql_<major> packages >= ($min_major) found in nixpkgs" }
  }

  print $"Found ($packages | length) PostgreSQL packages in nixpkgs \(min major ($min_major)\):"
  for pkg in $packages {
    let target = ($out_dir | path join $"postgres-($pkg.major).json")
    let action = if ($target | path exists) { "refresh" } else { "add" }
    print $"  - ($pkg.attr) \(($pkg.version)\) -> ($target) [($action)]"
  }

  if $dry_run {
    print "Dry run: no packages built and no schema files modified."
    return
  }

  mkdir $out_dir

  for pkg in $packages {
    let target = ($out_dir | path join $"postgres-($pkg.major).json")
    print $"Building ($pkg.attr) \(($pkg.version)\)..."
    let store_path = (build-postgres-package $repo_root $pkg.attr)
    let pg_bin = ($store_path | path join "bin")

    print $"Generating ($target) from ($pg_bin)..."
    let gen = (^nu $generate_script --postgres-bin $pg_bin --output $target | complete)
    if $gen.exit_code != 0 {
      error make { msg: $"generate.nu failed for ($pkg.attr): ($gen.stderr | str trim)" }
    }
    if ($gen.stdout | str trim | is-not-empty) {
      print ($gen.stdout | str trim)
    }
  }
}
