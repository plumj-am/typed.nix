#!/usr/bin/env nu
# Extract Linux VFS/userspace mount options (from util-linux libmount optmap.c)
# and per-filesystem mount options (from nixpkgs Linux kernel source), enriched
# with systemd x-systemd.*, zfs, swap, value parsers, and contradiction rules.
#
# Usage:
#   nu fstab/schema/generate.nu [--dry-run] [--kernel-src <tarball>] [--util-linux-src <tarball>]

const KERNEL_FS_FILES = [
  { fs: "btrfs",    file: "fs/btrfs/super.c",          tables: [ "btrfs_fs_parameters" ] }
  { fs: "ext4",     file: "fs/ext4/super.c",           tables: [ "ext4_param_specs" ] }
  { fs: "xfs",      file: "fs/xfs/xfs_super.c",        tables: [ "xfs_fs_parameters" ] }
  { fs: "vfat",     file: "fs/fat/inode.c",            tables: [ "fat_param_spec" "vfat_param_spec" ] }
  { fs: "msdos",    file: "fs/fat/inode.c",            tables: [ "fat_param_spec" "msdos_param_spec" ] }
  { fs: "nfs",      file: "fs/nfs/fs_context.c",       tables: [ "nfs_fs_parameters" ] }
  { fs: "tmpfs",    file: "mm/shmem.c",                tables: [ "shmem_fs_parameters" ] }
  { fs: "f2fs",     file: "fs/f2fs/super.c",           tables: [ "f2fs_param_specs" ] }
  { fs: "ntfs3",    file: "fs/ntfs3/super.c",          tables: [ "ntfs_fs_parameters" ] }
  { fs: "overlay",  file: "fs/overlayfs/params.c",     tables: [ "ovl_parameter_spec" ] }
  { fs: "erofs",    file: "fs/erofs/super.c",          tables: [ "erofs_fs_parameters" ] }
  { fs: "squashfs", file: "fs/squashfs/super.c",       tables: [ "squashfs_fs_parameters" ] }
  { fs: "fuse",     file: "fs/fuse/inode.c",           tables: [ "fuse_fs_parameters" ] }
  { fs: "cifs",     file: "fs/smb/client/fs_context.c", tables: [ "smb3_fs_parameters" ] }
  { fs: "proc",     file: "fs/proc/root.c",            tables: [ "proc_fs_parameters" ] }
  { fs: "sysfs",    file: "fs/sysfs/mount.c",          tables: [] }
]

const FS_ALIASES = {
  ext2: "ext4"
  ext3: "ext4"
  fat: "vfat"
  nfs4: "nfs"
  overlayfs: "overlay"
  smb3: "cifs"
}

const EXTRA_KNOWN_FS_TYPES = [
  "auto"
  "none"
  "swap"
  "zfs"
  "bcachefs"
  "exfat"
  "iso9660"
  "udf"
  "virtiofs"
  "9p"
  "devtmpfs"
  "devpts"
  "ramfs"
  "debugfs"
  "tracefs"
  "securityfs"
  "efivarfs"
  "cgroup2"
  "binfmt_misc"
  "hugetlbfs"
  "mqueue"
  "pstore"
  "bpf"
  "fuseblk"
]

const CONTRADICTIONS = [
  [ "ro" "rw" ]
  [ "exec" "noexec" ]
  [ "suid" "nosuid" ]
  [ "dev" "nodev" ]
  [ "sync" "async" ]
  [ "auto" "noauto" ]
  [ "atime" "noatime" ]
  [ "noatime" "strictatime" ]
  [ "noatime" "relatime" ]
  [ "relatime" "strictatime" ]
  [ "diratime" "nodiratime" ]
  [ "lazytime" "nolazytime" ]
  [ "user" "nouser" ]
  [ "users" "nousers" ]
  [ "owner" "noowner" ]
  [ "group" "nogroup" ]
  [ "mand" "nomand" ]
  [ "iversion" "noiversion" ]
  [ "symfollow" "nosymfollow" ]
  [ "silent" "loud" ]
  [ "sub" "nosub" ]
]

def sort-record [rec: record]: nothing -> record {
  if ($rec | is-empty) {
    return {}
  }
  $rec
  | transpose key val
  | sort-by key
  | reduce --fold {} {|row, acc| $acc | insert $row.key $row.val }
}

