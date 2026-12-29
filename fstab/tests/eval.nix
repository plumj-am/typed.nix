# Pure Nix evaluation tests for typed-fstab.nix.
# Returns `[]` on success, or a list of `{ name, detail }` failures.
{
  lib,
  pkgs ? null,
}:
let
  fstabLib = import ../lib { inherit lib; };

  hasSubstr = sub: xs: lib.any (lib.hasInfix sub) xs;

  run =
    tests:
    lib.concatMap (
      t:
      if t.ok then
        [ ]
      else
        [
          {
            inherit (t) name;
            detail = t.detail or "assertion failed";
          }
        ]
    ) tests;

  check = name: ok: detail: {
    inherit name ok detail;
  };

  allTests = [
    # 1. Schema completeness
    (check "schema-versions-nonempty" (
      fstabLib.supportedVersions != [ ]
    ) "expected at least one shipped schema version")
    (check "schema-missing-parsers-empty" (
      fstabLib.schema.missing == [ ]
    ) "missing parsers: ${builtins.toJSON fstabLib.schema.missing}")

    # 2. Valid standalone mount options across major filesystems
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "btrfs";
          options = [
            "subvol=@"
            "compress=zstd:3"
            "noatime"
            "discard=async"
            "space_cache=v2"
            "commit=120"
          ];
        };
      in
      check "valid-btrfs-options" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "ext4";
          options = [
            "defaults"
            "noatime"
            "data=ordered"
            "commit=60"
            "errors=remount-ro"
          ];
        };
      in
      check "valid-ext4-options" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "vfat";
          options = [
            "umask=0077"
            "fmask=0077"
            "dmask=0077"
            "utf8"
            "shortname=mixed"
          ];
        };
      in
      check "valid-vfat-options" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "tmpfs";
          options = [
            "size=4G"
            "mode=1777"
            "nosuid"
            "nodev"
            "huge=within_size"
          ];
        };
      in
      check "valid-tmpfs-options" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "nfs4";
          options = [
            "vers=4.2"
            "proto=tcp"
            "rsize=1048576"
            "wsize=1048576"
            "hard"
            "_netdev"
          ];
        };
      in
      check "valid-nfs4-options" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "xfs";
          options = [
            "noatime"
            "allocsize=64m"
            "logbufs=8"
            "logbsize=256k"
          ];
        };
      in
      check "valid-xfs-options" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "zfs";
          options = [
            "zfsutil"
            "noatime"
            "xattr=sa"
          ];
        };
      in
      check "valid-zfs-options" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "proc";
          options = [
            "hidepid=invisible"
            "gid=26"
          ];
        };
      in
      check "valid-proc-options" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "cifs";
          options = [
            "vers=3.1.1"
            "credentials=/run/secrets/smb"
            "uid=1000"
            "gid=100"
            "_netdev"
          ];
        };
      in
      check "valid-cifs-options" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "ext4";
          options = [
            "noatime"
            "nofail"
            "x-systemd.automount"
            "x-systemd.device-timeout=30s"
            "x-systemd.idle-timeout=5min"
            "x-systemd.mount-timeout=infinity"
            "x-systemd.requires-mounts-for=/var"
            "x-initrd.mount"
            "x-gvfs-show"
          ];
        };
      in
      check "valid-systemd-and-x-options" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )

    # 3. Value validation errors
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "btrfs";
          options = [
            "compress=zstd:99"
            "discard=bogus"
          ];
        };
      in
      check "invalid-btrfs-values" (
        hasSubstr "zstd compression level must be -15..15" r.errors
        && hasSubstr "expected one of sync, async" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "ext4";
          options = [
            "data=invalid"
            "commit=abc"
            "errors=crash"
          ];
        };
      in
      check "invalid-ext4-values" (
        hasSubstr "expected one of journal, ordered, writeback" r.errors
        && hasSubstr "expected an unsigned integer" r.errors
        && hasSubstr "expected one of continue, panic, remount-ro" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "vfat";
          options = [
            "umask=0999"
            "utf8=maybe"
          ];
        };
      in
      check "invalid-vfat-values" (
        hasSubstr "expected an octal mode/mask" r.errors && hasSubstr "expected a boolean" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "tmpfs";
          options = [
            "size=huge"
            "mode=9999"
          ];
        };
      in
      check "invalid-tmpfs-values" (
        hasSubstr "expected a byte size" r.errors && hasSubstr "expected an octal mode/mask" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "nfs";
          options = [
            "vers=5.0"
            "proto=sctp"
          ];
        };
      in
      check "invalid-nfs-values" (
        hasSubstr "expected NFS version" r.errors && hasSubstr "expected NFS protocol" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "xfs";
          options = [
            "logbufs=1"
            "allocsize=fast"
          ];
        };
      in
      check "invalid-xfs-values" (
        hasSubstr "between 2 and 8" r.errors && hasSubstr "expected a byte size" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "ext4";
          options = [
            "noatime=1"
            "commit"
          ];
        };
      in
      check "flag-value-and-missing-required-value" (
        hasSubstr "does not take a value" r.errors && hasSubstr "requires a value" r.errors
      ) (builtins.toJSON r.errors)
    )

    # 4. Unknown options, unknown fsType, and did-you-mean suggestions
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "btrfs";
          options = [
            "compres=zstd"
            "x-systemd.automont"
          ];
        };
      in
      check "did-you-mean-options" (
        hasSubstr "did you mean `compress`" r.errors
        && hasSubstr "did you mean `x-systemd.automount`" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "btrf";
          options = [ "noatime" ];
        };
      in
      check "did-you-mean-fstype"
        (hasSubstr "unknown filesystem type `btrf`; did you mean `btrfs`" r.errors)
        (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "ext4";
          options = [ "x-systemd.device-timeout=notaduration" ];
        };
      in
      check "invalid-systemd-duration" (hasSubstr "expected a systemd duration" r.errors) (
        builtins.toJSON r.errors
      )
    )

    # 5. Contradictions & duplicates
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "ext4";
          options = [
            "ro"
            "rw"
            "noatime"
            "strictatime"
            "exec"
            "noexec"
            "suid"
            "nosuid"
            "auto"
            "noauto"
          ];
        };
      in
      check "contradictory-vfs-options" (
        hasSubstr "`ro` and `rw`" r.errors
        && hasSubstr "`noatime` and `strictatime`" r.errors
        && hasSubstr "`exec` and `noexec`" r.errors
        && hasSubstr "`suid` and `nosuid`" r.errors
        && hasSubstr "`auto` and `noauto`" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "btrfs";
          options = [
            "compress=zstd:3"
            "compress=lzo"
          ];
        };
      in
      check "conflicting-duplicate-option"
        (hasSubstr "conflicting duplicate mount option `compress`" r.errors)
        (builtins.toJSON r.errors)
    )

    # 6. Deprecation warnings
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "btrfs";
          options = [
            "ssd"
            "space_cache=v1"
            "autodefrag"
            "discard"
          ];
        };
      in
      check "btrfs-deprecation-warnings" (
        r.errors == [ ]
        && hasSubstr "explicit `ssd`" r.warnings
        && hasSubstr "space_cache=v1" r.warnings
        && hasSubstr "autodefrag" r.warnings
        && hasSubstr "discard=async" r.warnings
      ) (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "ext4";
          options = [
            "nobarrier"
            "data=writeback"
          ];
        };
      in
      check "ext4-deprecation-warnings" (
        r.errors == [ ] && hasSubstr "nobarrier" r.warnings && hasSubstr "data=writeback" r.warnings
      ) (builtins.toJSON r)
    )

    # 7. Newline, whitespace, and comma safety
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "ext4";
          options = [
            "noatime\n/dev/evil /mnt ext4 defaults 0 0"
            "noatime rw"
            "noatime,nodiratime"
          ];
        };
      in
      check "newline-whitespace-comma-safety" (
        hasSubstr "contains a newline" r.errors
        && hasSubstr "contains whitespace" r.errors
        && hasSubstr "contains `,`" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.validateMountOptions {
          fsType = "auto";
          options = [ "=value" ];
        };
      in
      check "reject-leading-equals-option" (hasSubstr "must not be empty" r.errors) (
        builtins.toJSON r.errors
      )
    )
    (
      let
        r = fstabLib.validateEntry {
          mountPoint = "/sys/fs/bpf";
          fsType = "bpf";
          options = [ "defaults" ];
        };
      in
      check "pseudo-fs-default-device" (r.errors == [ ] && r.entry.device == "bpf") (builtins.toJSON r)
    )
    (
      let
        r = fstabLib.validateEntry {
          mountPoint = "/mnt/My Drive";
          device = "/dev/disk/by-label/My Drive";
          fsType = "exfat";
          options = [ "nofail" ];
        };
      in
      check "escape-spaces-in-fstab-line" (
        r.errors == [ ] && r.line == "/dev/disk/by-label/My\\040Drive /mnt/My\\040Drive exfat nofail 0 0"
      ) (builtins.toJSON r)
    )

    # 8. Entry & whole-config checks
    (
      let
        r = fstabLib.validateEntry {
          mountPoint = "relative/path";
          device = "/dev/sda1";
          fsType = "ext4";
          options = [ "defaults" ];
          dump = 2;
          pass = 3;
        };
      in
      check "invalid-entry-fields" (
        hasSubstr "must be an absolute path" r.errors
        && hasSubstr "dump must be 0 or 1" r.errors
        && hasSubstr "pass must be 0, 1, or 2" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r = fstabLib.checkConfig {
          fileSystems = {
            "/a" = {
              mountPoint = "/mnt/dup";
              device = "/dev/sda1";
              fsType = "ext4";
              options = [ "defaults" ];
            };
            "/b" = {
              mountPoint = "/mnt/dup";
              device = "/dev/sda2";
              fsType = "ext4";
              options = [ "defaults" ];
            };
          };
        };
      in
      check "duplicate-mount-point" (hasSubstr "duplicate fstab mount point `/mnt/dup`" r.errors) (
        builtins.toJSON r.errors
      )
    )

    # 9. Examples pass cleanly with zero errors and zero warnings
    (
      let
        r = fstabLib.checkConfig (import ../examples/workstation.nix);
      in
      check "example-workstation-clean" (r.errors == [ ] && r.warnings == [ ] && r.entryCount == 6) (
        builtins.toJSON r
      )
    )
    (
      let
        r = fstabLib.checkConfig (import ../examples/server.nix);
      in
      check "example-server-clean" (r.errors == [ ] && r.warnings == [ ] && r.entryCount == 4) (
        builtins.toJSON r
      )
    )

    # 10. Module system & evalConfig
    (
      let
        ev = fstabLib.evalConfig {
          modules = [ ../examples/workstation.nix ];
        };
      in
      check "evalConfig-workstation" (
        ev.entryCount == 6 && lib.hasInfix "compress=zstd:3" ev.text
      ) ev.text
    )

    # 11. NixOS module integration (forwarding + checkExisting)
    (
      let
        evalNixos =
          extraModules:
          lib.evalModules {
            modules = [
              {
                config._module.args.pkgs = pkgs;
                options.fileSystems = lib.mkOption {
                  type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
                  default = { };
                };
                options.assertions = lib.mkOption {
                  type = lib.types.listOf lib.types.anything;
                  default = [ ];
                };
                options.warnings = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                };
              }
              ../nixos/module.nix
            ]
            ++ extraModules;
          };

        good = evalNixos [
          {
            typed.fstab.fileSystems."/" = {
              device = "/dev/disk/by-label/root";
              fsType = "ext4";
              options = [ "noatime" ];
            };
            typed.fstab.checkExisting = true;
            fileSystems."/boot" = {
              device = "/dev/disk/by-label/ESP";
              fsType = "vfat";
              options = [ "umask=0077" ];
            };
          }
        ];

        badExisting = evalNixos [
          {
            typed.fstab.checkExisting = true;
            fileSystems."/" = {
              device = "/dev/sda1";
              fsType = "btrfs";
              options = [ "compres=zstd:3" ];
            };
          }
        ];
      in
      check "nixos-module-forwarding-and-checkExisting"
        (
          good.config.fileSystems."/".fsType == "ext4"
          && !(good.config.fileSystems."/" ? dump)
          && lib.all (a: a.assertion) good.config.assertions
          && lib.any (
            a: !a.assertion && lib.hasInfix "did you mean `compress`" a.message
          ) badExisting.config.assertions
        )
        (
          builtins.toJSON {
            goodAssertions = good.config.assertions;
            badAssertions = badExisting.config.assertions;
          }
        )
    )
  ];
in
run allTests
