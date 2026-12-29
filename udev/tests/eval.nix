# Pure Nix eval test suite for typed-udev.nix. Returns a list of failure records;
# `[]` means every test passed.
{ lib, pkgs }:
let
  udev = import ../lib { inherit lib; };

  inherit (builtins)
    any
    elem
    filter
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

  # Helper: valid ruleset check (no errors, no warnings).
  expectClean =
    name: rules:
    let
      r = udev.checkRules rules;
    in
    check name (r.errors == [ ] && r.warnings == [ ]) {
      inherit (r) errors warnings;
    };

  expectError =
    name: substr: rules:
    let
      r = udev.checkRules rules;
    in
    check name (r.errors != [ ] && hasErr substr r) {
      expectedSubstring = substr;
      inherit (r) errors;
    };

  expectWarning =
    name: substr: rules:
    let
      r = udev.checkRules rules;
    in
    check name (r.errors == [ ] && hasWarn substr r) {
      expectedSubstring = substr;
      inherit (r) errors warnings;
    };

  # Test module evaluation + file location tracking.
  modEval = udev.evalRules {
    modules = [
      {
        rules = [
          {
            match = {
              KERNEL = "hidraw*";
              SUBSYSTEM = "hidraw";
            };
            set = {
              MODE = "0660";
            };
          }
        ];
      }
      {
        rules = [
          {
            match = {
              ACTION = "add";
              KERNEL = "ttyUSB*";
            };
            set = {
              GROUP = "dialout";
              MODE = "0660";
            };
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
        options.services.udev.extraRules = lib.mkOption {
          type = lib.types.lines;
          default = "";
        };
        config = {
          _module.args.pkgs = pkgs;
          typed.udev.rules = [
            {
              match.KERNEL = "hidraw*";
              set.MODE = "0660";
            }
          ];
        };
      }
    ];
  };

  modFailEval = lib.evalModules {
    modules = [
      udev.module
      {
        rules = [
          {
            match = {
              KERNEL = "sda";
            };
            set = {
              MODE = "0999";
            };
          }
        ];
        assertions = [
          {
            assertion = false;
            message = "custom assertion failed";
          }
        ];
      }
    ];
  };

  # Exact reproduction of ~/nixos/modules/peripherals.nix rules
  peripheralsCheck = udev.checkRules [
    {
      comment = "Universal Vial rule.";
      match = {
        KERNEL = "hidraw*";
        SUBSYSTEM = "hidraw";
        ATTRS.serial = "*vial:f64c2b3c*";
      };
      set = {
        MODE = "0660";
        GROUP = "users";
      };
      add = {
        TAG = [
          "uaccess"
          "udev-acl"
        ];
      };
    }
    {
      comment = "Specific rule for Corne v4.";
      match = {
        KERNEL = "hidraw*";
        SUBSYSTEM = "hidraw";
        ATTRS = {
          idVendor = "4653";
          idProduct = "0004";
        };
      };
      set = {
        MODE = "0660";
        GROUP = "users";
      };
      add = {
        TAG = [
          "uaccess"
          "udev-acl"
        ];
      };
    }
  ];

  # Escape test
  escapeCheck = udev.checkRules [
    {
      match = {
        KERNEL = "sda";
      };
      set = {
        ENV.MSG = ''hello "world" \path'';
      };
    }
  ];

  # Raw clause list rule
  rawClauseCheck = udev.checkRules [
    [
      {
        key = "PROGRAM";
        op = "==";
        value = "/bin/echo ok";
      }
      {
        key = "RESULT";
        op = "==";
        value = "ok";
      }
      {
        key = "RUN";
        attr = "builtin";
        op = "+=";
        value = "kmod load dummy";
      }
    ]
  ];

  # Inline KEY{attr} syntax
  inlineAttrCheck = udev.checkRules [
    {
      match = {
        "ATTRS{idVendor}" = "4653";
        "CONST{arch}" = "x86-64";
        "TEST{0644}" = "/etc/passwd";
      };
      set = {
        "SECLABEL{selinux}" = "system_u:object_r:device_t:s0";
        "SYSCTL{net.ipv4.ip_forward}" = "1";
        MODE = "0660";
      };
    }
  ];
in
lib.concatLists [
  # 1. Valid examples
  (expectClean "example-vial" (import ../examples/vial.nix))
  (expectClean "example-storage" (import ../examples/storage.nix))
  (check "raw-clause-list" (
    rawClauseCheck.errors == [ ] && rawClauseCheck.warnings == [ ]
  ) rawClauseCheck)
  (check "inline-key-attr" (
    inlineAttrCheck.errors == [ ] && inlineAttrCheck.warnings == [ ]
  ) inlineAttrCheck)

  # 2. Value escaping
  (check "quote-backslash-escape" (
    escapeCheck.errors == [ ] && hasInfix ''ENV{MSG}="hello \"world\" \\path"'' escapeCheck.text
  ) escapeCheck)

  # 3. Operator enforcement: reject `=` on match-only keys
  (expectError "op-assign-on-KERNEL" "not allowed for KERNEL" [ { set.KERNEL = "sda"; } ])
  (expectError "op-assign-on-SUBSYSTEM" "not allowed for SUBSYSTEM" [ { set.SUBSYSTEM = "block"; } ])
  (expectError "op-assign-on-ACTION" "not allowed for ACTION" [ { set.ACTION = "add"; } ])
  (expectError "op-assign-on-ATTRS" "not allowed for ATTRS" [ { set.ATTRS.idVendor = "1234"; } ])
  (expectError "op-assign-on-DEVPATH" "not allowed for DEVPATH" [ { set.DEVPATH = "/devices/*"; } ])
  (expectError "op-assign-on-DRIVER" "not allowed for DRIVER" [ { set.DRIVER = "usbhid"; } ])
  (expectError "op-assign-on-RESULT" "not allowed for RESULT" [ { set.RESULT = "ok"; } ])
  (expectError "op-assign-on-TAGS" "not allowed for TAGS" [ { set.TAGS = "uaccess"; } ])
  (expectError "op-assign-on-CONST" "not allowed for CONST" [ { set.CONST.arch = "x86-64"; } ])
  (expectError "op-assign-on-TEST" "not allowed for TEST" [ { set.TEST = "/etc/passwd"; } ])

  # 4. Operator enforcement: reject `==`/`!=` on assign-only keys
  (expectError "op-match-on-MODE" "not allowed for MODE" [ { match.MODE = "0660"; } ])
  (expectError "op-notmatch-on-OWNER" "not allowed for OWNER" [ { notMatch.OWNER = "root"; } ])
  (expectError "op-match-on-GROUP" "not allowed for GROUP" [ { match.GROUP = "users"; } ])
  (expectError "op-match-on-RUN" "not allowed for RUN" [ { match.RUN = "/bin/true"; } ])
  (expectError "op-match-on-GOTO" "not allowed for GOTO" [ { match.GOTO = "end"; } ])
  (expectError "op-match-on-LABEL" "not allowed for LABEL" [ { match.LABEL = "end"; } ])
  (expectError "op-match-on-OPTIONS" "not allowed for OPTIONS" [ { match.OPTIONS = "watch"; } ])
  (expectError "op-match-on-SECLABEL" "not allowed for SECLABEL" [
    { match.SECLABEL.selinux = "foo"; }
  ])
  (expectError "op-add-on-MODE" "not allowed for MODE" [ { add.MODE = "0660"; } ])
  (expectError "op-final-on-TAG" "not allowed for TAG" [ { final.TAG = "uaccess"; } ])
  (expectError "op-final-on-ENV" "not allowed for ENV" [ { final.ENV.FOO = "1"; } ])

  # 5. `{attribute}` enforcement
  (expectError "attr-missing-ATTR" "requires a `{attribute}`" [
    {
      match.ATTR = "1";
      set.MODE = "0660";
    }
  ])
  (expectError "attr-missing-ATTRS" "requires a `{attribute}`" [
    {
      match.ATTRS = "1";
      set.MODE = "0660";
    }
  ])
  (expectError "attr-missing-ENV" "requires a `{attribute}`" [ { set.ENV = "1"; } ])
  (expectError "attr-missing-SYSCTL" "requires a `{attribute}`" [ { set.SYSCTL = "1"; } ])
  (expectError "attr-missing-SECLABEL" "requires a `{attribute}`" [ { set.SECLABEL = "foo"; } ])
  (expectError "attr-missing-CONST" "requires a `{attribute}`" [
    {
      match.CONST = "x86-64";
      set.MODE = "0660";
    }
  ])
  (expectError "attr-missing-IMPORT" "requires a `{attribute}`" [ { set.IMPORT = "blkid"; } ])
  (expectError "attr-forbidden-KERNEL" "does not take a `{attribute}`" [
    {
      match.KERNEL.foo = "sda";
      set.MODE = "0660";
    }
  ])
  (expectError "attr-forbidden-MODE" "does not take a `{attribute}`" [ { set."MODE{x}" = "0660"; } ])
  (expectError "attr-forbidden-TAG" "does not take a `{attribute}`" [ { add.TAG.x = "uaccess"; } ])
  (expectError "attr-empty-ENV" "must not be empty" [ { set."ENV{}" = "1"; } ])

  # 6. Value & attribute parsers
  (expectClean "action-alternation" [
    {
      match.ACTION = "add|change";
      set.MODE = "0660";
    }
  ])
  (expectClean "action-glob" [
    {
      match.ACTION = "a*";
      set.MODE = "0660";
    }
  ])
  (expectError "action-typo" "did you mean `add`" [
    {
      match.ACTION = "ad";
      set.MODE = "0660";
    }
  ])
  (expectError "mode-bad-octal" "invalid octal MODE" [
    {
      match.KERNEL = "sda";
      set.MODE = "0999";
    }
  ])
  (expectClean "mode-octal-07777" [
    {
      match.KERNEL = "sda";
      set.MODE = "07777";
    }
  ])
  (expectError "mode-bad-octal-010000" "invalid octal MODE" [
    {
      match.KERNEL = "sda";
      set.MODE = "010000";
    }
  ])
  (expectClean "mode-subst" [
    {
      match.KERNEL = "sda";
      set.MODE = "%E{MY_MODE}";
    }
  ])
  (expectError "import-bad-type" "did you mean `builtin`" [
    {
      match.KERNEL = "sda";
      set.IMPORT.bultin = "blkid";
    }
  ])
  (expectError "import-bad-builtin" "did you mean `blkid`" [
    {
      match.KERNEL = "sda";
      set.IMPORT.builtin = "blkd";
    }
  ])
  (expectError "run-bad-type" "did you mean `program`" [
    {
      match.KERNEL = "sda";
      add.RUN.progam = "/bin/true";
    }
  ])
  (expectError "run-bad-builtin" "did you mean `kmod`" [
    {
      match.KERNEL = "sda";
      add.RUN.builtin = "kmd load foo";
    }
  ])
  (expectError "const-bad-attr" "did you mean `arch`" [
    {
      match.CONST.arc = "x86-64";
      set.MODE = "0660";
    }
  ])
  (expectError "test-bad-octal" "invalid octal mode" [
    {
      match."TEST{0999}" = "/etc/passwd";
      set.MODE = "0660";
    }
  ])
  (expectClean "test-no-attr" [
    {
      match.TEST = "/etc/passwd";
      set.MODE = "0660";
    }
  ])
  (expectClean "options-all-valid" [
    {
      match.KERNEL = "sda";
      add.OPTIONS = [
        "link_priority=-50"
        "string_escape=none"
        "string_escape=replace"
        "static_node=fuse"
        "watch"
        "nowatch"
        "db_persist"
        "log_level=info"
        "log_level=reset"
        "dump"
        "dump-json"
      ];
    }
  ])
  (expectError "options-removed-last_rule" "removed in modern systemd" [
    {
      match.KERNEL = "sda";
      set.OPTIONS = "last_rule";
    }
  ])
  (expectError "options-removed-event_timeout" "removed in modern systemd" [
    {
      match.KERNEL = "sda";
      set.OPTIONS = "event_timeout=30";
    }
  ])
  (expectError "options-bad-priority" "signed integer" [
    {
      match.KERNEL = "sda";
      set.OPTIONS = "link_priority=abc";
    }
  ])
  (expectError "options-bad-escape" "did you mean `replace`" [
    {
      match.KERNEL = "sda";
      set.OPTIONS = "string_escape=replac";
    }
  ])
  (expectError "options-bad-loglevel" "did you mean `info`" [
    {
      match.KERNEL = "sda";
      set.OPTIONS = "log_level=inf";
    }
  ])
  (expectError "options-typo" "did you mean `watch`" [
    {
      match.KERNEL = "sda";
      add.OPTIONS = "watc";
    }
  ])

  # 7. Removed keys, unknown keys, newlines
  (expectError "removed-key-DEVNAME" "ENV{DEVNAME}" [
    {
      match.DEVNAME = "/dev/sda";
      set.MODE = "0660";
    }
  ])
  (expectError "removed-key-WAIT_FOR" "removed in modern systemd" [ { set.WAIT_FOR = "/dev/null"; } ])
  (expectError "unknown-key-typo" "did you mean `KERNEL`" [
    {
      match.KERNL = "sda";
      set.MODE = "0660";
    }
  ])
  (expectError "unknown-rule-field" "did you mean `match`" [
    {
      matches.KERNEL = "sda";
      set.MODE = "0660";
    }
  ])
  (expectError "newline-smuggling" "contains a newline" [
    {
      match.KERNEL = "sda\"\nRUN+=\"/bin/evil";
      set.MODE = "0660";
    }
  ])

  # 8. Whole-ruleset semantic checks
  (expectError "goto-undefined" "references undefined LABEL; did you mean `done`" [
    {
      match.KERNEL = "sda";
      set.GOTO = "don";
    }
    { set.LABEL = "done"; }
  ])
  (expectError "goto-backwards" "jumps backwards" [
    { set.LABEL = "top"; }
    {
      match.KERNEL = "sda";
      set.GOTO = "top";
    }
  ])
  (expectError "duplicate-label" "duplicate LABEL `dup`" [
    {
      match.KERNEL = "sda";
      set.GOTO = "dup";
    }
    { set.LABEL = "dup"; }
    { set.LABEL = "dup"; }
  ])
  (expectWarning "unused-label" "unused LABEL `orphan`" [
    { set.LABEL = "orphan"; }
  ])
  (expectWarning "empty-rule" "empty rule" [ { } ])
  (expectWarning "match-only-rule" "only match clauses" [ { match.KERNEL = "sda"; } ])
  (expectWarning "deprecated-udev-acl" "udev-acl" [
    {
      match.KERNEL = "hidraw*";
      add.TAG = [ "udev-acl" ];
    }
  ])

  # 9. Real ~/nixos/modules/peripherals.nix rules: 0 errors, 2 udev-acl deprecation warnings
  (check "peripherals-udev-acl-warnings" (
    peripheralsCheck.errors == [ ]
    && length (filter (hasInfix "udev-acl") peripheralsCheck.warnings) == 2
  ) peripheralsCheck)

  # 10. Module system
  (check "module-eval-merges" (
    length modEval.rules == 2
    && hasInfix ''KERNEL=="hidraw*"'' modEval.text
    && hasInfix ''GROUP="dialout"'' modEval.text
  ) modEval)
  (check "module-fail-reports-errors-and-assertions" (
    length modFailEval.config.problems.errors == 1
    && modFailEval.config.problems.assertions == [ "custom assertion failed" ]
  ) modFailEval.config.problems)
  (check "nixos-module-typed-udev-namespace"
    (hasInfix ''KERNEL=="hidraw*", MODE="0660"'' nixosModEval.config.services.udev.extraRules)
    nixosModEval.config.services.udev.extraRules
  )
]
