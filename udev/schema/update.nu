#!/usr/bin/env nu
# Build systemd from this flake's nixpkgs input, print its version, and
# regenerate/verify schema/udev.json against its udevadm binary.
#
# Usage:
#   nu schema/update.nu            # regenerate and verify schema/udev.json
#   nu schema/update.nu --dry-run  # verify against built systemd without writing schema/udev.json

def main [
  --dry-run  # Verify schema against built systemd without modifying schema/udev.json
]: nothing -> nothing {
  let schema_dir = ($env.FILE_PWD | path expand)
  let repo_dir = ($schema_dir | path dirname | path dirname)
  let generate_script = ($schema_dir | path join "generate.nu")

  print "Building systemd from flake nixpkgs input..."
  let build_res = (
    ^nix build
      --no-link
      --print-out-paths
      --inputs-from $repo_dir
      "nixpkgs#systemd.out"
    | complete
  )
  if $build_res.exit_code != 0 {
    print --stderr $build_res.stderr
    error make { msg: "failed to build nixpkgs#systemd" }
  }

  let systemd_out = ($build_res.stdout | lines | get --optional 0 | default "" | str trim)
  if ($systemd_out | is-empty) {
    error make { msg: "nix build did not return an output path for nixpkgs#systemd" }
  }

  let systemd_bin = ($systemd_out | path join "bin")
  let udevadm = ($systemd_bin | path join "udevadm")

  let ver_res = (^$udevadm --version | complete)
  if $ver_res.exit_code != 0 {
    print --stderr $ver_res.stderr
    error make { msg: $"failed to query version from ($udevadm)" }
  }
  let systemd_ver = ($ver_res.stdout | str trim)
  print $"Using systemd ($systemd_ver) from ($systemd_out)"

  let args = if $dry_run {
    [$generate_script "--verify-live" "--dry-run"]
  } else {
    [$generate_script "--verify-live"]
  }

  with-env { PATH: ($env.PATH | prepend $systemd_bin) } {
    ^nu ...$args
  }
}
