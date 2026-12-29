#!/usr/bin/env nu
# Query `nixpkgs#linux-pam` from the root flake and regenerate the PAM
# `limits.conf` schema JSON.
#
# Usage:
#   nu limits/schema/update.nu
#   nu limits/schema/update.nu --dry-run

def main [
  --dry-run  # Check linux-pam version without writing schema JSON
]: nothing -> nothing {
  let schema_dir = ($env.FILE_PWD | path expand)
  let repo_root = ($schema_dir | path dirname | path dirname)
  let generate_script = ($schema_dir | path join "generate.nu")

  let ver_res = (
    ^nix eval --raw --inputs-from $repo_root "nixpkgs#linux-pam.version"
    | complete
  )
  if $ver_res.exit_code != 0 {
    print --stderr $ver_res.stderr
    error make { msg: "failed to evaluate nixpkgs#linux-pam.version" }
  }
  let pam_ver = ($ver_res.stdout | str trim)

  let build_res = (
    ^nix build --no-link --print-out-paths --inputs-from $repo_root "nixpkgs#linux-pam.src"
    | complete
  )
  if $build_res.exit_code != 0 {
    print --stderr $build_res.stderr
    error make { msg: "failed to build nixpkgs#linux-pam.src" }
  }
  let pam_src = ($build_res.stdout | lines | get --optional 0 | default "" | str trim)

  print $"Using linux-pam ($pam_ver) from ($pam_src)"

  if $dry_run {
    ^nu $generate_script --pam-src $pam_src --pam-version $pam_ver --dry-run
  } else {
    ^nu $generate_script --pam-src $pam_src --pam-version $pam_ver
  }
}
