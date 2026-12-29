#!/usr/bin/env nu
# Generate `limits/schema/pam-<version>.json` by extracting `pam_limits` items,
# types, and unlimited keywords from nixpkgs `pkgs.linux-pam` source
# (`modules/pam_limits/pam_limits.c` and `modules/pam_limits/limits.conf.5.xml`).
#
# Usage:
#   nu limits/schema/generate.nu
#   nu limits/schema/generate.nu --pam-src /path/to/linux-pam --pam-version 1.7.4
#   nu limits/schema/generate.nu --dry-run

const ITEM_METADATA = {
  as: { parser: "rlimitUint", unit: "KB", min: 0, allowUnlimited: true }
  chroot: {
    parser: "absPath"
    allowUnlimited: false
    description: "directory to chroot the user session into"
    extension: true
  }
  core: { parser: "rlimitUint", unit: "KB", min: 0, allowUnlimited: true }
  cpu: { parser: "rlimitUint", unit: "minutes", min: 0, allowUnlimited: true }
  data: { parser: "rlimitUint", unit: "KB", min: 0, allowUnlimited: true }
  fsize: { parser: "rlimitUint", unit: "KB", min: 0, allowUnlimited: true }
  locks: { parser: "rlimitUint", unit: "count", min: 0, allowUnlimited: true }
  maxlogins: { parser: "rlimitUint", unit: "count", min: 0, allowUnlimited: true }
  maxsyslogins: { parser: "rlimitUint", unit: "count", min: 0, allowUnlimited: true }
  memlock: { parser: "rlimitUint", unit: "KB", min: 0, allowUnlimited: true }
  msgqueue: { parser: "rlimitUint", unit: "bytes", min: 0, allowUnlimited: true }
  nice: { parser: "intRange", min: -20, max: 19, allowUnlimited: false }
  nofile: { parser: "rlimitUint", unit: "count", min: 0, allowUnlimited: true }
  nonewprivs: { parser: "intRange", min: 0, max: 1, allowUnlimited: false }
  nproc: { parser: "rlimitUint", unit: "count", min: 0, allowUnlimited: true }
  priority: { parser: "intRange", min: -20, max: 19, allowUnlimited: false }
  rss: { parser: "rlimitUint", unit: "KB", min: 0, allowUnlimited: true }
  rtprio: { parser: "intRange", min: 0, max: 99, allowUnlimited: false }
  rttime: { parser: "rlimitUint", unit: "microseconds", min: 0, allowUnlimited: true }
  sigpending: { parser: "rlimitUint", unit: "count", min: 0, allowUnlimited: true }
  stack: { parser: "rlimitUint", unit: "KB", min: 0, allowUnlimited: true }
}

def extract-items-from-c [c_text: string]: nothing -> list<string> {
  $c_text
  | lines
  | each {|line|
    let m = ($line | parse --regex 'strcmp\s*\(\s*lim_item\s*,\s*"([a-z0-9_]+)"\s*\)\s*==\s*0')
    if ($m | is-empty) { null } else { $m | first | get capture0 }
  }
  | compact
  | uniq
  | sort
}

def extract-types-from-c [c_text: string]: nothing -> list<string> {
  $c_text
  | lines
  | each {|line|
    let m = ($line | parse --regex 'strcmp\s*\(\s*lim_type\s*,\s*"([^"]+)"\s*\)\s*==\s*0')
    if ($m | is-empty) { null } else { $m | first | get capture0 }
  }
  | compact
  | uniq
}

def extract-descriptions-from-xml [xml_text: string]: nothing -> record {
  # Normalize whitespace and extract <varlistentry><term>NAME</term><listitem><para>DESC</para>
  let compact_xml = ($xml_text | str replace --all --regex '\s+' ' ')
  let entries = (
    $compact_xml
    | parse --regex '<varlistentry>\s*<term>\s*([a-z0-9_]+)\s*</term>\s*<listitem>\s*<para>(.*?)</para>'
  )
  $entries | reduce --fold {} {|row, acc|
    let clean_desc = (
      $row.capture1
      | str replace --all --regex '<[^>]+>' ''
      | str replace --all --regex '\s+' ' '
      | str trim
    )
    $acc | upsert $row.capture0 $clean_desc
  }
}