def strip-c-comments [text: string]: nothing -> string {
  $text
  | str replace --regex --all '/\*[\s\S]*?\*/' ' '
  | str replace --regex --all '//[^\n]*' ''
}

def extract-c-array-body [text: string, array_name: string]: nothing -> string {
  let pat = ($array_name + '\s*\[\s*\]\s*=\s*\{([\s\S]*?)\n\};')
  let m = ($text | parse --regex $pat)
  if ($m | is-empty) {
    ""
  } else {
    $m | first | get capture0
  }
}

def parse-constant-tables [text: string]: nothing -> record {
  let clean = (strip-c-comments $text)
  let matches = ($clean | parse --regex 'struct\s+constant_table\s+([A-Za-z0-9_]+)\s*\[\s*\]\s*=\s*\{([\s\S]*?)\};')
  mut tables = {}
  for m in $matches {
    let name = $m.capture0
    let body = $m.capture1
    let vals = (
      $body
      | parse --regex '\{\s*"([^"]+)"\s*,'
      | get capture0
      | uniq
    )
    $tables = ($tables | insert $name $vals)
  }
  $tables
}

def map-fsparam-type [macro: string]: nothing -> record {
  match $macro {
    "fsparam_flag" => { value: "none", parser: "flag", flag_no: false }
    "fsparam_flag_no" => { value: "none", parser: "flag", flag_no: true }
    "fsparam_bool" => { value: "required", parser: "bool", flag_no: false }
    "fsparam_u32" => { value: "required", parser: "uint", flag_no: false }
    "fsparam_u64" => { value: "required", parser: "uint", flag_no: false }
    "fsparam_s32" => { value: "required", parser: "int", flag_no: false }
    "fsparam_u32oct" => { value: "required", parser: "octal", flag_no: false }
    "fsparam_uid" => { value: "required", parser: "uidGid", flag_no: false }
    "fsparam_gid" => { value: "required", parser: "uidGid", flag_no: false }
    "fsparam_string" => { value: "required", parser: "string", flag_no: false }
    "fsparam_string_empty" => { value: "required", parser: "stringEmpty", flag_no: false }
    "fsparam_file_or_string" => { value: "required", parser: "string", flag_no: false }
    "fsparam_bdev" => { value: "required", parser: "path", flag_no: false }
    "fsparam_fd" => { value: "required", parser: "uint", flag_no: false }
    "fsparam_enum" => { value: "required", parser: "enum", flag_no: false }
    _ => { value: "required", parser: "string", flag_no: false }
  }
}

def merge-option-spec [existing: any, incoming: record]: nothing -> record {
  if $existing == null {
    return $incoming
  }
  # When a kernel fs registers both fsparam_flag("opt") and fsparam_string/enum/bool/u32("opt"),
  # the option accepts an optional value.
  let merged_value = if ($existing.value == "none" and $incoming.value == "required") or ($existing.value == "required" and $incoming.value == "none") {
    "optional"
  } else if $existing.value == "optional" or $incoming.value == "optional" {
    "optional"
  } else {
    $incoming.value
  }

  let base = if $existing.parser == "flag" and $incoming.parser != "flag" {
    $incoming
  } else if $incoming.parser == "flag" and $existing.parser != "flag" {
    $existing
  } else if $existing.parser == "enum" {
    $existing
  } else {
    $incoming
  }

  $base | upsert value $merged_value
}

