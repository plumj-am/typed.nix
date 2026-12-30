# typed-tmux.nix

Eval-time validator and generator for `tmux.conf`, backed by schemas extracted directly from tmux's
`options-table.c` and verified at build time against the real `tmux` binary.

## Features

- **Structured or flat options**: declare options under `server`, `session`, `window`, or `pane`
  with strict scope checking, or under `options` for automatic `-s` / `-g` / `-wg` dispatch.
- **Type & range validation**: checks option names (with did-you-mean), integer `minimum`..`maximum`
  bounds, flags (`on`/`off`/bool), choice enums, colour syntax (`default`, `colour0`..`colour255`,
  `#rrggbb`, named colours), key syntax, array options (`terminal-overrides`, `terminal-features`,
  `update-environment`), and newline/smuggling safety.
- **Keybindings**: typed `bind-key` / `unbind-key` entries across `prefix`, `root`, `copy-mode`, and
  `copy-mode-vi` tables with repeat (`-r`) and note (`-N`) support.
- **Cross-checks**: warns when `default-terminal` does not start with `tmux` or `screen`, and when
  duplicate bindings target the same key and table.
- **Build-time verification**: `buildConfig` loads the generated `tmux.conf` into an isolated
  `tmux -L` server in `$TMPDIR`.

## Usage

### NixOS / nix-darwin

```nix
{
  imports = [ inputs.typed.nixosModules.tmux ];

  programs.tmux.enable = true;

  typed.tmux = {
    server = {
      default-terminal = "tmux-256color";
      escape-time = 10;
      focus-events = true;
    };
    session = {
      prefix = "C-a";
      mouse = true;
      base-index = 1;
    };
    window.mode-keys = "vi";
    pane.cursor-style = "bar";
    bindings = [
      { unbind = true; key = "C-b"; }
      { key = "r"; command = "source-file ~/.tmux.conf"; }
    ];
  };
}
```

### Standalone library

```nix
let
  tmux = inputs.typed.lib.tmux;
in
tmux.buildConfig {
  inherit pkgs;
  config = import ./examples/modern.nix;
}
```