def main [
  --pam-src: path          # Path to unpacked linux-pam source tree
  --pam-version: string    # Linux-PAM version string (e.g. "1.7.4")
  --out: path              # Output JSON file path (defaults to limits/schema/pam-<version>.json)
  --dry-run                # Print generated summary without writing files
]: nothing -> nothing {
  let schema_dir = ($env.FILE_PWD | path expand)
  let repo_root = ($schema_dir | path dirname | path dirname)

  let ver = if $pam_version != null {
    $pam_version
  } else {
    let ver_res = (
      ^nix eval --raw --inputs-from $repo_root "nixpkgs#linux-pam.version"
      | complete
    )
    if $ver_res.exit_code != 0 {
      print --stderr $ver_res.stderr
      error make { msg: "failed to evaluate nixpkgs#linux-pam.version" }
    }
    $ver_res.stdout | str trim
  }

  let src = if $pam_src != null {
    $pam_src
  } else {
    let build_res = (
      ^nix build --no-link --print-out-paths --inputs-from $repo_root "nixpkgs#linux-pam.src"
      | complete
    )
    if $build_res.exit_code != 0 {
      print --stderr $build_res.stderr
      error make { msg: "failed to build nixpkgs#linux-pam.src" }
    }
    $build_res.stdout | lines | get --optional 0 | default "" | str trim
  }

  let pam_limits_c = ($src | path join "modules" "pam_limits" "pam_limits.c")
  let limits_xml = ($src | path join "modules" "pam_limits" "limits.conf.5.xml")

  if not ($pam_limits_c | path exists) {
    error make { msg: $"pam_limits.c not found at ($pam_limits_c)" }
  }
  if not ($limits_xml | path exists) {
    error make { msg: $"limits.conf.5.xml not found at ($limits_xml)" }
  }

  let c_text = (open --raw $pam_limits_c)
  let xml_text = (open --raw $limits_xml)

  let c_items = (extract-items-from-c $c_text)
  let c_types = (extract-types-from-c $c_text)
  let xml_descs = (extract-descriptions-from-xml $xml_text)

  let known_names = ($ITEM_METADATA | columns)
  let unknown_in_c = ($c_items | where {|it| $it not-in $known_names })
  if ($unknown_in_c | is-not-empty) {
    error make {
      msg: $"linux-pam ($ver) defines items missing from ITEM_METADATA: ($unknown_in_c | str join ', ')"
    }
  }

  let expected_types = [ "soft" "hard" "-" ]
  for t in $expected_types {
    if $t not-in $c_types {
      error make { msg: $"expected limit type `($t)` not found in pam_limits.c" }
    }
  }

  let all_item_names = ($c_items | append "chroot" | uniq | sort)
  let items_record = (
    $all_item_names | reduce --fold {} {|name, acc|
      let meta = ($ITEM_METADATA | get $name)
      let desc = ($xml_descs | get --optional $name | default ($meta | get --optional description | default ""))
      mut entry = {
        parser: $meta.parser
        allowUnlimited: $meta.allowUnlimited
        description: $desc
      }
      if (($meta | get --optional unit) != null) {
        $entry = ($entry | insert unit $meta.unit)
      }
      if (($meta | get --optional min) != null) {
        $entry = ($entry | insert min $meta.min)
      }
      if (($meta | get --optional max) != null) {
        $entry = ($entry | insert max $meta.max)
      }
      if (($meta | get --optional extension) == true) {
        $entry = ($entry | insert extension true)
      }
      $acc | insert $name $entry
    }
  )

  let schema_doc = {
    version: $ver
    source: $"linux-pam ($ver) \(modules/pam_limits/pam_limits.c, limits.conf.5.xml\)"
    types: $c_types
    unlimitedKeywords: [ "unlimited" "infinity" "-1" ]
    items: $items_record
  }

  let out_path = if $out != null {
    $out
  } else {
    $schema_dir | path join $"pam-($ver).json"
  }

  let rendered = (($schema_doc | to json --indent 2) + "\n")

  if $dry_run {
    print $"[dry-run] Would write ($out_path) \(($all_item_names | length) items, ($c_types | length) types\)"
    return
  }

  $rendered | save --force $out_path
  print $"Wrote ($out_path) \(($all_item_names | length) items from linux-pam ($ver)\)"
}
