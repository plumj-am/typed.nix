# NixOS integration: `fileSystems` declared under `typed.fstab.fileSystems`
# are validated at eval time and forwarded to `fileSystems`. Setting
# `typed.fstab.checkExisting = true` also validates all other `config.fileSystems`
# entries (e.g. from `hardware-configuration.nix` or `disko`) via NixOS
# `assertions` and `warnings`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  fstabLib = import ../lib { inherit lib; };
  cfg = config.typed.fstab;
  hasFileSystems = cfg.fileSystems != { };

  # Convert a typed.fstab entry into a NixOS `fileSystems.<name>` attribute set
  # (omitting fstab-only fields like `dump` and `pass` that NixOS derives itself).
  toNixosFileSystem =
    entry:
    {
      inherit (entry)
        mountPoint
        fsType
        options
        neededForBoot
        depends
        ;
    }
    // lib.optionalAttrs (entry.device != null) { inherit (entry) device; }
    // lib.optionalAttrs (entry.label != null) { inherit (entry) label; };

  # Validate pre-existing NixOS `config.fileSystems` entries not already
  # validated via `typed.fstab.fileSystems`.
  otherFileSystems = builtins.removeAttrs config.fileSystems (builtins.attrNames cfg.fileSystems);
  existingNormalized = lib.mapAttrs (
    mountPoint: fs:
    {
      mountPoint = fs.mountPoint or mountPoint;
      fsType = fs.fsType or "auto";
      options = fs.options or [ "defaults" ];
      dump = 0;
      pass = 0;
    }
    // lib.optionalAttrs ((fs.device or null) != null) { inherit (fs) device; }
    // lib.optionalAttrs ((fs.label or null) != null) { inherit (fs) label; }
  ) otherFileSystems;

  existingChecked = fstabLib.checkConfig { fileSystems = existingNormalized; };
in
{
  options.typed.fstab = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        fstabLib.module
        { _module.args.pkgs = pkgs; }
        {
          options.checkExisting = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Whether to also validate existing NixOS `config.fileSystems`
              entries (declared outside `typed.fstab.fileSystems`, such as in
              `hardware-configuration.nix` or `disko`) and report any problems
              via NixOS `assertions` and `warnings`.
            '';
          };
        }
      ];
    };
    default = { };
    description = ''
      Linux `fstab` / `fileSystems` mount definitions validated at evaluation
      time and forwarded to NixOS `fileSystems`.
    '';
  };

  config = lib.mkMerge [
    (lib.mkIf hasFileSystems {
      # Force evaluation of `cfg.result` so eval-time validation errors,
      # assertions, and warnings fire before building the system configuration.
      fileSystems = lib.mapAttrs (_: toNixosFileSystem) cfg.result.fileSystems;
    })
    (lib.mkIf cfg.checkExisting {
      assertions = [
        {
          assertion = existingChecked.errors == [ ];
          message = fstabLib.internal.report existingChecked.errors;
        }
      ];
      warnings = map (w: "typed-fstab.nix: ${w}") existingChecked.warnings;
    })
  ];
}
