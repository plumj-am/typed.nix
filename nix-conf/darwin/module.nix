# nix-darwin integration: settings declared under `nix-conf.settings` are validated
# at eval time against the Nix implementation and version from `config.nix.package`,
# then forwarded to `nix.settings`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  nixConfLib = (import ../lib { inherit lib; }).forNix config.nix.package;
  inherit (config.nix-conf) result;
in
{
  options.nix-conf = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        nixConfLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = "Type-safe, version- and implementation-aware nix.conf configuration, validated during evaluation.";
  };

  config = lib.mkIf (
    config.nix-conf.settings != { }
    || config.nix-conf.includes != [ ]
    || config.nix-conf.optionalIncludes != [ ]
  ) {
    nix.settings = lib.mkIf (config.nix-conf.settings != { }) result.settings;
    nix.extraOptions = lib.mkIf (result.includeText != "") result.includeText;
  };
}
