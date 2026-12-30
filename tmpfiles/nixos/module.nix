# NixOS integration: `tmpfiles.d(5)` rules declared under `typed.tmpfiles.rules`
# are validated at eval time and forwarded to `systemd.tmpfiles.rules`. Setting
# `typed.tmpfiles.checkExisting = true` also validates all `config.systemd.tmpfiles.rules`
# entries (including raw rules from other modules) via NixOS `assertions` and
# `warnings`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  tmpfilesLib = import ../lib { inherit lib; };
  cfg = config.typed.tmpfiles;
  hasConfig = cfg.rules != [ ] || cfg.assertions != [ ] || cfg.warnings != [ ];

  existingChecked = tmpfilesLib.checkRules config.systemd.tmpfiles.rules;
in
{
  options.typed.tmpfiles = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        tmpfilesLib.module
        { _module.args.pkgs = pkgs; }
        {
          options.checkExisting = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Whether to also validate all `config.systemd.tmpfiles.rules`
              entries (including raw strings declared outside `typed.tmpfiles`)
              and report any problems via NixOS `assertions` and `warnings`.
            '';
          };
        }
      ];
    };
    default = { };
    description = ''
      `systemd-tmpfiles` (`tmpfiles.d(5)`) rules validated at evaluation time
      and forwarded to `systemd.tmpfiles.rules`.
    '';
  };

  config = lib.mkMerge [
    (lib.mkIf hasConfig {
      # Force evaluation of `cfg.result` so eval-time validation errors,
      # assertions, and warnings fire before building the system configuration.
      systemd.tmpfiles.rules = cfg.result.lines;
    })
    (lib.mkIf cfg.checkExisting {
      assertions = [
        {
          assertion = existingChecked.errors == [ ];
          message = tmpfilesLib.internal.report existingChecked.errors;
        }
      ];
      warnings = map (w: "typed-tmpfiles.nix: ${w}") existingChecked.warnings;
    })
  ];
}
