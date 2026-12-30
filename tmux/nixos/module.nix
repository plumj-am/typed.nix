# NixOS integration: `tmux.conf` declared under `typed.tmux` is validated at
# eval time against `config.programs.tmux.package`, then forwarded to
# `programs.tmux.extraConfig`.
{
  config,
  options,
  lib,
  ...
}:
let
  tmuxLib = (import ../lib { inherit lib; }).forTmux config.programs.tmux.package;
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

    # Force evaluation of `cfg.result` so eval-time validation errors and
    # assertions fire before building the system configuration.
    programs.tmux.extraConfig = lib.mkIf hasConfig (lib.mkAfter cfg.result.text);
  };
}
