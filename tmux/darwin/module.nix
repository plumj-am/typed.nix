# nix-darwin integration: `tmux.conf` declared under `typed.tmux` is validated
# at eval time against `config.programs.tmux.package` (falling back to
# `pkgs.tmux`), then forwarded to `programs.tmux.extraConfig`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  tmuxPkg = config.programs.tmux.package or pkgs.tmux;
  tmuxLib = (import ../lib { inherit lib; }).forTmux tmuxPkg;
  cfg = config.typed.tmux;
  hasConfig =
    cfg.server != { }
    || cfg.session != { }
    || cfg.window != { }
    || cfg.pane != { }
    || cfg.options != { }
    || cfg.bindings != [ ];
in
{
  options.typed.tmux = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        tmuxLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      tmux options and keybindings, validated at evaluation time and appended
      to `programs.tmux.extraConfig`.
    '';
  };

  config = lib.mkIf hasConfig {
    programs.tmux.extraConfig = lib.mkAfter cfg.result.text;
  };
}
