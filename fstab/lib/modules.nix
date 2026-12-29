# Reusable NixOS-style module for typed-fstab.nix: declares `fileSystems`,
# `assertions`, and `warnings`, tracks file locations via
# `definitionsWithLocations`, and produces one consolidated error report.
{
  checkConfig',
  version,
  fstabLib,
}:
{
  lib,
  config,
  options,
  ...
}:
let
  inherit (lib)
    filter
    mkOption
    types
    ;

  shared = import ../../lib/modules.nix { inherit lib; };
  inherit (shared) filesFor;

  checked = checkConfig' {
    inherit (config) fileSystems;
  };

  attachFiles =
    p:
    let
      files = if p.scope == "fileSystems" then filesFor options.fileSystems p.path else [ ];
    in
    p // { inherit files; };

  errors = map attachFiles checked.problems;
  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report = shared.formatReport errors failedAssertions;

  fsEntryType = types.submodule (
    { name, ... }:
    {
      options = {
        mountPoint = mkOption {
          type = types.str;
          default = name;
          description = "Location of the mounted file system.";
        };

        device = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Block device, UUID=, LABEL=, PARTUUID=, NFS share, or pseudo-fs source.";
        };

        label = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Label of the device (NixOS shorthand for `/dev/disk/by-label/<label>`).";
        };

        fsType = mkOption {
          type = types.str;
          default = "auto";
          description = "Type of the file system (e.g. `btrfs`, `ext4`, `vfat`, `tmpfs`, `nfs`).";
        };

        options = mkOption {
          type = types.listOf types.str;
          default = [ "defaults" ];
          description = "Mount options passed to `mount(8)` / `fstab(5)`.";
        };

        dump = mkOption {
          type = types.int;
          default = 0;
          description = "Dump frequency field in `/etc/fstab` (0 or 1).";
        };

        pass = mkOption {
          type = types.int;
          default = 0;
          description = "Fsck pass number in `/etc/fstab` (0, 1, or 2).";
        };

        neededForBoot = mkOption {
          type = types.bool;
          default = false;
          description = "NixOS option forwarded to `fileSystems.<name>.neededForBoot`.";
        };

        depends = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "NixOS option forwarded to `fileSystems.<name>.depends`.";
        };
      };
    }
  );
in
{
  options = {
    fileSystems = mkOption {
      type = types.attrsOf fsEntryType;
      default = { };
      example = {
        "/" = {
          device = "/dev/disk/by-label/nixos";
          fsType = "btrfs";
          options = [
            "subvol=@"
            "compress=zstd:3"
            "noatime"
          ];
        };
        "/boot" = {
          device = "/dev/disk/by-label/ESP";
          fsType = "vfat";
          options = [
            "umask=0077"
            "fmask=0077"
            "dmask=0077"
          ];
        };
      };
      description = ''
        Filesystem mount definitions (`fileSystems`), validated at evaluation
        time against Linux kernel and `util-linux` mount option schemas.
      '';
    };

    assertions = shared.assertionsOption;
    warnings = shared.warningsOption;

    problems = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "What `result` reports: { errors, assertions, warnings }.";
    };

    result = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "The validated fstab config: { fileSystems, text, entryCount, warnings }.";
    };
  };

  config = {
    _module.args.fstab = fstabLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-fstab.nix: invalid fstab configuration (schema ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-fstab.nix: ${w}") {
          inherit (config) fileSystems;
          inherit (checked) text entryCount;
          inherit warnings;
        } warnings;
  };
}
