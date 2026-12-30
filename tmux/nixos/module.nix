# NixOS integration: `tmux.conf` declared under `typed.tmux` is validated at
# eval time against `config.programs.tmux.package`, then forwarded to
# `programs.tmux.extraConfig`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  tmuxLib = (import ../lib { inherit lib; }).forTmux config.programs.tmux.package;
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
      tmux options and keybindings, validated at evaluation time against
      `programs.tmux.package` and appended to `programs.tmux.extraConfig`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` so eval-time validation errors and
    # assertions fire before building the system configuration.
    programs.tmux.extraConfig = lib.mkAfter cfg.result.text;
  };
}
