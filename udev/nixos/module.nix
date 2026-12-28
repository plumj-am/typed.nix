# NixOS integration: udev rules declared under `udev-nix` are validated at
# eval time and wired into `services.udev.extraRules`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  udevLib = import ../lib { inherit lib; };
  cfg = config.udev-nix;
  hasRules = cfg.rules != [ ];
in
{
  options.udev-nix = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        udevLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      Type-safe Linux udev rules validated at evaluation time and emitted into
      `services.udev.extraRules`.
    '';
  };

  config = lib.mkIf hasRules {
    # Force evaluation of `cfg.result` so eval-time validation errors,
    # assertions, and warnings fire before building the system configuration.
    services.udev.extraRules = cfg.result.text;
  };
}
