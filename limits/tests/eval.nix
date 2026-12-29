# Pure Nix evaluation tests for typed-limits.nix.
# Returns `[]` on success, or a list of `{ name, detail }` failures.
{
  lib,
  pkgs ? null,
}:
let
  limitsLib = import ../lib { inherit lib; };

  hasSubstr = sub: xs: lib.any (lib.hasInfix sub) xs;

  run =
    tests:
    lib.concatMap (
      t:
      if t.ok then
        [ ]
      else
        [
          {
            inherit (t) name;
            detail = t.detail or "assertion failed";
          }
        ]
    ) tests;

  check = name: ok: detail: {
    inherit name ok detail;
  };

  allExpectedItems = [
    "core"
    "data"
    "fsize"
    "memlock"
    "nofile"
    "rss"
    "stack"
    "cpu"
    "nproc"
    "as"
    "maxlogins"
    "maxsyslogins"
    "nonewprivs"
    "priority"
    "locks"
    "sigpending"
    "msgqueue"
    "nice"
    "rtprio"
    "rttime"
    "chroot"
  ];

  allTests = [
    # 1. Schema completeness
    (check "schema-versions-nonempty" (limitsLib.supportedVersions != [ ]) "supportedVersions is empty")
    (check "schema-missing-parsers-empty" (limitsLib.schema.missing == [ ]) (
      builtins.toJSON limitsLib.schema.missing
    ))
    (check "schema-all-items-present" (lib.all (it: limitsLib.schema.items ? ${it}) allExpectedItems) (
      builtins.toJSON (lib.filter (it: !(limitsLib.schema.items ? ${it})) allExpectedItems)
    ))

    # 2. Domain validation (valid forms)
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "*";
            type = "soft";
            item = "nofile";
            value = 65536;
          }
          {
            domain = "alice";
            type = "hard";
            item = "nproc";
            value = 512;
          }
          {
            domain = "@audio";
            type = "-";
            item = "rtprio";
            value = 95;
          }
          {
            domain = "%users";
            type = "-";
            item = "maxlogins";
            value = 10;
          }
          {
            domain = "%";
            type = "-";
            item = "maxlogins";
            value = 50;
          }
          {
            domain = "%:100";
            type = "-";
            item = "maxlogins";
            value = 8;
          }
          {
            domain = "1000";
            type = "soft";
            item = "core";
            value = 0;
          }
          {
            domain = "@100";
            type = "hard";
            item = "locks";
            value = 64;
          }
          {
            domain = "1000:60000";
            type = "-";
            item = "nonewprivs";
            value = 1;
          }
          {
            domain = "1000:";
            type = "hard";
            item = "cpu";
            value = 60;
          }
          {
            domain = ":123";
            type = "hard";
            item = "cpu";
            value = 30;
          }
          {
            domain = "@500:1000";
            type = "soft";
            item = "fsize";
            value = 1024;
          }
          {
            domain = "@500:";
            type = "soft";
            item = "data";
            value = 2048;
          }
          {
            domain = "@:100";
            type = "soft";
            item = "stack";
            value = 8192;
          }
        ];
      in
      check "domains-all-valid" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )

    # 3. Domain validation (invalid forms)
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "";
            type = "-";
            item = "nofile";
            value = 1024;
          }
          {
            domain = "bad user";
            type = "-";
            item = "nofile";
            value = 1024;
          }
          {
            domain = "user\ninjected";
            type = "-";
            item = "nofile";
            value = 1024;
          }
          {
            domain = "user#comment";
            type = "-";
            item = "nofile";
            value = 1024;
          }
          {
            domain = "500:100";
            type = "-";
            item = "nofile";
            value = 1024;
          }
          {
            domain = "@500:100";
            type = "-";
            item = "nofile";
            value = 1024;
          }
          {
            domain = ":";
            type = "-";
            item = "nofile";
            value = 1024;
          }
          {
            domain = "@:";
            type = "-";
            item = "nofile";
            value = 1024;
          }
          {
            domain = "%100:200";
            type = "-";
            item = "maxlogins";
            value = 4;
          }
          {
            domain = "%:abc";
            type = "-";
            item = "maxlogins";
            value = 4;
          }
        ];
      in
      check "domains-invalid-rejected" (builtins.length r.errors == 10) (builtins.toJSON r.errors)
    )

    # 4. Type validation + did-you-mean
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "*";
            type = "sotf";
            item = "nofile";
            value = 1024;
          }
        ];
      in
      check "type-did-you-mean" (hasSubstr "did you mean `soft`" r.errors) (builtins.toJSON r.errors)
    )
    (
      let
        # Omitted `type` defaults to `-` matching NixOS security.pam.loginLimits
        r = limitsLib.checkConfig [
          {
            domain = "*";
            item = "nofile";
            value = 1024;
          }
        ];
      in
      check "type-default-dash" (r.errors == [ ] && (builtins.head r.loginLimits).type == "-") (
        builtins.toJSON r
      )
    )

    # 5. Item validation + did-you-mean
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "*";
            type = "soft";
            item = "nofiel";
            value = 1024;
          }
          {
            domain = "*";
            type = "soft";
            item = "memlok";
            value = 1024;
          }
        ];
      in
      check "item-did-you-mean" (
        hasSubstr "did you mean `nofile`" r.errors && hasSubstr "did you mean `memlock`" r.errors
      ) (builtins.toJSON r.errors)
    )

    # 6. Unknown / missing fields
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "*";
            tyep = "soft";
            item = "nofile";
            value = 1024;
          }
          {
            domain = "*";
            type = "soft";
          }
        ];
      in
      check "fields-unknown-and-missing" (
        hasSubstr "did you mean `type`" r.errors
        && hasSubstr "missing required field `item`" r.errors
        && hasSubstr "missing required field `value`" r.errors
      ) (builtins.toJSON r.errors)
    )

    # 7. Value validation: unlimited keywords, ranges, chroot
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "@devs";
            type = "-";
            item = "core";
            value = "unlimited";
          }
          {
            domain = "@devs";
            type = "-";
            item = "as";
            value = "infinity";
          }
          {
            domain = "@devs";
            type = "-";
            item = "rss";
            value = -1;
          }
          {
            domain = "@devs";
            type = "-";
            item = "sigpending";
            value = 1024;
          }
          {
            domain = "@devs";
            type = "-";
            item = "msgqueue";
            value = 819200;
          }
          {
            domain = "@devs";
            type = "-";
            item = "rttime";
            value = 200000;
          }
          {
            domain = "@devs";
            type = "-";
            item = "maxsyslogins";
            value = 100;
          }
          {
            domain = "@devs";
            type = "-";
            item = "nice";
            value = -20;
          }
          {
            domain = "@devs";
            type = "-";
            item = "priority";
            value = 19;
          }
          {
            domain = "@devs";
            type = "-";
            item = "rtprio";
            value = 99;
          }
          {
            domain = "@devs";
            type = "-";
            item = "nonewprivs";
            value = 0;
          }
          {
            domain = "jailuser";
            type = "-";
            item = "chroot";
            value = "/srv/jail";
          }
        ];
      in
      check "values-valid-all-types" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "*";
            type = "-";
            item = "nice";
            value = -21;
          }
          {
            domain = "*";
            type = "-";
            item = "nice";
            value = 20;
          }
          {
            domain = "*";
            type = "-";
            item = "nice";
            value = "unlimited";
          }
          {
            domain = "*";
            type = "-";
            item = "priority";
            value = -21;
          }
          {
            domain = "*";
            type = "-";
            item = "priority";
            value = "infinity";
          }
          {
            domain = "*";
            type = "-";
            item = "rtprio";
            value = -1;
          }
          {
            domain = "*";
            type = "-";
            item = "rtprio";
            value = 100;
          }
          {
            domain = "*";
            type = "-";
            item = "nonewprivs";
            value = 2;
          }
          {
            domain = "*";
            type = "-";
            item = "chroot";
            value = "relative/path";
          }
          {
            domain = "*";
            type = "-";
            item = "nofile";
            value = -5;
          }
          {
            domain = "*";
            type = "-";
            item = "nofile";
            value = "abc";
          }
        ];
      in
      check "values-invalid-rejected" (builtins.length r.errors == 11) (builtins.toJSON r.errors)
    )

    # 8. Cross-checks: `%` domain with non-maxlogins item
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "%users";
            type = "-";
            item = "nofile";
            value = 4096;
          }
          {
            domain = "%";
            type = "-";
            item = "nproc";
            value = 100;
          }
        ];
      in
      check "percent-domain-only-maxlogins" (
        builtins.length r.errors == 2 && hasSubstr "only valid for `maxlogins`" r.errors
      ) (builtins.toJSON r.errors)
    )

    # 9. Cross-checks: soft > hard (numeric, unlimited, and nice)
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "*";
            type = "soft";
            item = "nofile";
            value = 8192;
          }
          {
            domain = "*";
            type = "hard";
            item = "nofile";
            value = 4096;
          }
        ];
      in
      check "soft-exceeds-hard-numeric" (hasSubstr "soft limit (8192) exceeds hard limit (4096)" r.errors)
        (builtins.toJSON r.errors)
    )
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "@devs";
            type = "soft";
            item = "core";
            value = "unlimited";
          }
          {
            domain = "@devs";
            type = "hard";
            item = "core";
            value = 1024;
          }
        ];
      in
      check "soft-exceeds-hard-unlimited"
        (hasSubstr "soft limit (unlimited) exceeds hard limit (1024)" r.errors)
        (builtins.toJSON r.errors)
    )
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "@audio";
            type = "soft";
            item = "nice";
            value = -15;
          }
          {
            domain = "@audio";
            type = "hard";
            item = "nice";
            value = -5;
          }
        ];
      in
      check "soft-exceeds-hard-nice" (hasSubstr "soft limit (-15) exceeds hard limit (-5)" r.errors) (
        builtins.toJSON r.errors
      )
    )
    (
      let
        # Valid nice: soft = 0 (lower privilege), hard = -10 (higher privilege)
        r = limitsLib.checkConfig [
          {
            domain = "@audio";
            type = "soft";
            item = "nice";
            value = 0;
          }
          {
            domain = "@audio";
            type = "hard";
            item = "nice";
            value = -10;
          }
        ];
      in
      check "soft-within-hard-nice-valid" (r.errors == [ ]) (builtins.toJSON r.errors)
    )

    # 10. Warnings: duplicate, nofile > fs.nr_open, memlock unlimited with `*`
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "*";
            type = "soft";
            item = "nofile";
            value = 65536;
          }
          {
            domain = "*";
            type = "soft";
            item = "nofile";
            value = 131072;
          }
        ];
      in
      check "warn-duplicate-entry" (r.errors == [ ] && hasSubstr "duplicate entry" r.warnings) (
        builtins.toJSON r
      )
    )
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "*";
            type = "hard";
            item = "nofile";
            value = 2000000;
          }
        ];
      in
      check "warn-nofile-exceeds-nr-open" (r.errors == [ ] && hasSubstr "fs.nr_open" r.warnings) (
        builtins.toJSON r
      )
    )
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "*";
            type = "-";
            item = "memlock";
            value = "unlimited";
          }
        ];
      in
      check "warn-memlock-unlimited-wildcard" (
        r.errors == [ ] && hasSubstr "wildcard `*` domain" r.warnings
      ) (builtins.toJSON r)
    )

    # 11. Examples validate cleanly
    (
      let
        d = limitsLib.checkConfig (import ../examples/desktop.nix);
        h = limitsLib.checkConfig (import ../examples/hardened.nix);
      in
      check "examples-valid" (
        d.errors == [ ] && d.warnings == [ ] && h.errors == [ ] && h.warnings == [ ]
      ) (builtins.toJSON { inherit d h; })
    )

    # 12. Module evaluation (`limits`, `rules`, `assertions`, `warnings`)
    (
      let
        ev = limitsLib.evalConfig {
          modules = [
            {
              limits = [
                {
                  domain = "*";
                  type = "soft";
                  item = "nofile";
                  value = "65536";
                }
              ];
              rules = [
                {
                  domain = "*";
                  type = "hard";
                  item = "nofile";
                  value = 524288;
                }
              ];
            }
          ];
        };
      in
      check "module-eval-limits-and-rules" (
        builtins.length ev.loginLimits == 2
        && ev.text == "*\tsoft\tnofile\t65536\n*\thard\tnofile\t524288\n"
      ) (builtins.toJSON { inherit (ev) loginLimits text; })
    )
    (
      let
        ev = lib.evalModules {
          modules = [
            limitsLib.module
            {
              limits = [
                {
                  domain = "*";
                  type = "soft";
                  item = "nofile";
                  value = 65536;
                }
              ];
              assertions = [
                {
                  assertion = false;
                  message = "custom limit assertion failed";
                }
              ];
            }
          ];
        };
      in
      check "module-assertions-captured" (
        ev.config.problems.assertions == [ "custom limit assertion failed" ]
      ) (builtins.toJSON ev.config.problems)
    )

    # 13. NixOS module integration forwards to `security.pam.loginLimits`
    (
      let
        nixosEval = lib.evalModules {
          modules = [
            {
              options.security.pam.loginLimits = lib.mkOption {
                type = lib.types.listOf lib.types.attrs;
                default = [ ];
              };
              config._module.args.pkgs = pkgs;
            }
            ../nixos/module.nix
            {
              typed.limits.limits = [
                {
                  domain = "*";
                  type = "soft";
                  item = "nofile";
                  value = "65536";
                }
              ];
            }
          ];
        };
      in
      check "nixos-module-forwards-loginLimits" (
        nixosEval.config.security.pam.loginLimits == [
          {
            domain = "*";
            type = "soft";
            item = "nofile";
            value = "65536";
          }
        ]
      ) (builtins.toJSON nixosEval.config.security.pam.loginLimits)
    )

    # 14. Regression: large integer strings report clean validation errors instead of overflowing
    (
      let
        r = limitsLib.checkConfig [
          {
            domain = "*";
            type = "hard";
            item = "nofile";
            value = "99999999999999999999999999";
          }
          {
            domain = "*";
            type = "-";
            item = "nice";
            value = "99999999999999999999999999";
          }
          {
            domain = "99999999999999999999999999:100";
            type = "-";
            item = "nofile";
            value = 1024;
          }
        ];
      in
      check "large-integers-no-overflow" (
        builtins.length r.errors == 3
        && hasSubstr "exceeds maximum supported 64-bit integer" r.errors
        && hasSubstr "out of range [-20, 19]" r.errors
        && hasSubstr "exceeds maximum 32-bit uid" r.errors
      ) (builtins.toJSON r.errors)
    )

    # 15. Regression: NixOS module forces assertions even when limits/rules are empty
    (
      let
        res = builtins.tryEval (
          let
            nixosEval = lib.evalModules {
              modules = [
                {
                  options.security.pam.loginLimits = lib.mkOption {
                    type = lib.types.listOf lib.types.attrs;
                    default = [ ];
                  };
                  config._module.args.pkgs = pkgs;
                }
                ../nixos/module.nix
                {
                  typed.limits.assertions = [
                    {
                      assertion = false;
                      message = "empty-limits assertion fires";
                    }
                  ];
                }
              ];
            };
          in
          builtins.deepSeq nixosEval.config.security.pam.loginLimits true
        );
      in
      check "nixos-module-forces-empty-assertions" (!res.success) "expected assertion failure"
    )
  ];
in
run allTests
