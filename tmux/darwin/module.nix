# nix-darwin integration: `tmux.conf` declared under `typed.tmux` is validated
# at eval time against `config.programs.tmux.package` (falling back to
# `pkgs.tmux`), then forwarded to `programs.tmux.extraConfig`.
{
  config,
  options,
  lib,
  pkgs,
  ...
}:
let
  tmuxPkg = config.programs.tmux.package or pkgs.tmux;
  tmuxLib = (import ../lib { inherit lib; }).forTmux tmuxPkg;
  cfg = config.typed.tmux;
  evaluated = tmuxLib.internal.evalModuleConfig {
    inherit lib cfg;
    opts = options.typed.tmux;
  };
  hasConfig =
    cfg.server != { }
    || cfg.session != { }
    || cfg.window != { }
    || cfg.pane != { }
    || cfg.options != { }
    || cfg.settings != { }
    || cfg.bindings != [ ]
    || cfg.assertions != [ ]
    || cfg.warnings != [ ];
in
{
  # Declare `typed.tmux` as a direct option namespace (rather than a
  # `submoduleWith`) so `typed.tmux.options = { ... }` does not collide with
  # the NixOS module system's reserved top-level `options` keyword.
  options.typed.tmux = tmuxLib.internal.mkOptions { inherit lib; };

  config = {
    typed.tmux = {
      inherit (evaluated) problems result;
    };

    programs.tmux.extraConfig = lib.mkIf hasConfig (lib.mkAfter cfg.result.text);
  };
}
