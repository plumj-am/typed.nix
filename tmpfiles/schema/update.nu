#!/usr/bin/env nu
# Query `nixpkgs#systemd` from the root flake and regenerate the systemd
# `tmpfiles.d` schema JSON.
#
# Usage:
#   nu tmpfiles/schema/update.nu
#   nu tmpfiles/schema/update.nu --dry-run

def main [
  --dry-run  # Check systemd version without writing schema JSON
]: nothing -> nothing {
  let schema_dir = ($env.FILE_PWD | path expand)
  let repo_root = ($schema_dir | path dirname | path dirname)
  let generate_script = ($schema_dir | path join "generate.nu")

  let ver_res = (
    ^nix eval --raw --inputs-from $repo_root "nixpkgs#systemd.version"
    | complete
  )
  if $ver_res.exit_code != 0 {
    print --stderr $ver_res.stderr
    error make { msg: "failed to evaluate nixpkgs#systemd.version" }
  }
  let systemd_ver = ($ver_res.stdout | str trim)

  let build_res = (
    ^nix build --no-link --print-out-paths --inputs-from $repo_root "nixpkgs#systemd.src"
    | complete
  )
  if $build_res.exit_code != 0 {
    print --stderr $build_res.stderr
    error make { msg: "failed to build nixpkgs#systemd.src" }
  }
  let systemd_src = ($build_res.stdout | lines | get --optional 0 | default "" | str trim)

  print $"Using systemd ($systemd_ver) from ($systemd_src)"

  if $dry_run {
    ^nu $generate_script --systemd-src $systemd_src --systemd-version $systemd_ver --dry-run
  } else {
    ^nu $generate_script --systemd-src $systemd_src --systemd-version $systemd_ver
  }
}