def parse-fs-parameters [text: string, table_names: list<string>]: nothing -> record {
  let clean = (strip-c-comments $text)
  let enums = (parse-constant-tables $text)
  mut opts = {}

  for tname in $table_names {
    let body = (extract-c-array-body $clean $tname)
    if ($body | is-empty) {
      error make { msg: $"Could not find parameter table `($tname)`" }
    }

    # Normalize whitespace inside the table so multi-line macro calls match cleanly
    let flat = ($body | str replace --regex --all '\s+' ' ')

    # Match fsparam_*( "name", opt_id [, enum_table] )
    let calls = ($flat | parse --regex '(fsparam_[a-zA-Z0-9_]+)\s*\(\s*"([^"]+)"\s*,\s*([^,\)]+)(?:,\s*([^\)]+))?\s*\)')
    for c in $calls {
      let macro = $c.capture0
      let raw_name = $c.capture1
      let opt_id = ($c.capture2 | str trim)
      let extra_arg = ($c | get --optional capture3 | default "" | str trim)

      # Skip removed/dead kernel options
      if $macro == "fsparam_dead" or $opt_id == "Opt_removed" {
        continue
      }

      # Normalize trailing '=' (e.g. btrfs fsparam_flag("subvol=", Opt_subvol_empty))
      let name = if ($raw_name | str ends-with "=") {
        $raw_name | str substring 0..(($raw_name | str length) - 2)
      } else {
        $raw_name
      }

      let mapped = (map-fsparam-type $macro)
      mut spec = {
        value: (if ($raw_name | str ends-with "=") { "optional" } else { $mapped.value })
        parser: $mapped.parser
      }

      if $macro == "fsparam_enum" {
        let vals = ($enums | get --optional $extra_arg)
        if $vals != null and ($vals | is-not-empty) {
          $spec = ($spec | insert values $vals)
        } else {
          $spec = ($spec | upsert parser "string")
        }
      }

      let prev = ($opts | get --optional $name)
      $opts = ($opts | upsert $name (merge-option-spec $prev $spec))

      if $mapped.flag_no {
        let no_name = $"no($name)"
        let no_prev = ($opts | get --optional $no_name)
        $opts = ($opts | upsert $no_name (merge-option-spec $no_prev { value: "none", parser: "flag" }))
      }
    }

    # Also match __fsparam(..., "name", ..., fs_param_deprecated, ...)
    let dep_calls = ($flat | parse --regex '__fsparam\s*\(\s*([^,]+)\s*,\s*"([^"]+)"\s*,\s*([^,]+)\s*,\s*([^,]+)\s*,\s*([^\)]+)\s*\)')
    for c in $dep_calls {
      let ftype = ($c.capture0 | str trim)
      let name = $c.capture1
      let flags = ($c.capture3 | str trim)
      let extra = ($c.capture4 | str trim)

      let parser = match $ftype {
        "fs_param_is_enum" => "enum"
        "fs_param_is_u32" => "uint"
        "fs_param_is_s32" => "int"
        "fs_param_is_string" => "string"
        "fs_param_is_bool" => "bool"
        _ => "flag"
      }
      let val_mode = if $parser == "flag" { "none" } else { "required" }
      mut spec = { value: $val_mode, parser: $parser }
      if $parser == "enum" {
        let vals = ($enums | get --optional $extra)
        if $vals != null and ($vals | is-not-empty) {
          $spec = ($spec | insert values $vals)
        } else {
          $spec = ($spec | upsert parser "string")
        }
      }
      if ($flags | str contains "fs_param_deprecated") {
        $spec = ($spec | insert deprecated $"deprecated mount option `($name)`")
      }
      let prev = ($opts | get --optional $name)
      $opts = ($opts | upsert $name (merge-option-spec $prev $spec))
    }
  }

  $opts
}

