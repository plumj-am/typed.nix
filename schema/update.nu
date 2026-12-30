#!/usr/bin/env nu
# Run schema updates across all sub-projects (or a selected subset) using the
# root flake's `nixpkgs` input.

const MODULES = [ "openssh" "nix-conf" "postgres" "udev" "sysctl" "sudoers" "gitconfig" "docker" "forgejo" "limits" "fstab" "nginx" "nftables" "valkey" "tmux" "podman" "wireguard" "tmpfiles" ]

def main [
  --dry-run                # Print what would be updated without writing files
  --only: list<string>     # Optional subset of modules to update
]: nothing -> nothing {
  let root = ($env.FILE_PWD | path dirname | path expand)
  let targets = if $only != null and ($only | is-not-empty) {
    for m in $only {
      if $m not-in $MODULES {
        error make { msg: $"Unknown module `($m)`; expected one of: ($MODULES | str join ', ')" }
      }
    }
    $only
  } else {
    $MODULES
  }

  for mod in $targets {
    print $"=== Updating ($mod) ==="
    let script = ($root | path join $mod "schema" "update.nu")
    if $dry_run {
      ^nu $script --dry-run
    } else {
      ^nu $script
    }
  }
}
