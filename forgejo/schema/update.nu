#!/usr/bin/env nu
# Refresh and add versioned Forgejo schemas (`schema/forgejo-<major>.json`)
# by inspecting available `forgejo` / `forgejo-lts` packages in this flake's
# `nixpkgs` input, building each package's `.src`, and running `generate.nu`.

const FORGEJO_ATTRS = [ "forgejo-lts" "forgejo" ]

def discover-forgejo-packages [
  repo_root: path
]: nothing -> table<attr: string, major: int, version: string> {
  let attrs_nix = ($FORGEJO_ATTRS | each {|a| $"\"($a)\"" } | str join " ")
  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
      names = [ ($attrs_nix) ];
      extract = n:
        if !\(pkgs ? ${n}\) then null else
        let
          evaled = builtins.tryEval \(
            let
              p = pkgs.${n};
              broken = p.meta.broken or false;
              ver = p.version or null;
              m = if ver == null then null else builtins.match \"\([0-9]+\).*\" ver;
            in
            if broken || ver == null || m == null then null else
            builtins.seq p.src.drvPath {
              attr = n;
              major = builtins.fromJSON \(builtins.elemAt m 0\);
              version = ver;
            }
          \);
        in
        if evaled.success then evaled.value else null;
    in
    builtins.filter \(x: x != null\) \(map extract names\)
  "

  let proc = (^nix eval --json --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix eval failed while discovering forgejo packages: ($proc.stderr | str trim)" }
  }

  $proc.stdout
  | from json
  | uniq-by major
  | sort-by major
}

def build-forgejo-src [
  repo_root: path
  attr: string
]: nothing -> path {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo_root)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
    in
    pkgs.($attr).src
  "

  let proc = (^nix build --no-link --print-out-paths --impure --expr $expr | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"nix build failed for ($attr).src: ($proc.stderr | str trim)" }
  }

  let out_path = ($proc.stdout | str trim | lines | get --optional 0)
  if ($out_path == null) or ($out_path | is-empty) {
    error make { msg: $"nix build returned no output path for ($attr).src" }
  }
  $out_path
}

def main [
  --dry-run             # Discover available Forgejo packages and print planned updates without writing files
  --output-dir: path    # Directory to write forgejo-<major>.json files (defaults to schema/)
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD
  let repo_root = ($schema_dir | path dirname | path dirname)
  let generate_script = ($schema_dir | path join "generate.nu")
  let out_dir = if $output_dir != null { $output_dir } else { $schema_dir }

  let packages = (discover-forgejo-packages $repo_root)
  if ($packages | is-empty) {
    error make { msg: "no forgejo packages found in nixpkgs" }
  }

  print $"Found ($packages | length) Forgejo packages in nixpkgs:"
  for pkg in $packages {
    let target = ($out_dir | path join $"forgejo-($pkg.major).json")
    let action = if ($target | path exists) { "refresh" } else { "add" }
    print $"  - ($pkg.attr) \(($pkg.version)\) -> ($target) [($action)]"
  }

  if $dry_run {
    print "Dry run: no sources built and no schema files modified."
    return
  }

  mkdir $out_dir

  for pkg in $packages {
    let target = ($out_dir | path join $"forgejo-($pkg.major).json")
    print $"Fetching ($pkg.attr).src \(($pkg.version)\)..."
    let src_path = (build-forgejo-src $repo_root $pkg.attr)

    print $"Generating ($target) from ($src_path)..."
    let gen = (^nu $generate_script --src $src_path --version $pkg.version --output $target | complete)
    if $gen.exit_code != 0 {
      error make { msg: $"generate.nu failed for ($pkg.attr): ($gen.stderr | str trim)" }
    }
    if ($gen.stdout | str trim | is-not-empty) {
      print ($gen.stdout | str trim)
    }
  }
}
