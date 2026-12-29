# typed.fstab

Eval-time validator and generator for Linux `/etc/fstab` and NixOS `fileSystems.<name>.options`,
extracted from `util-linux` (`libmount`) and the Linux kernel (`fs_parameter_spec` tables).

Invalid mount options (e.g. misspelled `compress=zstd:3`, out-of-range compression levels, bad octal
masks, or contradictory flags) normally only fail at boot or mount time. `typed.fstab` validates
VFS, systemd `x-systemd.*`, and per-filesystem mount options during Nix evaluation and verifies
generated `fstab` files with `findmnt --verify` at build time.

## Usage

### NixOS

Import `nixosModules.fstab` (or `nixosModules.default`). Configure mounts under
`typed.fstab.fileSystems` (forwarded to `fileSystems`), or set `typed.fstab.checkExisting = true` to
also validate existing `config.fileSystems` entries (such as from `hardware-configuration.nix` or
`disko`):

```nix
{
  imports = [ inputs.typed.nixosModules.fstab ];

  typed.fstab = {
    checkExisting = true;

    fileSystems."/" = {
      device = "/dev/disk/by-label/nixos";
      fsType = "btrfs";
      options = [
        "subvol=@"
        "compress=zstd:3"
        "noatime"
        "discard=async"
      ];
    };
  };
}
```

### Standalone

```nix
let
  fs = inputs.typed.lib.fstab;
in
{
  # Validate a single option list
  check = fs.validateMountOptions {
    fsType = "btrfs";
    options = [ "subvol=@" "compress=zstd:3" "noatime" ];
  };

  # Build and verify etc/fstab with findmnt --verify
  pkg = fs.buildConfig {
    inherit pkgs;
    config = import ./fstab/examples/workstation.nix;
  };
}
```

## What it checks

- **VFS & userspace options** extracted from `util-linux` `libmount/src/optmap.c` (`defaults`, `ro`,
  `rw`, `noatime`, `relatime`, `strictatime`, `noexec`, `nosuid`, `nodev`, `bind`, `rbind`,
  `nofail`, `noauto`, `_netdev`, `verity.*`, etc.).
- **Per-filesystem options** extracted from Linux kernel `fs_parameter_spec` tables for `btrfs`,
  `ext4` (`ext2`/`ext3`), `xfs`, `vfat`/`msdos`, `nfs`/`nfs4`, `tmpfs`, `f2fs`, `ntfs3`, `overlay`,
  `erofs`, `squashfs`, `fuse`, `cifs`/`smb3`, `proc`, and `sysfs`, plus curated `zfs`, `swap`, and
  `x-systemd.*` options.
- **Value validation**: btrfs compression algorithms and levels (`zstd:-15..15`, `zlib:1..9`), octal
  masks/modes (`umask`, `fmask`, `dmask`, `mode`), byte sizes (`4G`, `50%`), NFS/CIFS versions and
  protocols, XFS `logbufs` (`2..8`), systemd durations (`30s`, `5min`, `infinity`), and enums with
  spelling suggestions.
- **Cross-checks & warnings**: contradictory options (`ro` + `rw`, `noatime` + `strictatime`,
  `exec` + `noexec`, `suid` + `nosuid`, `auto` + `noauto`, `<opt>` + `no<opt>`), conflicting
  duplicates, deprecated options (btrfs `ssd`, `space_cache=v1`, `autodefrag`, bare `discard`; ext4
  `nobarrier`, `barrier=0`, `data=writeback`), duplicate mount points, and newline/whitespace/comma
  safety.

## API

| Export                                                              | Purpose                                                                |
| ------------------------------------------------------------------- | ---------------------------------------------------------------------- |
| `lib.fstab.validateMountOptions { fsType, options }`                | Validate a mount option list; returns `{ errors, warnings, options }`. |
| `lib.fstab.validateEntry entry`                                     | Validate a single mount entry and render its `/etc/fstab` line.        |
| `lib.fstab.mkConfig cfg`                                            | Validate and render `{ fileSystems }`; throws on error.                |
| `lib.fstab.checkConfig cfg`                                         | Non-throwing check returning `{ errors, warnings, problems, text }`.   |
| `lib.fstab.evalConfig { modules, specialArgs ? {} }`                | Evaluate modules with file-location tracking.                          |
| `lib.fstab.buildConfig { pkgs, modules?, config?, verify?, name? }` | Build `etc/fstab` and verify with `findmnt --verify --tab-file`.       |
| `lib.fstab.module`                                                  | Reusable module (`fileSystems`, `assertions`, `warnings`).             |
| `nixosModules.fstab`                                                | NixOS module exposing `typed.fstab` (`fileSystems`, `checkExisting`).  |

## Schemas & testing

```sh
nix flake check
nu fstab/schema/update.nu --dry-run
```
