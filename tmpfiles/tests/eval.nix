# Pure Nix eval test suite for typed-tmpfiles.nix. Returns a list of failure
# records; `[]` means every test passed.
{ lib, pkgs }:
let
  tmpfiles = import ../lib { inherit lib; };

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
    name: rules:
    let
      r = tmpfiles.checkRules rules;
    in
    check name (r.errors == [ ] && r.warnings == [ ]) {
      inherit (r) errors warnings;
    };

  expectError =
    name: substr: rules:
    let
      r = tmpfiles.checkRules rules;
    in
    check name (r.errors != [ ] && hasErr substr r) {
      expectedSubstring = substr;
      inherit (r) errors;
    };

  expectWarning =
    name: substr: rules:
    let
      r = tmpfiles.checkRules rules;
    in
    check name (r.errors == [ ] && hasWarn substr r) {
      expectedSubstring = substr;
      inherit (r) errors warnings;
    };

  # Test module evaluation and NixOS integration.
  modEval = tmpfiles.evalRules {
    modules = [
      {
        rules = [
          {
            type = "d";
            path = "/var/lib/app";
            mode = "0750";
            user = "app";
            group = "app";
          }
        ];
      }
      {
        rules = [
          "L+ /var/lib/app/current - - - - /var/lib/app/v1"
        ];
      }
    ];
  };

  nixosEval = lib.evalModules {
    modules = [
      (import ../nixos/module.nix)
      {
        options.systemd.tmpfiles.rules = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        options.assertions = lib.mkOption {
          type = lib.types.listOf lib.types.attrs;
          default = [ ];
        };
        options.warnings = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        config = {
          _module.args.pkgs = pkgs;
          systemd.tmpfiles.rules = [
            "d /var/lib/existing 0755 root root -"
          ];
          typed.tmpfiles = {
            checkExisting = true;
            rules = [
              {
                type = "d";
                path = "/var/lib/typed";
                mode = "0750";
                user = "root";
                group = "root";
              }
            ];
          };
        };
      }
    ];
  };

  nixosBadExisting = lib.evalModules {
    modules = [
      (import ../nixos/module.nix)
      {
        options.systemd.tmpfiles.rules = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        options.assertions = lib.mkOption {
          type = lib.types.listOf lib.types.attrs;
          default = [ ];
        };
        options.warnings = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        config = {
          _module.args.pkgs = pkgs;
          systemd.tmpfiles.rules = [
            "d /var/lib/broken 0999 root root -"
          ];
          typed.tmpfiles.checkExisting = true;
        };
      }
    ];
  };

  quotedRender = tmpfiles.checkRules [
    {
      type = "d";
      path = "/var/lib/my app/data";
      mode = "0755";
      user = "root";
      group = "root";
    }
  ];

  rawQuotedParse = tmpfiles.validateRuleString ''d "/var/lib/my app/data" 0755 root root -'';

  structModsRender = tmpfiles.checkRules [
    {
      type = "f";
      bootOnly = true;
      force = true;
      base64 = true;
      path = "/run/app/secret";
      mode = "0600";
      user = "root";
      group = "root";
      argument = "SGVsbG8K";
    }
  ];

  tests = lib.concatLists [
    # --- Examples ---
    (expectClean "example-server" (import ../examples/server.nix))
    (expectClean "example-service" (import ../examples/service.nix))

    # --- Structured & raw valid rules ---
    (expectClean "valid-basic-types" [
      {
        type = "f";
        path = "/run/a";
        mode = "0644";
        user = "root";
        group = "root";
      }
      {
        type = "f+";
        path = "/run/b";
        mode = "0600";
        argument = "hello";
      }
      {
        type = "w-";
        path = "/proc/sys/vm/swappiness";
        argument = "10";
      }
      {
        type = "d!";
        path = "/run/boot-only";
        mode = "0755";
      }
      {
        type = "L+";
        path = "/run/link";
        argument = "/run/a";
      }
      {
        type = "c";
        path = "/dev/mychar";
        mode = "0660";
        argument = "1:3";
      }
      {
        type = "b";
        path = "/dev/myblk";
        mode = "0660";
        argument = "8:0";
      }
      {
        type = "C";
        path = "/etc/copied";
        argument = "/etc/os-release";
      }
      {
        type = "h";
        path = "/var/lib/db";
        argument = "+C";
      }
      {
        type = "H";
        path = "/var/lib/immutable";
        argument = "-i";
      }
      {
        type = "a+";
        path = "/var/log/app";
        argument = "d:g:adm:r-x,g:adm:r-x";
      }
      {
        type = "t";
        path = "/var/log/app";
        argument = "user.a=1 user.b=2";
      }
      {
        type = "r";
        path = "/tmp/old-file";
      }
      {
        type = "R";
        path = "/tmp/old-dir";
      }
      {
        type = "x";
        path = "/tmp/keep-*";
      }
      {
        type = "X";
        path = "/tmp/keep-dir";
      }
      {
        type = "z";
        path = "/etc/ssh/ssh_host_ed25519_key";
        mode = "0600";
        user = "root";
        group = "root";
      }
      {
        type = "Z";
        path = "/var/lib/app";
        mode = "0750";
        user = "app";
        group = "app";
      }
    ])
    (expectClean "valid-mode-prefixes" [
      "d /run/m1 ~0750 root root -"
      "d /run/m2 :0700 :root :root -"
      "d /run/m3 ~:0755 0 0 -"
      "d /run/m4 :~1777 %u %g -"
    ])
    (expectClean "valid-age-variants" [
      "d /run/a1 0755 root root 0"
      "d /run/a2 0755 root root 10d"
      "d /run/a3 0755 root root 2w"
      "d /run/a4 0755 root root 1h30m"
      "d /run/a5 0755 root root ~10d"
      "d /run/a6 0755 root root am:7d"
      "d /run/a7 0755 root root ~abcmABCM:30d"
      "d /run/a8 0755 root root infinity"
      ''d /run/a9 0755 root root "1h 30m"''
    ])
    (check "quoted-age-render" (
      let
        r = tmpfiles.checkRules [
          {
            type = "d";
            path = "/run/a10";
            mode = "0755";
            age = "1h 30m";
          }
        ];
      in
      r.errors == [ ] && r.lines == [ ''d /run/a10 0755 - - "1h 30m"'' ]
    ) "quoted age should render with double quotes")
    (check "store-path-context-preserved" (
      let
        drv = pkgs.writeText "tmpfiles-target" "hi";
        r = tmpfiles.checkRules [
          "L+ /run/ctx-raw - - - - ${drv}"
          {
            type = "L+";
            path = "/run/ctx-struct";
            argument = "${drv}";
          }
        ];
      in
      r.errors == [ ]
      && builtins.length (builtins.attrNames (builtins.getContext (builtins.elemAt r.lines 0))) == 1
      && builtins.length (builtins.attrNames (builtins.getContext (builtins.elemAt r.lines 1))) == 1
    ) "derivation string context must be preserved on rendered lines")
    (expectClean "valid-specifiers" [
      "d %t/app 0755 %u %g -"
      "d %h/.cache/app 0700 %U %G -"
      "d %C/app 0755 root root -"
      "d %S/app 0755 root root -"
      "d %L/app 0755 root root -"
      "d /var/lib/app-%%-%m 0755 root root -"
    ])
    (expectClean "valid-comments-and-blanks-in-raw" [
      "# a comment"
      ""
      "d /run/ok 0755 root root -"
    ])
    (expectClean "valid-boot-remove-then-create" [
      "r! /run/app.sock - - - -"
      "f /run/app.sock 0600 root root -"
    ])
    (expectClean "valid-multiple-w-append" [
      "w+ /run/log - - - - first"
      "w+ /run/log - - - - second"
    ])

    # --- Rendering & quoting ---
    (check "quoted-path-render" (
      quotedRender.errors == [ ]
      && quotedRender.lines == [ ''d "/var/lib/my app/data" 0755 root root -'' ]
    ) quotedRender)
    (check "raw-quoted-path-parse" (
      rawQuotedParse.errors == [ ] && rawQuotedParse.rule.path == "/var/lib/my app/data"
    ) rawQuotedParse)
    (check "structured-modifiers-render" (
      structModsRender.errors == [ ]
      && structModsRender.lines == [ "f!+~ /run/app/secret 0600 root root - SGVsbG8K" ]
    ) structModsRender)

    # --- Invalid type & modifiers ---
    (expectError "err-unknown-type" "unknown tmpfiles type" [ "Y /run/x 0755 root root -" ])
    (expectError "err-unknown-modifier" "unknown modifier" [ "d@ /run/x 0755 root root -" ])
    (expectError "err-duplicate-modifier" "duplicate modifier" [ "d!! /run/x 0755 root root -" ])
    (expectError "err-plus-on-d" "not allowed for type `d`" [ "d+ /run/x 0755 root root -" ])
    (expectError "err-base64-on-d" "not allowed for type `d`" [ "d~ /run/x 0755 root root -" ])
    (expectError "err-base64-on-L" "not allowed for type `L`" [ "L~ /run/x - - - - /run/y" ])
    (expectError "err-cred-on-d" "not allowed for type `d`" [ "d^ /run/x 0755 root root -" ])
    (expectError "err-replace-on-w" "not allowed for type `w`" [ "w= /run/x - - - - foo" ])
    (expectError "err-purge-on-r" "not allowed for type `r`" [ "r$ /run/x - - - -" ])
    (expectError "err-ignore-missing-on-d" "not allowed for type `d`" [ "d? /run/x 0755 root root -" ])

    # --- Invalid path, quoting, smuggling ---
    (expectError "err-relative-path" "must be an absolute path" [ "d relative/path 0755 root root -" ])
    (expectError "err-unknown-specifier" "unknown specifier `%z`" [ "d /run/%z 0755 root root -" ])
    (expectError "err-trailing-percent" "trailing `%`" [ "d /run/foo% 0755 root root -" ])
    (expectError "err-newline-smuggling" "contains a newline" [
      {
        type = "d";
        path = "/run/a\nR /";
      }
    ])
    (expectError "err-cr-smuggling" "contains a carriage return" [
      {
        type = "d";
        path = "/run/a\rfoo";
      }
    ])
    (expectError "err-unterminated-quote" "unterminated" [ ''d "/run/unterminated 0755 root root -'' ])
    (expectError "err-unquoted-space-in-raw" "invalid octal mode" [
      "d /var/lib/my app 0755 root root -"
    ])

    # --- Invalid mode, user, group, age ---
    (expectError "err-bad-octal-mode" "invalid octal mode" [ "d /run/x 0999 root root -" ])
    (expectError "err-dup-tilde-mode" "duplicate `~`" [ "d /run/x ~~0755 root root -" ])
    (expectError "err-bad-user" "invalid user" [ "d /run/x 0755 bad/user root -" ])
    (expectError "err-bad-group" "invalid group" [ "d /run/x 0755 root bad:group -" ])
    (expectError "err-bad-age" "invalid age timespan" [ "d /run/x 0755 root root 10z" ])
    (expectError "err-bad-age-by" "invalid age-by" [ "d /run/x 0755 root root x:10d" ])
    (expectError "err-tilde-age-on-r" "not supported for `r`" [ "r /run/x - - - ~10d" ])

    # --- Type-specific argument checks ---
    (expectError "err-symlink-missing-target" "requires an argument" [ "L /run/link - - - -" ])
    (expectError "err-write-missing-arg" "requires an argument" [ "w /run/file - - - -" ])
    (expectError "err-dev-bad-major-minor" "invalid device major:minor" [
      "c /dev/bad 0660 root root - 1:abc"
    ])
    (expectError "err-chattr-bad-flag" "unknown file attribute" [ "h /var/lib/app - - - - +Z" ])
    (expectError "err-chattr-empty-plus" "requires at least one attribute flag" [
      "h /var/lib/app - - - - +"
    ])
    (expectError "err-acl-invalid" "invalid ACL entry" [ "a /var/log/app - - - - bogus" ])
    (expectError "err-xattr-invalid" "malformed extended attribute" [
      "t /var/log/app - - - - noequals"
    ])
    (expectError "err-unexpected-arg-r" "does not take an argument" [
      "r /run/old - - - - extra"
    ])
    (expectError "err-unexpected-arg-x" "does not take an argument" [
      "x /run/keep - - - - extra"
    ])
    (expectError "err-bad-base64" "invalid base64" [ "f~ /run/b64 0644 root root - not!base64" ])
    (expectError "err-missing-cred-name" "requires a credential name" [
      "f^ /run/cred 0600 root root -"
    ])
    (expectError "err-bad-cred-name" "invalid credential name" [
      "f^ /run/cred 0600 root root - bad/cred"
    ])

    # --- Cross-rule & safety checks ---
    (expectError "err-destructive-root-D" "refusing destructive `D` rule on root" [
      "D / 0755 root root -"
    ])
    (expectError "err-destructive-root-R" "refusing destructive `R` rule on root" [
      "R / - - - -"
    ])
    (expectError "err-conflict-file-dir" "conflicting rules on path" [
      "f /run/conflict 0644 root root -"
      "d /run/conflict 0755 root root -"
    ])
    (expectError "err-conflict-create-remove" "conflicting rules on path" [
      "d /run/conflict 0755 root root -"
      "r /run/conflict - - - -"
    ])

    # --- Warnings ---
    (expectWarning "warn-deprecated-F" "deprecated" [ "F /run/old 0644 root root -" ])
    (expectWarning "warn-legacy-m" "legacy" [ "m /run/old 0644 root root -" ])
    (expectWarning "warn-mode-on-symlink" "has no effect" [
      "L /run/link 0755 - - - /run/target"
    ])
    (expectWarning "warn-age-on-file" "has no effect" [ "f /run/file 0644 root root 10d" ])
    (expectWarning "warn-duplicate-rule" "duplicate identical rule" [
      "d /run/dup 0755 root root -"
      "d /run/dup/ 0755 root root -"
    ])
    (expectWarning "warn-critical-path-R" "critical system path" [ "R /etc - - - -" ])

    # --- Structured field errors ---
    (expectError "err-unknown-struct-field" "unknown rule field `pat`" [
      {
        type = "d";
        pat = "/run/typo";
      }
    ])
    (expectError "err-bad-bool-modifier" "must be a boolean" [
      {
        type = "d";
        path = "/run/x";
        bootOnly = "yes";
      }
    ])

    # --- Module & NixOS integration ---
    (check "eval-rules-merges-modules" (length modEval.lines == 2) modEval.lines)
    (check "nixos-forwards-and-checks-existing" (
      length nixosEval.config.systemd.tmpfiles.rules == 2
      && (builtins.head nixosEval.config.assertions).assertion == true
    ) nixosEval.config)
    (check "nixos-check-existing-catches-bad-raw" (
      (builtins.head nixosBadExisting.config.assertions).assertion == false
      && hasInfix "invalid octal mode" (builtins.head nixosBadExisting.config.assertions).message
    ) nixosBadExisting.config.assertions)
  ];
in
tests
