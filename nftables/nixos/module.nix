# NixOS integration: nftables tables declared under `typed.nftables` are
# validated at eval time and wired into `networking.nftables.ruleset` and
# `networking.nftables.flushRuleset`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  nftablesLib = import ../lib { inherit lib; };
  cfg = config.typed.nftables;
  hasConfig = cfg.tables != { } || cfg.flushRuleset;
in
{
  options.typed.nftables = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        nftablesLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      Linux nftables firewall ruleset validated at evaluation time and emitted
      into `networking.nftables.ruleset`.
    '';
  };

  config = lib.mkIf hasConfig {
    networking.nftables.enable = lib.mkDefault true;
    networking.nftables.flushRuleset = lib.mkDefault cfg.flushRuleset;
    # Force evaluation of `cfg.result` so eval-time validation errors,
    # assertions, and warnings fire before building the system configuration.
    networking.nftables.ruleset = cfg.result.tablesText;
  };
}
