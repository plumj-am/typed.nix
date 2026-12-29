# Pure Nix eval test suite for typed-sudoers.nix. Returns a list of failure
# records; `[]` means every test passed.
{ lib, pkgs }:
let
  sudoers = import ../lib { inherit lib; };

  inherit (builtins)
    any
    length
    ;
  inherit (lib) hasInfix;

  check =
    name: cond: detail:
    if cond then
      [ ]
    else
      [
        {
          inherit name detail;
        }
      ];

  hasErr = substr: r: any (e: hasInfix substr e) r.errors;
  hasWarn = substr: r: any (w: hasInfix substr w) r.warnings;

  expectClean =
    name: cfg:
    let
      r = sudoers.checkConfig cfg;
    in
    check name (r.errors == [ ] && r.warnings == [ ]) {
      inherit (r) errors warnings;
    };

  expectError =
    name: substr: cfg:
    let
      r = sudoers.checkConfig cfg;
    in
    check name (r.errors != [ ] && hasErr substr r) {
      expectedSubstring = substr;
      inherit (r) errors;
    };

  expectWarning =
    name: substr: cfg:
    let
      r = sudoers.checkConfig cfg;
    in
    check name (r.errors == [ ] && hasWarn substr r) {
      expectedSubstring = substr;
      inherit (r) errors warnings;
    };

  # Exact reproduction of ~/nixos/modules/sudo.nix (desktop + server)
  realSudoDesktop = sudoers.checkConfig {
    defaults = {
      pwfeedback = true;
      lecture = false;
      env_keep = {
        add = [
          "DISPLAY"
          "EDITOR"
          "PATH"
        ];
      };
    };
  };

  realSudoServer = sudoers.checkConfig {
    defaults = {
      pwfeedback = true;
      lecture = false;
      env_keep = {
        add = [
          "DISPLAY"
          "EDITOR"
          "PATH"
        ];
      };
      timestamp_timeout = 0;
    };
  };

  # Module evaluation across multiple merged modules
  modEval = sudoers.evalConfig {
    modules = [
      {
        defaults = {
          pwfeedback = true;
          lecture = false;
          env_keep = {
            add = [
              "DISPLAY"
              "EDITOR"
              "PATH"
            ];
          };
          ":%wheel".requiretty = false;
        };
      }
      {
        defaults = {
          timestamp_timeout = 0;
          env_keep.add = [ "TERM" ];
          ":%wheel".timestamp_timeout = 5;
        };
        aliases.commands.REBOOT = [ "/sbin/reboot" ];
        rules = [
          {
            users = [ "%wheel" ];
            hosts = "ALL";
            runAs = "root";
            commands = [ "REBOOT" ];
          }
        ];
        assertions = [
          {
            assertion = true;
            message = "should pass";
          }
        ];
      }
    ];
  };

  nixosModEval = lib.evalModules {
    modules = [
      ../nixos/module.nix
      {
        options.security.sudo.extraConfig = lib.mkOption {
          type = lib.types.lines;
          default = "";
        };
        config = {
          _module.args.pkgs = pkgs;
          typed.sudoers = {
            defaults = {
              pwfeedback = true;
              lecture = false;
              timestamp_timeout = 0;
            };
          };
        };
      }
    ];
  };

  darwinModEval = lib.evalModules {
    modules = [
      ../darwin/module.nix
      {
        options.security.sudo.extraConfig = lib.mkOption {
          type = lib.types.lines;
          default = "";
        };
        config = {
          _module.args.pkgs = pkgs;
          typed.sudoers.defaults = {
            pwfeedback = true;
            lecture = false;
            env_keep.add = [
              "DISPLAY"
              "EDITOR"
              "PATH"
            ];
          };
        };
      }
    ];
  };

  modFailEval = lib.evalModules {
    modules = [
      sudoers.module
      {
        defaults.bogus_opt = true;
        assertions = [
          {
            assertion = false;
            message = "custom assertion failed";
          }
        ];
      }
    ];
  };

  listOpsCheck = sudoers.checkConfig {
    defaults.env_keep = {
      set = [ "LANG" ];
      add = [
        "DISPLAY"
        "EDITOR"
      ];
      remove = [ "LC_ALL" ];
    };
  };
