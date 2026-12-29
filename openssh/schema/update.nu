#!/usr/bin/env nu
# Update versioned OpenSSH sshd_config schemas from nixpkgs for typed-openssh.nix.
#
# Resolves OpenSSH from the given `--nixpkgs` flake reference (defaulting to
# this repository's `flake.lock`), extracts the `major.minor` version, and:
#   - When `schema/openssh-<ver>.json` already exists, refreshes and live-verifies
#     it via `schema/generate.nu --verify-live`.
#   - When `openssh` is a new minor/major release, extracts `servconf.c` from
#     `openssh.src` and generates `schema/openssh-<ver>.json`.

def resolve-nixpkgs-ref [repo_root: path, override?: string]: nothing -> string {
  if $override != null {
    return $override
  }

  let lock_path = ($repo_root | path join "flake.lock")
  if not ($lock_path | path exists) {
    return "nixpkgs"
  }

  let lock = (open --raw $lock_path | from json)
  let locked = ($lock | get --optional nodes | get --optional nixpkgs | get --optional locked)
  if $locked == null {
    return "nixpkgs"
  }

  let kind = ($locked | get --optional type | default "" | str lowercase)
  match $kind {
    "path" => ($locked | get --optional path | default "nixpkgs")
    "github" => $"github:($locked.owner)/($locked.repo)/($locked.rev)"
    "gitlab" => $"gitlab:($locked.owner)/($locked.repo)/($locked.rev)"
    "tarball" => ($locked | get --optional url | default "nixpkgs")
    "git" => {
      let url = ($locked | get --optional url | default "")
      let rev = ($locked | get --optional rev)
      if $rev != null { $"git+($url)?rev=($rev)" } else { $"git+($url)" }
    }
    _ => "nixpkgs"
  }
}

def parse-major-minor [raw_version: string]: nothing -> string {
  let trimmed = ($raw_version | str trim)
  let parsed = ($trimmed | parse --regex '^(?<major>\d+)\.(?<minor>\d+)')
  if ($parsed | is-empty) {
    error make { msg: $"Could not parse major.minor version from '($trimmed)'" }
  }
  $"($parsed.0.major).($parsed.0.minor)"
}

def query-ssh-algorithms [ssh_bin: string]: nothing -> record {
  let queries = [
    [ key query ];
    [ ciphers cipher ]
    [ macs mac ]
    [ kex kex ]
    [ keySig key-sig ]
    [ sig sig ]
  ]
  $queries | reduce --fold {} {|row, acc|
    let out = (^$ssh_bin -Q $row.query | lines | each { str trim } | where { is-not-empty })
    $acc | insert $row.key $out
  }
}

def extract-source-file [src_path: path, work_dir: path, filename: string]: nothing -> path {
  if ($src_path | path type) == "dir" {
    let direct = ($src_path | path join $filename)
    if ($direct | path exists) {
      return $direct
    }
    let found = (glob ($src_path | path join "**" $filename))
    if ($found | is-empty) {
      error make { msg: $"Could not locate ($filename) in ($src_path)" }
    }
    return $found.0
  }

  let proc = (^tar --extract --file $src_path --directory $work_dir --wildcards $"*/($filename)" | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"Failed to extract ($filename) from ($src_path): ($proc.stderr | str trim)" }
  }

  let found = (glob ($work_dir | path join "**" $filename))
  if ($found | is-empty) {
    error make { msg: $"Extracted archive ($src_path) did not contain ($filename)" }
  }
  $found.0
}

def check-schema-diffs [schema_path: path, live_algs: record]: nothing -> list<string> {
  let existing = (open $schema_path)
  $live_algs
  | items {|cat, expected|
      let actual = ($existing | get --optional algorithms | get --optional $cat | default [])
      let missing = ($expected | where {|x| $x not-in $actual })
      let extra = ($actual | where {|x| $x not-in $expected })
      if ($missing | is-not-empty) or ($extra | is-not-empty) {
        $"($cat): missing=($missing | length), extra=($extra | length)"
      } else {
        null
      }
    }
  | compact
}

# Update OpenSSH sshd_config and ssh_config schemas from nixpkgs.
def main [
  --dry-run           # Check what would be updated without modifying files
  --nixpkgs: string   # Flake reference for nixpkgs (defaults to flake.lock)
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD
  let repo_root = ($schema_dir | path dirname | path dirname)
  let nixpkgs_ref = (resolve-nixpkgs-ref $repo_root $nixpkgs)

  let full_version = (^nix eval --raw $"($nixpkgs_ref)#openssh.version" | str trim)
  let version = (parse-major-minor $full_version)
  let openssh_out = (^nix build --no-link --print-out-paths $"($nixpkgs_ref)#openssh.out" | str trim)

  let ssh_bin = ($openssh_out | path join "bin" "ssh")
  let sshd_bin = ($openssh_out | path join "bin" "sshd")
  let server_target = ($schema_dir | path join $"openssh-($version).json")
  let client_target = ($schema_dir | path join $"client-($version).json")
  let generate_server = ($schema_dir | path join "generate.nu")
  let generate_client = ($schema_dir | path join "generate-client.nu")

  print $"nixpkgs: ($nixpkgs_ref)"
  print $"openssh: ($full_version) -> schema ($version) \(($openssh_out)\)"

  if ($server_target | path exists) and ($client_target | path exists) {
    if $dry_run {
      let live_algs = (query-ssh-algorithms $ssh_bin)
      for target in [ $server_target $client_target ] {
        let diffs = (check-schema-diffs $target $live_algs)
        if ($diffs | is-empty) {
          print $"Dry run: ($target | path basename) is up to date with OpenSSH ($full_version)."
        } else {
          print $"Dry run: ($target | path basename) would be updated \(($diffs | str join ', ')\)."
        }
      }
      return
    }

    ^nu $generate_server --ssh $ssh_bin --sshd $sshd_bin --verify-live
    ^nu $generate_client --ssh $ssh_bin --verify-live
    return
  }

  let src_path = (^nix build --no-link --print-out-paths $"($nixpkgs_ref)#openssh.src" | str trim)
  let tmp = (mktemp --directory)
  try {
    if not ($server_target | path exists) {
      let servconf_path = (extract-source-file $src_path $tmp "servconf.c")
      let out_path = if $dry_run { $tmp | path join $"openssh-($version).json" } else { $server_target }
      ^nu $generate_server --servconf $servconf_path --version $version --output $out_path --ssh $ssh_bin --sshd $sshd_bin
      if $dry_run {
        print $"Dry run: would write ($server_target | path basename) from ($servconf_path | path basename)."
      }
    }
    if not ($client_target | path exists) {
      let readconf_path = (extract-source-file $src_path $tmp "readconf.c")
      let out_path = if $dry_run { $tmp | path join $"client-($version).json" } else { $client_target }
      ^nu $generate_client --readconf $readconf_path --version $version --output $out_path --ssh $ssh_bin
      if $dry_run {
        print $"Dry run: would write ($client_target | path basename) from ($readconf_path | path basename)."
      }
    }
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }
  rm --recursive --force $tmp
}