def parse-optmap [optmap_text: string]: nothing -> record {
  let clean = (strip-c-comments $optmap_text)
  mut vfs = {}

  for entry in [
    { table: "linux_flags_map", source: "linux" }
    { table: "userspace_opts_map", source: "userspace" }
  ] {
    let body = (extract-c-array-body $clean $entry.table)
    if ($body | is-empty) {
      error make { msg: $"Could not find `($entry.table)` in optmap.c" }
    }
    let rows = ($body | parse --regex '\{\s*"([^"]+)"\s*,([^\}]+)\}')
    for r in $rows {
      let raw_name = $r.capture0
      let flags = $r.capture1

      # Skip prefix markers ("x-", "X-") and MNT_NOFSTAB options ("move")
      if ($flags | str contains "MNT_PREFIX") or ($flags | str contains "MNT_NOFSTAB") {
        continue
      }

      let parsed = if ($raw_name | str ends-with "[=]") {
        {
          name: ($raw_name | str substring 0..(($raw_name | str length) - 4))
          value: "optional"
          parser: "string"
        }
      } else if ($raw_name | str ends-with "=") {
        {
          name: ($raw_name | str substring 0..(($raw_name | str length) - 2))
          value: "required"
          parser: "string"
        }
      } else {
        {
          name: $raw_name
          value: "none"
          parser: "flag"
        }
      }

      mut spec = {
        value: $parsed.value
        parser: $parsed.parser
        source: $entry.source
      }

      # Enrich specific util-linux option parsers and deprecations
      if $parsed.name in [ "offset" "sizelimit" "verity.hashoffset" "verity.fecoffset" ] {
        $spec = ($spec | upsert parser "size")
      } else if $parsed.name == "verity.fecroots" {
        $spec = ($spec | upsert parser "uint")
      } else if $parsed.name == "verity.oncorruption" {
        $spec = ($spec | upsert parser "enum" | insert values [ "ignore" "restart" "panic" ])
      } else if $parsed.name == "mand" {
        $spec = ($spec | insert deprecated "mandatory locking (`mand`) is deprecated and removed in modern kernels")
      }

      $vfs = ($vfs | upsert $parsed.name $spec)
    }
  }

  # Add SELinux context options accepted by Linux VFS security hooks
  for ctx_opt in [ "context" "fscontext" "defcontext" "rootcontext" "seclabel" ] {
    if ($vfs | get --optional $ctx_opt) == null {
      let spec = if $ctx_opt == "seclabel" {
        { value: "none", parser: "flag", source: "linux" }
      } else {
        { value: "required", parser: "string", source: "linux" }
      }
      $vfs = ($vfs | insert $ctx_opt $spec)
    }
  }

  # Add common mount(8) / fstab options
  for extra in [
    { name: "nofail", value: "none", parser: "flag", source: "userspace" }
    { name: "bg", value: "none", parser: "flag", source: "userspace" }
    { name: "fg", value: "none", parser: "flag", source: "userspace" }
    { name: "noforget", value: "none", parser: "flag", source: "userspace" }
    { name: "x-initrd.mount", value: "none", parser: "flag", source: "systemd" }
  ] {
    if ($vfs | get --optional $extra.name) == null {
      $vfs = ($vfs | insert $extra.name { value: $extra.value, parser: $extra.parser, source: $extra.source })
    }
  }

  sort-record $vfs
}

def systemd-options []: nothing -> record {
  sort-record {
    "x-systemd.automount": { value: "none", parser: "flag", source: "systemd" }
    "x-systemd.mount-timeout": { value: "required", parser: "systemdDuration", source: "systemd" }
    "x-systemd.idle-timeout": { value: "required", parser: "systemdDuration", source: "systemd" }
    "x-systemd.device-timeout": { value: "required", parser: "systemdDuration", source: "systemd" }
    "x-systemd.device-bound": { value: "optional", parser: "bool", source: "systemd" }
    "x-systemd.requires": { value: "required", parser: "string", source: "systemd" }
    "x-systemd.requires-mounts-for": { value: "required", parser: "path", source: "systemd" }
    "x-systemd.before": { value: "required", parser: "string", source: "systemd" }
    "x-systemd.after": { value: "required", parser: "string", source: "systemd" }
    "x-systemd.wanted-by": { value: "required", parser: "string", source: "systemd" }
    "x-systemd.required-by": { value: "required", parser: "string", source: "systemd" }
    "x-systemd.makefs": { value: "none", parser: "flag", source: "systemd" }
    "x-systemd.growfs": { value: "none", parser: "flag", source: "systemd" }
    "x-systemd.rw-only": { value: "none", parser: "flag", source: "systemd" }
    "x-systemd.pcrfs": { value: "none", parser: "flag", source: "systemd" }
    "x-systemd.validatefs": { value: "none", parser: "flag", source: "systemd" }
    "x-systemd.graceful-option": { value: "required", parser: "string", source: "systemd" }
    "x-systemd.extra-mount-option": { value: "required", parser: "string", source: "systemd" }
  }
}

def zfs-options []: nothing -> record {
  sort-record {
    zfsutil: { value: "none", parser: "flag" }
    devices: { value: "none", parser: "flag" }
    nodevices: { value: "none", parser: "flag" }
    setuid: { value: "none", parser: "flag" }
    nosetuid: { value: "none", parser: "flag" }
    xattr: { value: "optional", parser: "enum", values: [ "on" "off" "sa" "dir" ] }
    noxattr: { value: "none", parser: "flag" }
    posixacl: { value: "none", parser: "flag" }
    acl: { value: "none", parser: "flag" }
    noacl: { value: "none", parser: "flag" }
    nbmand: { value: "none", parser: "flag" }
    nonbmand: { value: "none", parser: "flag" }
    readonly: { value: "none", parser: "flag" }
    mountpoint: { value: "required", parser: "string" }
  }
}

