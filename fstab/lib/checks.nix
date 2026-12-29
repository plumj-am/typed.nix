# Cross-option, per-entry, and whole-fstab semantic checks and warnings.
{
  lib,
  schema,
}:
let
  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    foldl'
    length
    ;
  inherit (lib)
    concatMap
    concatStringsSep
    hasPrefix
    optional
    optionals
    ;

  # Check per-option caveats and deprecations beyond schema `deprecated`.
  optionWarnings =
    fsType: opt:
    let
      c = schema.canonicalFsType fsType;
    in
    optional (opt.spec != null && opt.spec ? deprecated) opt.spec.deprecated
    ++ optional (
      c == "btrfs" && opt.key == "space_cache" && (!opt.hasValue || opt.value == "v1")
    ) "btrfs `space_cache=v1` (or bare `space_cache`) is deprecated; use `space_cache=v2`"
    ++ optional (
      c == "btrfs" && opt.key == "discard" && !opt.hasValue
    ) "btrfs bare `discard` performs synchronous trim; prefer `discard=async` or periodic fstrim"
    ++ optional (
      c == "ext4" && opt.key == "barrier" && opt.hasValue && opt.value == "0"
    ) "ext4 `barrier=0` disables write barriers and risks data loss on power failure"
    ++ optional (
      c == "ext4" && opt.key == "data" && opt.hasValue && opt.value == "writeback"
    ) "ext4 `data=writeback` does not guarantee data ordering on crash";

  # Check contradictions and duplicate conflicting options within a single mount's option list.
  checkOptionList =
    fsType: parsedOpts:
    let
      c = schema.canonicalFsType fsType;
      keys = map (o: o.key) parsedOpts;
      has = k: elem k keys;

      # 1. Schema-defined VFS contradiction pairs (ro+rw, exec+noexec, noatime+strictatime, etc.)
      vfsContradictions = concatMap (
        pair:
        let
          a = elemAt pair 0;
          b = elemAt pair 1;
        in
        optional (has a && has b) "contradictory mount options `${a}` and `${b}`"
      ) schema.contradictions;

      # 2. Automatic <opt> + no<opt> contradictions within the same mount (e.g. discard + nodiscard,
      #    barrier + nobarrier, delalloc + nodelalloc, datacow + nodatacow, acl + noacl)
      #    excluding pairs already covered by schema.contradictions.
      alreadyPaired = concatMap (p: [
        "${elemAt p 0}:${elemAt p 1}"
        "${elemAt p 1}:${elemAt p 0}"
      ]) schema.contradictions;

      noNegContradictions = concatMap (
        k:
        let
          neg = "no${k}";
        in
        optional (
          !hasPrefix "no" k && has neg && !elem "${k}:${neg}" alreadyPaired
        ) "contradictory mount options `${k}` and `${neg}`"
      ) (lib.unique keys);

      # 3. Filesystem-specific contradictions
      fsContradictions =
        optional (
          c == "nfs" && has "hard" && has "soft"
        ) "contradictory NFS mount options `hard` and `soft`"
        ++ optional (c == "nfs" && has "bg" && has "fg") "contradictory NFS mount options `bg` and `fg`"
        ++ optional (
          c == "tmpfs" && has "inode32" && has "inode64"
        ) "contradictory tmpfs mount options `inode32` and `inode64`"
        ++ optional (
          c == "ext4" && has "grpid" && has "nogrpid"
        ) "contradictory ext4 mount options `grpid` and `nogrpid`"
        ++ optional (
          c == "ext4" && has "dioread_lock" && has "dioread_nolock"
        ) "contradictory ext4 mount options `dioread_lock` and `dioread_nolock`";

      # 4. Duplicate keys with different values (except repeatable options like btrfs `device`,
      #    overlay `lowerdir`, systemd `x-systemd.requires` / `x-systemd.before` / `x-systemd.after` /
      #    `x-systemd.wanted-by` / `x-systemd.required-by` / `x-systemd.requires-mounts-for` /
      #    `x-systemd.graceful-option` / `x-systemd.extra-mount-option`).
      repeatableKeys = [
        "device"
        "lowerdir"
        "lowerdir+"
        "datadir+"
        "x-systemd.requires"
        "x-systemd.requires-mounts-for"
        "x-systemd.before"
        "x-systemd.after"
        "x-systemd.wanted-by"
        "x-systemd.required-by"
        "x-systemd.graceful-option"
        "x-systemd.extra-mount-option"
      ];

      byKey = foldl' (
        acc: o:
        acc
        // {
          ${o.key} = (acc.${o.key} or [ ]) ++ [ o.raw ];
        }
      ) { } parsedOpts;

      dupErrors = concatMap (
        k:
        let
          vals = lib.unique byKey.${k};
        in
        optional (
          !elem k repeatableKeys && length vals > 1
        ) "conflicting duplicate mount option `${k}`: ${concatStringsSep ", " vals}"
      ) (attrNames byKey);

      dupWarnings = concatMap (
        k:
        let
          raws = byKey.${k};
          vals = lib.unique raws;
        in
        optional (
          !elem k repeatableKeys && length raws > 1 && length vals == 1
        ) "duplicate mount option `${k}`"
      ) (attrNames byKey);

      optWarns = concatMap (optionWarnings fsType) parsedOpts;
    in
    {
      errors = vfsContradictions ++ noNegContradictions ++ fsContradictions ++ dupErrors;
      warnings = dupWarnings ++ optWarns;
    };

  # Per-entry checks combining mountPoint, device, fsType, options, dump, pass.
  checkEntry =
    entry: parsedOpts:
    let
      c = schema.canonicalFsType entry.fsType;
      keys = map (o: o.key) parsedOpts;
      has = k: elem k keys;
      isBind = has "bind" || has "rbind";
      noFsckTypes = [
        "btrfs"
        "tmpfs"
        "proc"
        "sysfs"
        "nfs"
        "cifs"
        "overlay"
        "squashfs"
        "erofs"
        "zfs"
        "swap"
        "none"
        "devtmpfs"
        "devpts"
        "ramfs"
        "efivarfs"
        "cgroup2"
        "fuse"
        "virtiofs"
        "9p"
      ];

      errors = optional (
        entry.fsType == "none" && !isBind && entry.mountPoint != "swap" && entry.mountPoint != "none"
      ) "fsType `none` requires `bind` or `rbind` in options (or a swap entry)";

      warnings =
        optional (
          isBind && entry.fsType != "none" && entry.fsType != "auto"
        ) "bind mount specifies fsType `${entry.fsType}`; normally `none` is used for bind mounts"
        ++ optional (
          entry.fsType == "swap" && entry.mountPoint != "none" && entry.mountPoint != "swap"
        ) "swap entry has mountPoint `${entry.mountPoint}`; normally `none` or `swap`"
        ++ optional (
          entry.pass == 1 && entry.mountPoint != "/"
        ) "fsck pass `1` is reserved for the root filesystem `/`; use `2` or `0` for `${entry.mountPoint}`"
        ++ optional (
          entry.pass != 0 && (elem c noFsckTypes || hasPrefix "fuse." entry.fsType)
        ) "filesystem type `${entry.fsType}` does not use fsck; set `pass = 0`";
    in
    {
      inherit errors warnings;
    };

  # Whole-fstab cross-checks across all mount entries.
  checkWhole =
    entries:
    let
      byMount = foldl' (
        acc: e:
        if e.mountPoint == "none" || e.mountPoint == "swap" then
          acc
        else
          acc
          // {
            ${e.mountPoint} = (acc.${e.mountPoint} or 0) + 1;
          }
      ) { } entries;

      dupMounts = concatMap (mp: optional (byMount.${mp} > 1) "duplicate fstab mount point `${mp}`") (
        attrNames byMount
      );

      pass1Entries = filter (e: e.pass == 1) entries;
      multiPass1 = optional (length pass1Entries > 1) (
        "multiple fstab entries have fsck pass `1`: "
        + concatStringsSep ", " (map (e: e.mountPoint) pass1Entries)
      );
    in
    {
      errors = dupMounts;
      warnings = multiPass1;
    };
in
{
  inherit
    optionWarnings
    checkOptionList
    checkEntry
    checkWhole
    ;
}
