# Differential test cases comparing typed-tmux.nix against real `tmux`.
{ lib }:
let
  tmux = import ../lib { inherit lib; };

  # Valid cases: rendered directly by typed-tmux.nix.
  validCase =
    name: cfg:
    let
      r = tmux.checkConfig cfg;
    in
    {
      inherit name;
      ourValid = r.errors == [ ];
      ourErrors = r.errors;
      inherit (r) text;
    };

  # Invalid cases: include raw tmux.conf text since checkConfig omits invalid lines.
  invalidCase =
    name: cfg: rawText:
    let
      r = tmux.checkConfig cfg;
    in
    {
      inherit name;
      ourValid = r.errors == [ ];
      ourErrors = r.errors;
      text = rawText;
    };
in
[
  (validCase "modern-example" (import ../examples/modern.nix))
  (validCase "minimal-example" (import ../examples/minimal.nix))
  (validCase "colours-and-aliases" {
    session = {
      status-bg = "default";
      status-fg = "colour196";
    };
    window = {
      display-panes-color = "#ff8800";
      clock-mode-color = "brightgreen";
    };
    pane = {
      cursor-colour = "";
      cursor-style = "blinking-bar";
    };
  })
  (validCase "keys-and-bindings" {
    session = {
      prefix = "C-Space";
      prefix2 = "None";
    };
    bindings = [
      {
        unbind = true;
        key = "C-b";
      }
      {
        key = "\"";
        command = "split-window -v";
      }
      {
        key = "'";
        command = "command-prompt";
      }
      {
        key = ";";
        command = "last-pane";
      }
      {
        table = "root";
        key = "M-S-Up";
        command = "select-pane -U";
      }
      {
        table = "copy-mode-vi";
        key = "y";
        command = "send-keys -X copy-selection-and-cancel";
      }
    ];
  })
  (validCase "array-options" {
    server = {
      terminal-overrides = [
        ",xterm-256color:Tc"
        ",alacritty:RGB"
      ];
      terminal-features = [
        ",xterm-256color:RGB"
      ];
    };
    session = {
      update-environment = [
        "DISPLAY"
        "WAYLAND_DISPLAY"
      ];
    };
  })
  (validCase "user-option" {
    session = {
      "@my_plugin_opt" = "enabled";
    };
  })

  # Invalid cases where both typed-tmux.nix and real tmux must reject.
  (invalidCase "unknown-option" {
    options.nonexistent-opt = "foo";
  } "set-option -g nonexistent-opt foo\n")
  (invalidCase "number-below-min" { server.escape-time = -5; } "set-option -s escape-time -5\n")
  (invalidCase "buffer-limit-zero" { server.buffer-limit = 0; } "set-option -s buffer-limit 0\n")
  (invalidCase "number-not-int" {
    session.history-limit = "abc";
  } "set-option -g history-limit abc\n")
  (invalidCase "bad-flag" { session.mouse = "maybe"; } "set-option -g mouse maybe\n")
  (invalidCase "bad-choice" { window.mode-keys = "vim"; } "set-option -wg mode-keys vim\n")
  (invalidCase "bad-colour-name" {
    session.status-bg = "notacolour";
  } "set-option -g status-bg notacolour\n")
  (invalidCase "bad-colour-256" {
    session.status-fg = "colour256";
  } "set-option -g status-fg colour256\n")
  (invalidCase "bad-is-colour" {
    pane.cursor-colour = "notacolour";
  } "set-option -wg cursor-colour notacolour\n")
  (invalidCase "bad-prefix-key" { session.prefix = "NotAKey"; } "set-option -g prefix NotAKey\n")
  (invalidCase "bad-bind-key" {
    bindings = [
      {
        key = "NotAKey";
        command = "kill-pane";
      }
    ];
  } "bind-key -T prefix NotAKey kill-pane\n")
]