def swap-options []: nothing -> record {
  sort-record {
    pri: { value: "required", parser: "int" }
    discard: { value: "optional", parser: "enum", values: [ "once" "pages" ] }
  }
}

def enrich-fs-options [fs: string, opts: record]: nothing -> record {
  mut o = $opts

  if $fs == "btrfs" {
    $o = (
      $o
      | upsert compress { value: "optional", parser: "btrfsCompress" }
      | upsert "compress-force" { value: "optional", parser: "btrfsCompress" }
      | upsert max_inline { value: "required", parser: "size" }
      | upsert space_cache {
          value: "optional"
          parser: "btrfsSpaceCache"
          values: [ "v1" "v2" ]
        }
      | upsert ssd {
          value: "none"
          parser: "flag"
          deprecated: "btrfs auto-detects SSDs; explicit `ssd` is rarely needed"
        }
      | upsert autodefrag {
          value: "none"
          parser: "flag"
          deprecated: "btrfs `autodefrag` can cause high write amplification on SSDs and large files"
        }
      | upsert norecovery {
          value: "none"
          parser: "flag"
          deprecated: "btrfs `norecovery` is deprecated; use `rescue=nologreplay`"
        }
    )
  } else if $fs == "ext4" {
    $o = (
      $o
      | upsert noacl { value: "none", parser: "flag" }
      | upsert nouser_xattr { value: "none", parser: "flag" }
      | upsert nobarrier {
          value: "none"
          parser: "flag"
          deprecated: "ext4 `nobarrier` disables write barriers and risks data loss on power failure"
        }
    )
  } else if $fs == "tmpfs" {
    $o = (
      $o
      | upsert size { value: "required", parser: "size" }
      | upsert nr_blocks { value: "required", parser: "size" }
      | upsert nr_inodes { value: "required", parser: "size" }
    )
  } else if $fs == "xfs" {
    $o = (
      $o
      | upsert allocsize { value: "required", parser: "size" }
      | upsert logbsize { value: "required", parser: "size" }
      | upsert logbufs { value: "required", parser: "xfsLogbufs" }
    )
  } else if $fs == "nfs" {
    $o = (
      $o
      | upsert vers { value: "required", parser: "nfsVers" }
      | upsert nfsvers { value: "required", parser: "nfsVers" }
      | upsert proto { value: "required", parser: "nfsProto" }
      | upsert mountproto { value: "required", parser: "nfsProto" }
      | upsert bg { value: "none", parser: "flag" }
      | upsert fg { value: "none", parser: "flag" }
      | upsert retry { value: "required", parser: "uint" }
    )
  } else if $fs == "proc" {
    $o = (
      $o
      | upsert hidepid { value: "required", parser: "procHidepid" }
    )
  } else if $fs == "cifs" {
    $o = (
      $o
      | upsert vers { value: "required", parser: "cifsVers" }
      | upsert credentials { value: "required", parser: "path" }
      | upsert cred { value: "required", parser: "path" }
    )
  }

  sort-record $o
}

def nix-build-src [repo_root: path, attr: string]: nothing -> path {
  let res = (
    ^nix build
      --no-link
      --print-out-paths
      --inputs-from $repo_root
      $attr
    | complete
  )
  if $res.exit_code != 0 {
    let err = ($res | get --optional stderr | default "" | str trim)
    error make { msg: $"Failed to build ($attr): ($err)" }
  }
  $res.stdout | lines | first | str trim
}

def nix-eval-raw [repo_root: path, attr: string]: nothing -> string {
  let res = (
    ^nix eval
      --raw
      --inputs-from $repo_root
      $attr
    | complete
  )
  if $res.exit_code != 0 {
    let err = ($res | get --optional stderr | default "" | str trim)
    error make { msg: $"Failed to evaluate ($attr): ($err)" }
  }
  $res.stdout | str trim
}

def parse-major-minor [raw: string]: nothing -> string {
  let m = ($raw | str trim | parse --regex '^([0-9]+\.[0-9]+)')
  if ($m | is-empty) {
    error make { msg: $"Cannot parse major.minor version from: ($raw)" }
  }
  $m | first | get capture0
}

