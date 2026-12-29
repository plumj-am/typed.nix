# NixOS integration: `sshd_config` declared under `typed.openssh` is validated
# at eval time against the version of `config.services.openssh.package`, then
# wired into `services.openssh.extraConfig`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  opensshLib = (import ../lib { inherit lib; }).forOpenSSH config.services.openssh.package;
  cfg = config.typed.openssh;
  hasConfig = cfg.settings != { } || cfg.matchBlocks != [ ];
in
{
  options.typed.openssh = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        opensshLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      OpenSSH `sshd_config` settings and `Match` blocks, validated at evaluation
      time against `services.openssh.package`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` so eval-time validation errors and
    # assertions fire before building the system configuration.
    # Global directives are emitted before other `extraConfig` snippets so they
    # can never be captured by another module's `Match` block; `Match` blocks
    # are emitted after all global directives.
    services.openssh.extraConfig = lib.mkMerge [
      (lib.mkIf (cfg.result.globalText != "") (lib.mkBefore cfg.result.globalText))
      (lib.mkIf (cfg.result.blocksText != "") (lib.mkAfter cfg.result.blocksText))
    ];
  };
}