in
lib.concatLists [
  # 1. Valid examples & real ~/nixos/modules/sudo.nix configs
  (expectClean "example-hardened" (import ../examples/hardened.nix))
  (expectClean "example-desktop" (import ../examples/desktop.nix))
  (check "real-sudo-desktop" (
    realSudoDesktop.errors == [ ]
    && realSudoDesktop.warnings == [ ]
    && hasInfix "Defaults pwfeedback" realSudoDesktop.text
    && hasInfix "Defaults !lecture" realSudoDesktop.text
    && hasInfix ''Defaults env_keep+="DISPLAY EDITOR PATH"'' realSudoDesktop.text
  ) realSudoDesktop)
  (check "real-sudo-server" (
    realSudoServer.errors == [ ]
    && realSudoServer.warnings == [ ]
    && hasInfix "Defaults timestamp_timeout=0" realSudoServer.text
  ) realSudoServer)

  # 2. Defaults types & operators
  (check "list-ops-order" (
    listOpsCheck.errors == [ ]
    && hasInfix ''Defaults env_keep="LANG"'' listOpsCheck.text
    && hasInfix ''Defaults env_keep+="DISPLAY EDITOR"'' listOpsCheck.text
    && hasInfix ''Defaults env_keep-="LC_ALL"'' listOpsCheck.text
  ) listOpsCheck)
  (expectClean "defaults-all-types" {
    defaults = {
      pwfeedback = true;
      requiretty = false;
      closefrom = 3;
      passwd_tries = 3;
      umask = "0022";
      syslog = "authpriv";
      syslog_goodpri = "notice";
      lecture = "once";
      timestamp_timeout = "0.5";
      command_timeout = "5m";
      rlimit_nofile = "1024,4096";
      logfile = "/var/log/sudo.log";
      runcwd = "~";
      env_keep = false;
    };
  })
  (expectClean "defaults-bare-allowed" {
    defaults = {
      syslog = true;
      lecture = true;
    };
  })
  (expectError "defaults-unknown-option" "did you mean `pwfeedback`" {
    defaults.pwfeedbak = true;
  })
  (expectError "defaults-flag-non-bool" "expects a boolean" {
    defaults.pwfeedback = "yes";
  })
  (expectError "defaults-non-negatable" "cannot be negated" {
    defaults.passwd_tries = false;
  })
  (expectError "defaults-add-on-non-list" "only valid for list" {
    defaults.passwd_tries = {
      add = [ "1" ];
    };
  })
  (expectError "defaults-bad-uint" "invalid 32-bit unsigned integer" {
    defaults.passwd_tries = -1;
  })
  (expectError "defaults-bad-mode" "invalid octal mode" {
    defaults.umask = "0999";
  })
  (expectError "defaults-bad-syslog" "did you mean `authpriv`" {
    defaults.syslog = "authprv";
  })
  (expectError "defaults-bad-logpri" "did you mean `notice`" {
    defaults.syslog_goodpri = "notic";
  })
  (expectError "defaults-bad-tuple" "did you mean `once`" {
    defaults.lecture = "onc";
  })
  (expectError "defaults-bad-timespec" "invalid timespec" {
    defaults.timestamp_timeout = "abc";
  })
  (expectError "defaults-bad-timeout" "invalid timeout" {
    defaults.command_timeout = "5x";
  })
  (expectError "defaults-bad-rlimit" "invalid rlimit" {
    defaults.rlimit_nofile = "unlimited";
  })
  (expectError "defaults-empty-str" "must not be an empty string" {
    defaults.badpass_message = "";
  })
  (expectError "defaults-relative-path" "must be an absolute path" {
    defaults.logfile = "var/log/sudo.log";
  })
  (expectError "defaults-bad-chpath" "must start with `/`, `~`, or be `*`" {
    defaults.runcwd = "relative/dir";
  })
  (expectError "defaults-bang-flag-hint" "use `lecture = false;`" {
    defaults."!lecture" = true;
  })

  # 3. Scoped Defaults (list and attrset forms)
  (expectClean "defaults-scoped-list" {
    aliases = {
      users.ADMINS = [ "%wheel" ];
      hosts.SERVERS = [ "web1" ];
      commands.REBOOT = [ "/sbin/reboot" ];
      runas.OP = [ "root" ];
    };
    defaults = [
      {
        scope = {
          user = "ADMINS";
        };
        settings = {
          pwfeedback = true;
        };
      }
      {
        scope = "@SERVERS";
        settings = {
          log_host = true;
        };
      }
      {
        scope = {
          cmnd = "REBOOT";
        };
        settings = {
          log_input = true;
        };
      }
      {
        scope = ">OP";
        settings = {
          env_reset = true;
        };
      }
    ];
  })
  (expectWarning "defaults-scoped-undef-alias" "references undefined Host_Alias `NOPE`" {
    defaults."@NOPE".log_host = true;
  })

  # 4. Alias naming, undefined references, and cycle detection
  (expectError "alias-lowercase-name" "must match `[A-Z][A-Z0-9_]*`" {
    aliases.users.admins = [ "alice" ];
  })
  (expectError "alias-reserved-name" "reserved sudoers keyword" {
    aliases.users.ALL = [ "alice" ];
  })
  (expectError "alias-empty-members" "must contain at least one member" {
    aliases.users.ADMINS = [ ];
  })
  (expectError "alias-undef-in-rule-user" "undefined User_Alias `ADMNIS`; did you mean `ADMINS`" {
    aliases.users.ADMINS = [ "alice" ];
    rules = [
      {
        users = [ "ADMNIS" ];
        commands = [ "ALL" ];
      }
    ];
  })
  (expectError "alias-undef-in-rule-host" "undefined Host_Alias `WEBB`" {
    aliases.hosts.WEB = [ "web1" ];
    rules = [
      {
        users = [ "alice" ];
        hosts = [ "WEBB" ];
        commands = [ "ALL" ];
      }
    ];
  })
  (expectError "alias-undef-in-rule-runas" "undefined Runas_Alias `ROTO`" {
    aliases.runas.ROOT = [ "root" ];
    rules = [
      {
        users = [ "alice" ];
        runAs = "ROTO";
        commands = [ "ALL" ];
      }
    ];
  })
  (expectError "alias-undef-in-rule-cmnd" "undefined Cmnd_Alias `REBOT`" {
    aliases.commands.REBOOT = [ "/sbin/reboot" ];
    rules = [
      {
        users = [ "alice" ];
        commands = [ "REBOT" ];
      }
    ];
  })
  (expectError "alias-cycle" "circular reference" {
    aliases.users = {
      A = [ "B" ];
      B = [ "A" ];
    };
  })

  # 5. Rules validation & tags
  (expectError "rule-unknown-tag" "did you mean `NOPASSWD`" {
    rules = [
      {
        users = [ "alice" ];
        tags = [ "NOPASSWDX" ];
        commands = [ "/sbin/reboot" ];
      }
    ];
  })
  (expectError "rule-missing-users" "missing required field `users`" {
    rules = [ { commands = [ "ALL" ]; } ];
  })
  (expectError "rule-missing-commands" "missing required field `commands`" {
    rules = [ { users = [ "alice" ]; } ];
  })
  (expectError "rule-unknown-field" "did you mean `commands`" {
    rules = [
      {
        users = [ "alice" ];
        command = [ "ALL" ];
      }
    ];
  })

  # 6. Cross-checks & warnings
  (expectWarning "warn-nopasswd-all-direct" "NOPASSWD: ALL" {
    rules = [
      {
        users = [ "%wheel" ];
        tags = [ "NOPASSWD" ];
        commands = [ "ALL" ];
      }
    ];
  })
  (expectWarning "warn-nopasswd-all-via-alias" "NOPASSWD: ALL" {
    aliases.commands.EVERYTHING = [ "ALL" ];
    rules = [
      {
        users = [ "%wheel" ];
        tags = [ "NOPASSWD" ];
        commands = [ "EVERYTHING" ];
      }
    ];
  })
  (expectClean "no-warn-nopasswd-overridden-by-passwd" {
    rules = [
      {
        users = [ "%wheel" ];
        tags = [
          "NOPASSWD"
          "PASSWD"
        ];
        commands = [ "ALL" ];
      }
    ];
  })
  (expectWarning "warn-conflicting-defaults" "conflicting Defaults option `pwfeedback`" {
    defaults = [
      { pwfeedback = true; }
      { pwfeedback = false; }
    ];
  })
  (expectWarning "warn-duplicate-defaults" "duplicate Defaults option `timestamp_timeout`" {
    defaults = [
      { timestamp_timeout = 5; }
      { timestamp_timeout = 5; }
    ];
  })

  # 7. Newline / injection safety
  (expectError "newline-in-default" "contains a newline" {
    defaults.badpass_message = "bad\nALL ALL=(ALL) NOPASSWD: ALL";
  })
  (expectError "newline-in-rule-command" "contains a newline" {
    rules = [
      {
        users = [ "alice" ];
        commands = [ "/bin/true\nbob ALL=(ALL) NOPASSWD: ALL" ];
      }
    ];
  })
  (expectError "newline-in-alias-member" "contains a newline" {
    aliases.users.ADMINS = [ "alice\nbob ALL=(ALL) ALL" ];
  })

  # 8. Module system (standalone, NixOS, nix-darwin)
  (check "module-eval-merges" (
    hasInfix "Defaults pwfeedback" modEval.text
    && hasInfix "Defaults timestamp_timeout=0" modEval.text
    && hasInfix "Defaults env_keep+=" modEval.text
    && lib.all (v: lib.elem v modEval.config.defaults.env_keep.add) [
      "DISPLAY"
      "EDITOR"
      "PATH"
      "TERM"
    ]
    && hasInfix "Defaults:%wheel !requiretty" modEval.text
    && hasInfix "Defaults:%wheel timestamp_timeout=5" modEval.text
    && hasInfix "Cmnd_Alias REBOOT = /sbin/reboot" modEval.text
    && hasInfix "%wheel ALL = (root) REBOOT" modEval.text
  ) modEval)
  (check "global-defaults-precede-scoped" (
    let
      lines = lib.splitString "\n" modEval.text;
      idxOf =
        needle:
        let
          indexed = lib.imap0 (i: l: { inherit i l; }) lines;
          found = lib.findFirst (x: x.l == needle) null indexed;
        in
        if found == null then -1 else found.i;
      globalIdx = idxOf "Defaults timestamp_timeout=0";
      scopedIdx = idxOf "Defaults:%wheel timestamp_timeout=5";
    in
    globalIdx >= 0 && scopedIdx > globalIdx
  ) modEval.text)
  (check "module-fail-reports-errors-and-assertions" (
    length modFailEval.config.problems.errors == 1
    && modFailEval.config.problems.assertions == [ "custom assertion failed" ]
  ) modFailEval.config.problems)
  (check "nixos-module-typed-sudoers" (
    hasInfix "Defaults pwfeedback" nixosModEval.config.security.sudo.extraConfig
    && hasInfix "Defaults !lecture" nixosModEval.config.security.sudo.extraConfig
    && hasInfix "Defaults timestamp_timeout=0" nixosModEval.config.security.sudo.extraConfig
  ) nixosModEval.config.security.sudo.extraConfig)
  (check "darwin-module-typed-sudoers"
    (hasInfix ''Defaults env_keep+="DISPLAY EDITOR PATH"'' darwinModEval.config.security.sudo.extraConfig)
    darwinModEval.config.security.sudo.extraConfig
  )
]
