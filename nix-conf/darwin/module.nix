# nix-darwin integration: settings declared under `typed.nix-conf.settings` are validated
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
  cfg = config.typed.nix-conf;
  inherit (cfg) result;
in
{
  options.typed.nix-conf = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        nixConfLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = "Type-safe, version- and implementation-aware nix.conf configuration, validated during evaluation.";
  };

  config = lib.mkIf (cfg.settings != { } || cfg.includes != [ ] || cfg.optionalIncludes != [ ]) {
    nix.settings = lib.mkIf (cfg.settings != { }) result.settings;
    nix.extraOptions = lib.mkIf (result.includeText != "") result.includeText;
  };
}
