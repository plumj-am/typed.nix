# NixOS integration: Git configuration declared under `typed.gitconfig` is
# validated at eval time against `programs.git.package`, then forwarded to
# `programs.git.config` (when `programs.git.enable` is true) or written to
# `environment.etc.gitconfig` directly.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  gitPkg = config.programs.git.package or pkgs.git;
  gitconfigLib = (import ../lib { inherit lib; }).forGit gitPkg;
  cfg = config.typed.gitconfig;
  hasConfig =
    cfg.settings != { }
    || cfg.includes != [ ]
    || cfg.includeIf != [ ]
    || cfg.assertions != [ ]
    || cfg.warnings != [ ];
in
{
  options.typed.gitconfig = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        gitconfigLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      Git configuration (`gitconfig`), validated at evaluation time against
      `programs.git.package`.
    '';
  };

  config = lib.mkIf hasConfig {
    programs.git.config = lib.mkIf (
      config.programs.git.enable && cfg.result.gitConfig != [ ]
    ) cfg.result.gitConfig;
    environment.etc.gitconfig = lib.mkIf (!config.programs.git.enable && cfg.result.text != "") {
      text = cfg.result.text;
    };
  };
}
