#!/usr/bin/env nu
# Build the latest CppNix (and Lix if available) from this flake's nixpkgs input
# and add/refresh their schemas via schema/generate.nu.
#
# Usage:
#   ./schema/update.nu [--dry-run]

def parse-major-minor [version_str: string]: nothing -> string {
  let parsed = ($version_str | parse --regex '(?<ver>\d+\.\d+)')
  if ($parsed | is-not-empty) {
    $parsed.0.ver
  } else {
    error make { msg: $"Could not parse major.minor version from '($version_str)'" }
  }
}

def detect-bin-version [nix_bin: string]: nothing -> record<impl: string, version: string> {
  let out = (^$nix_bin --version | str trim)
  let lower = ($out | str lowercase)
  let impl = if ($lower | str contains "lix") {
    "lix"
  } else if ($lower | str contains "determinate") {
    "determinate"
  } else {
    "nix"
  }
  let version = (parse-major-minor $out)
  { impl: $impl, version: $version }
}

def discover-targets [repo: path]: nothing -> list<record<impl: string, attr: string, version: string>> {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
      hasNix = \(pkgs ? nixVersions\) && \(pkgs.nixVersions ? latest\);
      hasLix = \(pkgs ? lixPackageSets\) && \(pkgs.lixPackageSets ? latest\) && \(pkgs.lixPackageSets.latest ? lix\);
    in
      \(if hasNix then [{
        impl = \"nix\";
        attr = \"nixVersions.latest\";
        version = pkgs.nixVersions.latest.version;
      }] else []\)
      ++ \(if hasLix then [{
        impl = \"lix\";
        attr = \"lixPackageSets.latest.lix\";
        version = pkgs.lixPackageSets.latest.lix.version;
      }] else []\)
  "
  let res = (^nix eval --impure --json --expr $expr | complete)
  if $res.exit_code != 0 {
    error make { msg: $"Failed to inspect nixpkgs input: ($res.stderr)" }
  }
  $res.stdout | from json
}

def build-target [repo: path, attr: string]: nothing -> path {
  let expr = $"
    let
      flake = builtins.getFlake \"($repo)\";
      pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; };
    in
      pkgs.($attr)
  "
  let res = (^nix build --no-link --print-out-paths --impure --expr $expr | complete)
  if $res.exit_code != 0 {
    error make { msg: $"Failed to build pkgs.($attr): ($res.stderr)" }
  }
  $res.stdout | str trim | lines | first | path join "bin" "nix"
}

# Add or refresh typed-nix-conf.nix schemas from the repo's nixpkgs input.
def main [
  --dry-run # Show which schemas would be built and updated without building or writing files
]: nothing -> nothing {
  let schema_dir = ($env.FILE_PWD | path expand)
  let repo = ($schema_dir | path dirname | path dirname)
  let generator = ($schema_dir | path join "generate.nu")

  let targets = (discover-targets $repo)
  if ($targets | is-empty) {
    error make { msg: "No supported Nix or Lix packages found in nixpkgs input" }
  }

  for target in $targets {
    let impl = ($target | get --optional impl | default "nix" | str lowercase)
    let attr = ($target | get attr)
    let pkg_ver = (parse-major-minor ($target | get version))
    let planned_output = ($schema_dir | path join $"($impl)-($pkg_ver).json")
    let action = if ($planned_output | path exists) { "refresh" } else { "add" }

    if $dry_run {
      print $"[dry-run] Would build pkgs.($attr) and ($action) schema/($impl)-($pkg_ver).json"
      continue
    }

    print --stderr $"Building pkgs.($attr)..."
    let nix_bin = (build-target $repo $attr)
    let detected = (detect-bin-version $nix_bin)
    let out_file = ($schema_dir | path join $"($detected.impl)-($detected.version).json")
    let final_action = if ($out_file | path exists) { "Refreshing" } else { "Adding" }

    print --stderr $"($final_action) schema/($detected.impl)-($detected.version).json from ($nix_bin)..."
    ^$nu.current-exe $generator --nix-bin $nix_bin --impl $detected.impl --version $detected.version --output $out_file
  }
}
