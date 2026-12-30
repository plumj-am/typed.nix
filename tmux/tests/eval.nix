# Pure Nix evaluation tests for typed-tmux.nix.
{
  lib,
  pkgs ? null,
}:
let
  tmux = import ../lib { inherit lib; };

  errorsOf = cfg: (tmux.checkConfig cfg).errors;
  warningsOf = cfg: (tmux.checkConfig cfg).warnings;

  tests = {
    testEveryTypeHasAValidator = {
      expr = lib.genAttrs tmux.supportedVersions (v: (tmux.forVersion v).schema.missing);
      expected = lib.genAttrs tmux.supportedVersions (_: [ ]);
    };

    testStructuredRendering = {
      expr =
        (tmux.mkConfig {
          server = {
            default-terminal = "tmux-256color";
            escape-time = 10;
            focus-events = true;
            terminal-overrides = [
              ",xterm-256color:Tc"
              ",alacritty:RGB"
            ];
          };
          session = {
            mouse = true;
            base-index = 1;
            status-bg = "#1e1e2e";
            status-fg = "colour250";
            prefix = "C-a";
            update-environment = [
              "DISPLAY"
              "WAYLAND_DISPLAY"
            ];
          };
          window = {
            mode-keys = "vi";
            clock-mode-color = "cyan";
          };
          pane = {
            cursor-style = "bar";
            cursor-colour = "";
          };
          bindings = [
            {
              unbind = true;
              key = "C-b";
            }
            {
              key = "r";
              command = "source-file ~/.tmux.conf";
              note = "Reload config";
            }
            {
              table = "root";
              key = "M-Left";
              command = "select-pane -L";
            }
            {
              table = "copy-mode-vi";
              key = "v";
              command = "send-keys -X begin-selection";
            }
          ];
        }).text;
      expected = ''
        set-option -s default-terminal tmux-256color
        set-option -s escape-time 10
        set-option -s focus-events on
        set-option -sa terminal-overrides ",xterm-256color:Tc"
        set-option -sa terminal-overrides ",alacritty:RGB"

        set-option -g base-index 1
        set-option -g mouse on
        set-option -g prefix C-a
        set-option -g status-bg "#1e1e2e"
        set-option -g status-fg colour250
        set-option -ga update-environment DISPLAY
        set-option -ga update-environment WAYLAND_DISPLAY

        set-option -wg clock-mode-colour cyan
        set-option -wg cursor-colour ""
        set-option -wg cursor-style bar
        set-option -wg mode-keys vi

        unbind-key -T prefix C-b
        bind-key -N "Reload config" -T prefix r source-file ~/.tmux.conf
        bind-key -T root M-Left select-pane -L
        bind-key -T copy-mode-vi v send-keys -X begin-selection
      '';
    };

    testFlatOptionsAutoDispatch = {
      expr =
        (tmux.mkConfig {
          options = {
            escape-time = 0;
            mouse = true;
            mode-keys = "vi";
            cursor-style = "block";
            "@custom_opt" = "hello world";
          };
        }).text;
      expected = ''
        set-option -s escape-time 0

        set-option -g @custom_opt "hello world"
        set-option -g mouse on

        set-option -wg cursor-style block
        set-option -wg mode-keys vi
      '';
    };

    testNullOptionOmitted = {
      expr =
        (tmux.mkConfig {
          server = {
            escape-time = 10;
            editor = null;
          };
        }).text;
      expected = ''
        set-option -s escape-time 10
      '';
    };

    testUnknownOptionDidYouMean = {
      expr = errorsOf {
        options = {
          escap-time = 10;
          mod-keys = "vi";
          totally-bogus-option = 1;
        };
      };
      expected = [
        "escap-time: unknown option; did you mean `escape-time`?"
        "mod-keys: unknown option; did you mean `mode-keys`?"
        "totally-bogus-option: unknown option"
      ];
    };

    testScopeMismatches = {
      expr = errorsOf {
        window = {
          escape-time = 10;
        };
        server = {
          mouse = true;
        };
        pane = {
          mode-keys = "vi";
          history-limit = 1000;
        };
      };
      expected = [
        "server.mouse: cannot be set in `server` scope (valid scope: session)"
        "window.escape-time: cannot be set in `window` scope (valid scope: server)"
        "pane.history-limit: cannot be set in `pane` scope (valid scope: session)"
        "pane.mode-keys: cannot be set in `pane` scope (valid scope: window)"
      ];
    };

    testAliasCollisionRejected = {
      expr = errorsOf {
        window = {
          clock-mode-color = "red";
          clock-mode-colour = "blue";
        };
      };
      expected = [
        "window.clock-mode-colour: duplicates `clock-mode-color` (alias of `clock-mode-colour`)"
      ];
    };

    testCrossSectionDuplicateRejected = {
      expr = errorsOf {
        server.escape-time = 10;
        options.escape-time = 20;
      };
      expected = [
        "escape-time: set multiple times across sections (already set in `server`)"
      ];
    };

    testNumberRanges = {
      expr = errorsOf {
        server = {
          escape-time = -1;
          buffer-limit = 0;
        };
        session = {
          history-limit = "not-a-number";
        };
      };
      expected = [
        "server.buffer-limit: `0`: expected an integer from 1 to 2147483647 (got 0)"
        "server.escape-time: `-1`: expected an integer from 0 to 2147483647 (got -1)"
        "session.history-limit: `not-a-number`: expected an integer (got `not-a-number`)"
      ];
    };

    testFlagsAndChoices = {
      expr = errorsOf {
        session = {
          mouse = "maybe";
          status-position = "middle";
        };
        window = {
          mode-keys = "vim";
        };
      };
      expected = [
        "session.mouse: `maybe`: expected `on`, `off`, `1`, or `0` (or a boolean)"
        "session.status-position: `middle`: expected one of top, bottom"
        "window.mode-keys: `vim`: expected one of emacs, vi; did you mean `vi`?"
      ];
    };

    testColourValidation = {
      expr = errorsOf {
        session = {
          status-bg = "colour256";
          status-fg = "#12345g";
        };
        window = {
          display-panes-colour = "bluu";
        };
        pane = {
          cursor-colour = "notacolour";
        };
      };
      expected = [
        "session.status-bg: `colour256`: invalid 256-colour index `colour256` (expected colour0..colour255)"
        "session.status-fg: `#12345g`: invalid colour `#12345g` (expected `default`, `colour0`..`colour255`, `#rrggbb`, or a named colour)"
        "window.display-panes-colour: `bluu`: invalid colour `bluu` (expected `default`, `colour0`..`colour255`, `#rrggbb`, or a named colour); did you mean `blue`?"
        "pane.cursor-colour: `notacolour`: invalid colour `notacolour` (expected `default`, `colour0`..`colour255`, `#rrggbb`, or a named colour)"
      ];
    };

    testValidColoursAccepted = {
      expr = errorsOf {
        session = {
          status-bg = "default";
          status-fg = "brightwhite";
        };
        window = {
          display-panes-colour = "color0";
          display-panes-active-colour = "AliceBlue";
        };
        pane = {
          cursor-colour = "#abcdef";
        };
      };
      expected = [ ];
    };

    testKeyValidation = {
      expr = errorsOf {
        session = {
          prefix = "NotAKey";
          prefix2 = "C-";
        };
        bindings = [
          {
            key = "BadKey";
            command = "kill-pane";
          }
        ];
      };
      expected = [
        "session.prefix: `NotAKey`: unknown key `NotAKey`"
        "session.prefix2: `C-`: invalid key `C-`: missing key after modifier prefix"
        "binding #1: unknown key `BadKey`"
      ];
    };

    testValidKeysAccepted = {
      expr = errorsOf {
        session = {
          prefix = "C-Space";
          prefix2 = "None";
        };
        bindings = [
          {
            key = "M-S-Up";
            command = "select-pane -U";
          }
          {
            key = "^a";
            command = "send-prefix";
          }
          {
            key = "F12";
            command = "next-window";
          }
          {
            key = "0x1b";
            command = "copy-mode";
          }
          {
            table = "root";
            key = "MouseDown1Status";
            command = "select-window -t =";
          }
          {
            key = "\"";
            command = "split-window -v";
          }
          {
            key = "'";
            command = "command-prompt";
          }
        ];
      };
      expected = [ ];
    };

    testArrayOptionsAndNonArrayRejection = {
      expr = errorsOf {
        server = {
          escape-time = [
            10
            20
          ];
          terminal-overrides = [ ];
        };
      };
      expected = [
        "server.escape-time: takes a single value, not a list (option is not an array)"
        "server.terminal-overrides: must not be an empty list"
      ];
    };

    testNewlineSmugglingRejected = {
      expr = errorsOf {
        server = {
          default-terminal = "tmux-256color\nrun-shell evil";
        };
        bindings = [
          {
            key = "r";
            command = "source-file ~/.tmux.conf\nrun-shell evil";
          }
          {
            key = "x";
            command = "kill-pane";
            note = "line1\rline2";
          }
        ];
      };
      expected = [
        "server.default-terminal: `tmux-256color\nrun-shell evil`: contains a newline, which would end the directive"
        "binding #1: command `source-file ~/.tmux.conf\nrun-shell evil`: contains a newline, which would end the directive"
        "binding #2: note `line1\rline2`: contains a carriage return, which would end the directive"
      ];
    };

    testWarningsDefaultTerminalAndDuplicateBindings = {
      expr = warningsOf {
        server = {
          default-terminal = "xterm-256color";
        };
        bindings = [
          {
            key = "r";
            command = "source-file ~/.tmux.conf";
          }
          {
            key = "r";
            command = "refresh-client";
          }
          # Unbinding before rebinding should NOT trigger a duplicate warning:
          {
            unbind = true;
            key = "c";
          }
          {
            key = "c";
            command = "new-window";
          }
        ];
      };
      expected = [
        "default-terminal: `xterm-256color` does not start with `tmux` or `screen` (tmux recommends `tmux-256color` or `screen-256color`)"
        "bindings: duplicate keybinding for `r` in table `prefix` (later binding overrides earlier one)"
      ];
    };

    testExamplesValidateCleanly = {
      expr = {
        modern = tmux.checkConfig (import ../examples/modern.nix);
        minimal = tmux.checkConfig (import ../examples/minimal.nix);
      };
      expected = {
        modern = {
          errors = [ ];
          problems = [ ];
          warnings = [ ];
          text = (tmux.checkConfig (import ../examples/modern.nix)).text;
        };
        minimal = {
          errors = [ ];
          problems = [ ];
          warnings = [ ];
          text = (tmux.checkConfig (import ../examples/minimal.nix)).text;
        };
      };
    };

    testEvalConfigModuleSystem = {
      expr =
        let
          ev = tmux.evalConfig {
            modules = [
              {
                server.escape-time = 10;
                settings.mouse = true;
                assertions = [
                  {
                    assertion = false;
                    message = "custom assertion failed";
                  }
                ];
              }
            ];
          };
        in
        ev.config.problems.assertions;
      expected = [ "custom assertion failed" ];
    };

    testNixosAndDarwinModuleFlatOptions = {
      expr =
        let
          mkMockEval =
            mod:
            lib.evalModules {
              specialArgs = {
                pkgs = {
                  tmux.version = "3.8";
                };
              };
              modules = [
                mod
                {
                  options.programs.tmux = {
                    package = lib.mkOption {
                      type = lib.types.raw;
                      default = {
                        version = "3.8";
                      };
                    };
                    extraConfig = lib.mkOption {
                      type = lib.types.lines;
                      default = "";
                    };
                  };
                  config.typed.tmux.options = {
                    escape-time = 10;
                    mouse = true;
                    mode-keys = "vi";
                  };
                }
              ];
            };
          expectedText = ''
            set-option -s escape-time 10

            set-option -g mouse on

            set-option -wg mode-keys vi
          '';
        in
        {
          nixos = (mkMockEval ../nixos/module.nix).config.programs.tmux.extraConfig == expectedText;
          darwin = (mkMockEval ../darwin/module.nix).config.programs.tmux.extraConfig == expectedText;
        };
      expected = {
        nixos = true;
        darwin = true;
      };
    };

    testVersionParsing = {
      expr = {
        v38 = tmux.internal.parseTmuxVersion "3.8";
        v35a = tmux.internal.parseTmuxVersion "3.5a";
        resolved = tmux.internal.resolveSchemaVersion "3.8";
      };
      expected = {
        v38 = "3.8";
        v35a = "3.5a";
        resolved = "3.8";
      };
    };
  };
in
lib.debug.runTests tests