def main [
  --dry-run                # Print extracted summary without writing schema JSON
  --kernel-src: path       # Optional path to Linux kernel source tarball
  --util-linux-src: path   # Optional path to util-linux source tarball
]: nothing -> nothing {
  let script_dir = ($env.CURRENT_FILE | path dirname | path expand)
  let repo_root = ($script_dir | path dirname | path dirname)

  let kernel_ver = (nix-eval-raw $repo_root "nixpkgs#legacyPackages.x86_64-linux.linuxPackages_latest.kernel.version")
  let kernel_mm = (parse-major-minor $kernel_ver)
  let ul_ver = (nix-eval-raw $repo_root "nixpkgs#legacyPackages.x86_64-linux.util-linux.version")

  let k_src = if $kernel_src != null {
    $kernel_src
  } else {
    nix-build-src $repo_root "nixpkgs#legacyPackages.x86_64-linux.linuxPackages_latest.kernel.src"
  }
  let ul_src = if $util_linux_src != null {
    $util_linux_src
  } else {
    nix-build-src $repo_root "nixpkgs#legacyPackages.x86_64-linux.util-linux.src"
  }

  let tmp_dir = (^mktemp --directory | str trim)
  let ul_prefix = $"util-linux-($ul_ver)"
  let k_prefix = $"linux-($kernel_ver)"

  let k_rel_paths = (
    $KERNEL_FS_FILES
    | get file
    | uniq
    | each {|f| $"($k_prefix)/($f)" }
  )

  # Extract needed files inside tmp_dir (portable across GNU and uutils tar)
  let extract_res = (
    do {
      cd $tmp_dir
      ^xz --decompress --stdout $ul_src | ^tar --extract --file - $"($ul_prefix)/libmount/src/optmap.c"
      ^xz --decompress --stdout $k_src | ^tar --extract --file - ...$k_rel_paths
    } | complete
  )
  if $extract_res.exit_code != 0 {
    rm --recursive --force $tmp_dir
    error make { msg: $"Failed to extract sources: ($extract_res.stderr)" }
  }

  let optmap_path = ($tmp_dir | path join $ul_prefix "libmount" "src" "optmap.c")
  let vfs_opts = (parse-optmap (open --raw $optmap_path))
  let sysd_opts = (systemd-options)

  mut filesystems = {}
  for entry in $KERNEL_FS_FILES {
    let raw_opts = if ($entry.tables | is-empty) {
      {}
    } else {
      let c_path = ($tmp_dir | path join $k_prefix $entry.file)
      parse-fs-parameters (open --raw $c_path) $entry.tables
    }
    let enriched = (enrich-fs-options $entry.fs $raw_opts)
    $filesystems = ($filesystems | insert $entry.fs { options: $enriched })
  }

  # Add curated non-kernel / pseudo filesystems
  $filesystems = (
    $filesystems
    | insert zfs { options: (zfs-options) }
    | insert swap { options: (swap-options) }
  )
  $filesystems = (sort-record $filesystems)

  rm --recursive --force $tmp_dir

  let schema = {
    schemaVersion: $kernel_mm
    kernelVersion: $kernel_ver
    utilLinuxVersion: $ul_ver
    vfs: $vfs_opts
    systemd: $sysd_opts
    filesystems: $filesystems
    fsAliases: (sort-record $FS_ALIASES)
    extraKnownFsTypes: ($EXTRA_KNOWN_FS_TYPES | sort)
    contradictions: $CONTRADICTIONS
  }

  let out_file = ($script_dir | path join $"fstab-($kernel_mm).json")
  let fs_counts = (
    $filesystems
    | transpose fs spec
    | each {|r| $"($r.fs):($r.spec.options | columns | length)" }
    | str join ", "
  )
  print $"Extracted fstab schema for Linux ($kernel_ver) + util-linux ($ul_ver):"
  print $"  VFS/userspace options: ($vfs_opts | columns | length)"
  print $"  systemd options: ($sysd_opts | columns | length)"
  print $"  filesystems: ($fs_counts)"

  if $dry_run {
    print $"[dry-run] Would write ($out_file)"
    return
  }

  $schema | to json --indent 2 | save --force $out_file
  print $"Wrote ($out_file)"
}
