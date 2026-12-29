#!/usr/bin/env nu
# Refresh and add versioned Docker daemon.json schemas (`schema/docker-<major>.json`)
# by inspecting available `docker` / `docker_<major>` packages in this flake's
# `nixpkgs` input, fetching each `moby-src`, and running `schema/generate.nu`.

# Discover buildable `docker` / `docker_<major>` packages from the repo's `nixpkgs` input.
def discover-docker-packages [
  repo_root: path
  min_major: int
]: nothing -> table<attr: string, major: int, version: string> {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
      names = builtins.filter \(n: builtins.match \"docker\(_[0-9]+\)?\" n != null\) \(builtins.attrNames pkgs\);
      extract = n:
        let
          evaled = builtins.tryEval \(
            let
              p = pkgs.${n};
              broken = p.meta.broken or false;
              ver = p.version or null;
              hasSrc = p ? moby-src;
            in
            if broken || ver == null || !hasSrc then null else builtins.seq p.moby-src.drvPath ver
          \);
          ver = if evaled.success then evaled.value else null;
          m = if ver != null then builtins.match \"\([0-9]+\)[.].*\" ver else null;
          major = if m != null then builtins.fromJSON \(builtins.elemAt m 0\) else null;
        in
        if major != null && major >= ($min_major) then
          { attr = n; inherit major; version = ver; }
        else
          null;
    in
    builtins.filter \(x: x != null\) \(map extract names\)
  "

  let proc = (^nix eval --json --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix eval failed while discovering docker packages: ($proc.stderr | str trim)" }
  }

  $proc.stdout
  | from json
  | sort-by major attr
  | uniq-by major
}

# Build `<attr>.moby-src` from the repo's `nixpkgs` input and return its store path.
def build-moby-src [
  repo_root: path
  attr: string
]: nothing -> path {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
    in
    pkgs.($attr).moby-src
  "

  let proc = (^nix build --no-link --print-out-paths --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix build failed for ($attr).moby-src: ($proc.stderr | str trim)" }
  }

  let out_path = ($proc.stdout | str trim | lines | get --optional 0)
  if ($out_path == null) or ($out_path | is-empty) {
    error make { msg: $"nix build returned no output path for ($attr).moby-src" }
  }
  $out_path
}

def main [
  --dry-run                # Discover available Docker packages and print planned updates without building or writing files
  --min-major: int = 25    # Minimum Docker major version to include
  --output-dir: path       # Directory to write docker-<major>.json files (defaults to schema/)
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD
  let repo_root = ($schema_dir | path dirname | path dirname)
  let generate_script = ($schema_dir | path join "generate.nu")
  let out_dir = if $output_dir != null { $output_dir } else { $schema_dir }

  let packages = (discover-docker-packages $repo_root $min_major)
  if ($packages | is-empty) {
    error make { msg: $"no docker packages >= ($min_major) found in nixpkgs" }
  }

  print $"Found ($packages | length) Docker packages in nixpkgs \(min major ($min_major)\):"
  for pkg in $packages {
    let target = ($out_dir | path join $"docker-($pkg.major).json")
    let action = if ($target | path exists) { "refresh" } else { "add" }
    print $"  - ($pkg.attr) \(($pkg.version)\) -> ($target) [($action)]"
  }

  if $dry_run {
    print "Dry run: no packages built and no schema files modified."
    return
  }

  mkdir $out_dir

  for pkg in $packages {
    let target = ($out_dir | path join $"docker-($pkg.major).json")
    print $"Fetching ($pkg.attr).moby-src \(($pkg.version)\)..."
    let src_path = (build-moby-src $repo_root $pkg.attr)

    print $"Generating ($target) from ($src_path)..."
    let gen = (^nu $generate_script --moby-src $src_path --version $pkg.version --output $target | complete)
    if $gen.exit_code != 0 {
      error make { msg: $"generate.nu failed for ($pkg.attr): ($gen.stderr | str trim)" }
    }
    if ($gen.stdout | str trim | is-not-empty) {
      print ($gen.stdout | str trim)
    }
  }
}
