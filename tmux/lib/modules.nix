# Module system for typed-tmux.nix: declares `server`, `session`, `window`,
# `pane`, `options`, `settings`, `bindings`, `assertions`, and `warnings`,
# tracks file locations via `definitionsWithLocations`, and produces one
# consolidated error report.
{
  checkConfig',
  version,
  tmuxLib,
}:
let
  mkOptions =
    { lib }:
    let
      inherit (lib)
        mkOption
        types
        unique
        ;
      shared = import ../../lib/modules.nix { inherit lib; };

      optionValueType = lib.mkOptionType {
        name = "tmuxOptionValue";
        description = "tmux option value (bool, int, string, path, or list of scalars)";
        check =
          v:
          v == null
          || lib.isBool v
          || lib.isInt v
          || lib.isString v
          || lib.isPath v
          || (lib.isAttrs v && v ? outPath)
          || lib.isList v;
        merge =
          loc: defs:
          let
            vals = map (d: d.value) defs;
          in
          if lib.all lib.isList vals then unique (lib.concatLists vals) else lib.mergeEqualOption loc defs;
      };

      bindingType = types.submodule {
        options = {
          table = mkOption {
            type = types.str;
            default = "prefix";
            example = "root";
            description = ''
              Key table (`prefix`, `root`, `copy-mode`, `copy-mode-vi`, or a custom
              table name).
            '';
          };

          key = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "r";
            description = "Key to bind or unbind (required unless `unbind = true` and `all = true`).";
          };

          command = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "source-file ~/.tmux.conf";
            description = "tmux command to execute (required for `bind-key`, omitted for `unbind-key`).";
          };

          repeat = mkOption {
            type = types.bool;
            default = false;
            description = "Pass `-r` to `bind-key` so the key may repeat without re-pressing the prefix.";
          };

          note = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "Optional `-N` description note shown by `list-keys -N`.";
          };

          unbind = mkOption {
            type = types.bool;
            default = false;
            description = "Emit `unbind-key` instead of `bind-key`.";
          };

          all = mkOption {
            type = types.bool;
            default = false;
            description = "With `unbind = true`, emit `unbind-key -a` to remove all bindings in `table`.";
          };
        };
      };
    in
    {
      server = mkOption {
        type = types.attrsOf optionValueType;
        default = { };
        example = {
          escape-time = 10;
          default-terminal = "tmux-256color";
        };
        description = "Server-scoped tmux options (`set-option -s`).";
      };

      session = mkOption {
        type = types.attrsOf optionValueType;
        default = { };
        example = {
          mouse = true;
          base-index = 1;
          history-limit = 50000;
        };
        description = "Session-scoped tmux options (`set-option -g`).";
      };

      window = mkOption {
        type = types.attrsOf optionValueType;
        default = { };
        example = {
          mode-keys = "vi";
          pane-base-index = 1;
        };
        description = "Window-scoped tmux options (`set-option -wg`).";
      };

      pane = mkOption {
        type = types.attrsOf optionValueType;
        default = { };
        example = {
          cursor-style = "bar";
          allow-passthrough = "on";
        };
        description = ''
          Pane-scoped tmux options (validated against options whose scope includes
          `pane`, emitted as global window/pane defaults with `set-option -wg`).
        '';
      };

      options = mkOption {
        type = types.attrsOf optionValueType;
        default = { };
        example = {
          escape-time = 10;
          mouse = true;
          mode-keys = "vi";
        };
        description = ''
          Flat tmux options auto-dispatched to their canonical scope (`-s`, `-g`,
          or `-wg`).
        '';
      };

      settings = mkOption {
        type = types.attrsOf optionValueType;
        default = { };
        example = {
          escape-time = 10;
          mouse = true;
          mode-keys = "vi";
        };
        description = ''
          Alias for `options`: flat tmux options auto-dispatched to their
          canonical scope (`-s`, `-g`, or `-wg`). Useful in standalone
          `evalConfig` modules where top-level `options` is reserved by the NixOS
          module system.
        '';
      };

      bindings = mkOption {
        type = types.listOf bindingType;
        default = [ ];
        example = [
          {
            unbind = true;
            key = "C-b";
          }
          {
            key = "r";
            command = "source-file ~/.tmux.conf";
          }
        ];
        description = "Ordered list of `bind-key` and `unbind-key` entries.";
      };

      assertions = shared.assertionsOption;
      warnings = shared.warningsOption;

      problems = mkOption {
        type = types.raw;
        readOnly = true;
        internal = true;
        description = "What `result` reports: { errors, assertions, warnings }.";
      };

      result = mkOption {
        type = types.raw;
        readOnly = true;
        internal = true;
        description = "The validated tmux.conf: { text, server, session, window, pane, options, settings, bindings }.";
      };
    };

  evalModuleConfig =
    {
      lib,
      cfg,
      opts,
    }:
    let
      inherit (lib) filter;
      shared = import ../../lib/modules.nix { inherit lib; };
      inherit (shared) filesFor;

      checked = checkConfig' {
        inherit (cfg)
          server
          session
          window
          pane
          options
          settings
          bindings
          ;
      };

      attachFiles =
        p:
        let
          files =
            if p.scope == "server" then
              filesFor opts.server p.path
            else if p.scope == "session" then
              filesFor opts.session p.path
            else if p.scope == "window" then
              filesFor opts.window p.path
            else if p.scope == "pane" then
              filesFor opts.pane p.path
            else if p.scope == "options" then
              filesFor opts.options p.path
            else if p.scope == "settings" then
              filesFor opts.settings p.path
            else if p.scope == "bindings" then
              filesFor opts.bindings [ ]
            else
              [ ];
        in
        p // { inherit files; };

      errors = map attachFiles checked.problems;
      failedAssertions = map (a: a.message) (filter (a: !a.assertion) cfg.assertions);
      warnings = checked.warnings ++ cfg.warnings;
      report = shared.formatReport errors failedAssertions;
    in
    {
      problems = {
        inherit errors warnings;
        assertions = failedAssertions;
      };

      result =
        if errors != [ ] || failedAssertions != [ ] then
          throw "typed-tmux.nix: invalid tmux.conf (checked against tmux ${version}):\n${report}"
        else
          lib.foldr (w: lib.warn "typed-tmux.nix: ${w}") {
            inherit (cfg)
              server
              session
              window
              pane
              options
              settings
              bindings
              ;
            inherit (checked) text;
            inherit warnings;
          } warnings;
    };

  module =
    {
      lib,
      config,
      options,
      ...
    }:
    let
      evaluated = evalModuleConfig {
        inherit lib;
        cfg = config;
        opts = options;
      };
    in
    {
      options = mkOptions { inherit lib; };

      config = {
        _module.args.tmux = tmuxLib;
        inherit (evaluated) problems result;
      };
    };
in
{
  inherit
    mkOptions
    evalModuleConfig
    module
    ;
}
