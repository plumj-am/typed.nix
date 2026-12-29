#!/usr/bin/env nu
# Build nftables.src from this flake's nixpkgs input, unpack it, and regenerate
# nftables/schema/nftables-<version>.json.
#
# Usage:
#   nu nftables/schema/update.nu
#   nu nftables/schema/update.nu --dry-run

def main [
  --dry-run  # Preview without writing schema JSON
]: nothing -> nothing {
  let schema_dir = ($env.FILE_PWD | path expand)
  let repo_dir = ($schema_dir | path dirname | path dirname)
  let generate_script = ($schema_dir | path join "generate.nu")

  print "Querying nftables version from flake nixpkgs input..."
  let ver_res = (
    ^nix eval
      --raw
      --inputs-from $repo_dir
      "nixpkgs#nftables.version"
    | complete
  )
  if $ver_res.exit_code != 0 {
    print --stderr $ver_res.stderr
    error make { msg: "failed to evaluate nixpkgs#nftables.version" }
  }
  let nft_ver = ($ver_res.stdout | str trim)

  print $"Building nixpkgs#nftables.src \(($nft_ver)\)..."
  let src_res = (
    ^nix build
      --no-link
      --print-out-paths
      --inputs-from $repo_dir
      "nixpkgs#nftables.src"
    | complete
  )
  if $src_res.exit_code != 0 {
    print --stderr $src_res.stderr
    error make { msg: "failed to build nixpkgs#nftables.src" }
  }
  let src_tarball = ($src_res.stdout | lines | get --optional 0 | default "" | str trim)
  if ($src_tarball | is-empty) {
    error make { msg: "nix build did not return an output path for nixpkgs#nftables.src" }
  }

  let tmp = (mktemp --directory)
  try {
    let unpack_res = (
      ^sh -c 'xz --decompress --stdout "$1" | (cd "$2" && tar -xf -)' -- $src_tarball $tmp
      | complete
    )
    if $unpack_res.exit_code != 0 {
      print --stderr $unpack_res.stderr
      error make { msg: $"failed to unpack ($src_tarball)" }
    }

    let unpacked_dir = ($tmp | path join $"nftables-($nft_ver)")
    let src_dir = if ($unpacked_dir | path exists) {
      $unpacked_dir
    } else {
      ls $tmp | where type == "dir" | get 0.name
    }

    let args = if $dry_run {
      [$generate_script "--src" $src_dir "--version" $nft_ver "--dry-run"]
    } else {
      [$generate_script "--src" $src_dir "--version" $nft_ver]
    }
    ^nu ...$args
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }

  rm --recursive --force $tmp
}
