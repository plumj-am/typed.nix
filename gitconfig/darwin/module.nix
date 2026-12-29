# nix-darwin integration: Git configuration declared under `typed.gitconfig` is
# validated at eval time against `pkgs.git`, then written to
# `environment.etc.gitconfig`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  gitconfigLib = (import ../lib { inherit lib; }).forGit pkgs.git;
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
      `pkgs.git`.
    '';
  };

  config = lib.mkIf hasConfig {
    environment.etc.gitconfig = lib.mkIf (cfg.result.text != "") {
      text = cfg.result.text;
    };
  };
}
