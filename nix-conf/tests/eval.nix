# Pure Nix evaluation test suite for typed-nix-conf.nix.
{ lib }:
let
  nixConf = import ../lib { inherit lib; };
  nix224 = nixConf.forVersion "2.24";
  nix231 = nixConf.forVersion "2.31";
  nix237 = nixConf.forVersion "2.37";
  lix291 = nixConf.forImpl "lix" "2.91";
  lix293 = nixConf.forImpl "lix" "2.93";
  det30 = nixConf.forImpl "determinate" "3.0";

  hasInfix = lib.hasInfix;
  anyMatch = pat: xs: lib.any (hasInfix pat) xs;

  validKey = "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=";

  tests = [
    # 1. Schema completeness across every shipped schema
    {
      name = "all schemas have zero missing parsers";
      ok = lib.all (s: (nixConf.forImpl s.impl s.version).schema.missing == [ ]) nixConf.supportedSchemas;
    }

    # 2. Valid comprehensive CppNix 2.37 config
    {
      name = "valid nix 2.37 config produces clean text with experimental-features first";
      ok =
        let
          r = nix237.checkConfig {
            accept-flake-config = true;
            auto-allocate-uids = true;
            experimental-features = [
              "nix-command"
              "flakes"
              "auto-allocate-uids"
            ];
            max-jobs = "auto";
            cores = 4;
            sandbox = "relaxed";
            min-free = "10G";
            max-free = 42949672960;
            sandbox-dev-shm-size = "50%";
            substituters = [ "https://cache.nixos.org" ];
            trusted-public-keys = [ validKey ];
            access-tokens = {
              "github.com" = "ghp_exampletoken";
            };
            builders = "@/etc/nix/machines";
            store = "auto";
            eval-profiler = "flamegraph";
            lint-url-literals = "warn";
            use-cgroups = true;
            external-builders = [
              {
                systems = [ "aarch64-linux" ];
                program = "/usr/bin/helper";
              }
            ];
          };
        in
        r.errors == [ ]
        && r.warnings == [ ]
        && lib.hasPrefix "experimental-features = nix-command flakes auto-allocate-uids\n" r.text
        && hasInfix "access-tokens = github.com=ghp_exampletoken\n" r.text;
    }

    # 3. Typos with "did you mean?" suggestions
    {
      name = "unknown setting suggests closest match (substitutors -> substituters)";
      ok =
        let
          r = nix237.checkConfig { substitutors = [ "https://cache.nixos.org" ]; };
        in
        r.errors != [ ] && anyMatch "did you mean `substituters`" r.errors;
    }
    {
      name = "unknown setting suggests closest match (max-job -> max-jobs)";
      ok =
        let
          r = nix237.checkConfig { max-job = 4; };
        in
        r.errors != [ ] && anyMatch "did you mean `max-jobs`" r.errors;
    }

    # 4. Parser validations
    {
      name = "sandbox rejects invalid value";
      ok =
        let
          r = nix237.checkConfig { sandbox = "maybe"; };
        in
        r.errors != [ ] && anyMatch "expected `true`, `false`, or `relaxed`" r.errors;
    }
    {
      name = "max-jobs rejects non-integer / negative";
      ok =
        let
          r1 = nix237.checkConfig { max-jobs = "nope"; };
          r2 = nix237.checkConfig { max-jobs = -1; };
        in
        r1.errors != [ ] && r2.errors != [ ];
    }
    {
      name = "size accepts K/M/G suffixes and rejects GiB";
      ok =
        let
          ok1 = nix237.checkConfig { min-free = "16G"; };
          bad1 = nix237.checkConfig { min-free = "16GiB"; };
        in
        ok1.errors == [ ] && bad1.errors != [ ];
    }
    {
      name = "sandbox-dev-shm-size validates tmpfs percentage bounds";
      ok =
        let
          ok1 = nix237.checkConfig { sandbox-dev-shm-size = "75%"; };
          bad1 = nix237.checkConfig { sandbox-dev-shm-size = "101%"; };
          bad2 = nix237.checkConfig { sandbox-dev-shm-size = "0%"; };
        in
        ok1.errors == [ ] && bad1.errors != [ ] && bad2.errors != [ ];
    }
    {
      name = "trusted-public-keys rejects missing colon, bad base64, and non-32-byte keys";
      ok =
        let
          r1 = nix237.checkConfig { trusted-public-keys = [ "notakey" ]; };
          r2 = nix237.checkConfig { trusted-public-keys = [ "cache:!!!invalid!!!" ]; };
          r3 = nix237.checkConfig { trusted-public-keys = [ "cache.example.org-1:AAAA" ]; };
        in
        anyMatch "<name>:<base64>" r1.errors
        && anyMatch "invalid base64" r2.errors
        && anyMatch "32-byte Ed25519" r3.errors;
    }
    {
      name = "access-tokens rejects entries without host=token";
      ok =
        let
          r = nix237.checkConfig { access-tokens = [ "notapair" ]; };
        in
        anyMatch "<host>=<token>" r.errors;
    }
    {
      name = "eval-profiler and lint-url-literals reject invalid enum values";
      ok =
        let
          r1 = nix237.checkConfig { eval-profiler = "bogus"; };
          r2 = nix237.checkConfig { lint-url-literals = "bogus"; };
        in
        r1.errors != [ ] && r2.errors != [ ];
    }
    {
      name = "builders list joins entries with semicolons";
      ok =
        let
          r = nix237.checkConfig {
            builders = [
              "ssh-ng://build@a x86_64-linux - 4 1"
              "ssh-ng://build@b aarch64-linux - 4 1"
            ];
          };
        in
        r.errors == [ ]
        &&
          r.text == "builders = ssh-ng://build@a x86_64-linux - 4 1 ; ssh-ng://build@b aarch64-linux - 4 1\n";
    }
    {
      name = "newline smuggling is rejected";
      ok =
        let
          r = nix237.checkConfig {
            bash-prompt = "hello\nsandbox = false";
          };
        in
        anyMatch "newline" r.errors;
    }

    # 5. extra-* prefix checks
    {
      name = "extra-* on scalar setting is rejected";
      ok =
        let
          r = nix237.checkConfig { extra-max-jobs = 4; };
        in
        anyMatch "scalar setting" r.errors;
    }
    {
      name = "extra-* on appendable setting is accepted";
      ok =
        let
          r = nix237.checkConfig {
            extra-substituters = [ "https://nix-community.cachix.org" ];
            extra-trusted-public-keys = [ validKey ];
          };
        in
        r.errors == [ ] && r.warnings == [ ];
    }
    {
      name = "non-overlapping <name> and extra-<name> produces no warning";
      ok =
        let
          r = nix237.checkConfig {
            substituters = [ "https://cache.nixos.org" ];
            extra-substituters = [ "https://nix-community.cachix.org" ];
          };
        in
        r.errors == [ ] && r.warnings == [ ];
    }
    {
      name = "overlapping <name> and extra-<name> produces a duplicate warning";
      ok =
        let
          r = nix237.checkConfig {
            substituters = [ "https://cache.nixos.org" ];
            extra-substituters = [
              "https://cache.nixos.org"
              "https://nix-community.cachix.org"
            ];
          };
        in
        r.errors == [ ] && anyMatch "duplicate entries" r.warnings;
    }
    {
      name = "module supports includes and optionalIncludes";
      ok =
        let
          e = nix237.evalConfig {
            modules = [
              {
                settings.max-jobs = "auto";
                includes = [ "/etc/nix/local.conf" ];
                optionalIncludes = [ "/run/secrets/rendered/nix-access-tokens" ];
              }
            ];
          };
        in
        lib.hasInfix "include /etc/nix/local.conf\n" e.text
        && lib.hasInfix "!include /run/secrets/rendered/nix-access-tokens\n" e.text;
    }

    # 6. Alias resolution & conflicts
    {
      name = "alias alone is accepted";
      ok =
        let
          r = nix237.checkConfig {
            binary-caches = [ "https://cache.nixos.org" ];
            binary-cache-public-keys = [ validKey ];
          };
        in
        r.errors == [ ];
    }
    {
      name = "alias + canonical name in same config is rejected";
      ok =
        let
          r = nix237.checkConfig {
            substituters = [ "https://cache.nixos.org" ];
            binary-caches = [ "https://nix-community.cachix.org" ];
          };
        in
        anyMatch "conflicting settings" r.errors;
    }

    # 7. Experimental feature gates
    {
      name = "accept-flake-config without flakes is rejected";
      ok =
        let
          r = nix237.checkConfig { accept-flake-config = true; };
        in
        anyMatch "requires experimental feature `flakes`" r.errors;
    }
    {
      name = "auto-allocate-uids without auto-allocate-uids feature is rejected";
      ok =
        let
          r = nix237.checkConfig { auto-allocate-uids = true; };
        in
        anyMatch "requires experimental feature `auto-allocate-uids`" r.errors;
    }
    {
      name = "impure-env without configurable-impure-env is rejected";
      ok =
        let
          r = nix237.checkConfig {
            impure-env = {
              FOO = "bar";
            };
          };
        in
        anyMatch "requires experimental feature `configurable-impure-env`" r.errors;
    }
    {
      name = "use-cgroups requires cgroups on nix 2.31 but is stabilized on nix 2.37";
      ok =
        let
          r231 = nix231.checkConfig { use-cgroups = true; };
          r237 = nix237.checkConfig { use-cgroups = true; };
        in
        anyMatch "requires experimental feature `cgroups`" r231.errors && r237.errors == [ ];
    }
    {
      name = "extra-experimental-features satisfies experimental feature gate";
      ok =
        let
          r = nix237.checkConfig {
            extra-experimental-features = [ "flakes" ];
            accept-flake-config = true;
          };
        in
        r.errors == [ ];
    }

    # 8. Security warnings
    {
      name = "sandbox = false, require-sigs = false, trusted-users = * emit security warnings";
      ok =
        let
          r = nix237.checkConfig {
            sandbox = false;
            require-sigs = false;
            trusted-users = [
              "root"
              "*"
            ];
          };
        in
        r.errors == [ ]
        && anyMatch "disables build sandboxing" r.warnings
        && anyMatch "disables binary cache signature verification" r.warnings
        && anyMatch "root-equivalent" r.warnings;
    }

    # 9. Cross-version & cross-dialect hints
    {
      name = "eval-profiler on nix 2.24 hints CppNix 2.28 or later";
      ok =
        let
          r = nix224.checkConfig { eval-profiler = "flamegraph"; };
        in
        anyMatch "requires CppNix 2.28 or later" r.errors;
    }
    {
      name = "lazy-trees on CppNix hints Determinate Nix 3.0";
      ok =
        let
          r = nix237.checkConfig { lazy-trees = true; };
        in
        anyMatch "Determinate Nix 3.0" r.errors;
    }
    {
      name = "repl-overlays on CppNix hints Lix 2.91+";
      ok =
        let
          r = nix237.checkConfig { repl-overlays = [ "/etc/nix/repl.nix" ]; };
        in
        anyMatch "Lix 2.91+" r.errors;
    }
    {
      name = "Lix 2.93 accepts repl-overlays, log-format, pipe-operator, lix-custom-sub-commands";
      ok =
        let
          r = lix293.checkConfig {
            experimental-features = [
              "nix-command"
              "flakes"
              "pipe-operator"
              "lix-custom-sub-commands"
            ];
            repl-overlays = [ "/etc/nix/repl.nix" ];
            log-format = "bar-with-logs";
          };
        in
        r.errors == [ ] && r.warnings == [ ];
    }
    {
      name = "pipe-operator on CppNix hints Lix while pipe-operators on Lix hints CppNix";
      ok =
        let
          rCpp = nix237.checkConfig { experimental-features = [ "pipe-operator" ]; };
          rLix = lix291.checkConfig { experimental-features = [ "pipe-operators" ]; };
        in
        anyMatch "Lix" rCpp.errors && anyMatch "CppNix" rLix.errors;
    }
    {
      name = "Determinate Nix 3.0 accepts lazy-trees, parallel-eval, eval-cores, flakehub-cache-server";
      ok =
        let
          r = det30.checkConfig {
            experimental-features = [
              "nix-command"
              "flakes"
              "lazy-trees"
              "parallel-eval"
            ];
            lazy-trees = true;
            parallel-eval = true;
            eval-cores = 8;
            flakehub-cache-server = "https://cache.flakehub.com";
          };
        in
        r.errors == [ ] && r.warnings == [ ];
    }

    # 10. forNix package auto-detection
    {
      name = "forNix detects CppNix, Lix, and Determinate Nix packages accurately";
      ok =
        let
          dCppExact = nixConf.forNix {
            pname = "nix";
            version = "2.37.0pre20261225";
          };
          dCppFloor = nixConf.forNix {
            pname = "nix";
            version = "2.29.2";
          };
          dLix = nixConf.forNix {
            pname = "lix";
            version = "2.93.0";
          };
          dDet = nixConf.forNix {
            pname = "determinate-nix";
            version = "3.0.1";
          };
        in
        dCppExact.impl == "nix"
        && dCppExact.version == "2.37"
        && dCppFloor.impl == "nix"
        && dCppFloor.version == "2.28"
        && dLix.impl == "lix"
        && dLix.version == "2.93"
        && dDet.impl == "determinate"
        && dDet.version == "3.0";
    }

    # 11. Module system evaluation + file location tracking
    {
      name = "evalConfig composes multiple modules cleanly";
      ok =
        let
          ev = nix237.evalConfig {
            modules = [
              {
                settings = {
                  experimental-features = [ "nix-command" ];
                  max-jobs = "auto";
                };
              }
              {
                settings = {
                  experimental-features = [ "flakes" ];
                  accept-flake-config = true;
                };
              }
            ];
          };
        in
        builtins.elem "nix-command" ev.settings.experimental-features
        && builtins.elem "flakes" ev.settings.experimental-features
        && hasInfix "accept-flake-config = true\n" ev.text
        && hasInfix "max-jobs = auto\n" ev.text;
    }
    {
      name = "evalConfig tracks file locations in problems";
      ok =
        let
          ev = lib.evalModules {
            modules = [
              nix237.module
              {
                _file = "/fake/modules/bad-nix.nix";
                settings.bogus-opt = true;
              }
            ];
          };
          err = builtins.head ev.config.problems.errors;
        in
        hasInfix "unknown setting" err.message && err.files == [ "/fake/modules/bad-nix.nix" ];
    }

    # 12. NixOS / nix-darwin module namespace (`typed.nix-conf`)
    {
      name = "nixos and darwin modules expose typed.nix-conf and forward to nix.settings";
      ok =
        let
          stubHost = {
            options.nix = {
              package = lib.mkOption { type = lib.types.raw; };
              settings = lib.mkOption {
                type = lib.types.attrsOf lib.types.anything;
                default = { };
              };
              extraOptions = lib.mkOption {
                type = lib.types.lines;
                default = "";
              };
            };
            config = {
              _module.args.pkgs = { };
              nix.package = {
                pname = "nix";
                version = "2.37.0";
              };
              typed.nix-conf = {
                settings = {
                  experimental-features = [
                    "nix-command"
                    "flakes"
                  ];
                  max-jobs = "auto";
                };
                optionalIncludes = [ "/run/secrets/nix-access-tokens" ];
              };
            };
          };
          evNixos = lib.evalModules {
            modules = [
              ../nixos/module.nix
              stubHost
            ];
          };
          evDarwin = lib.evalModules {
            modules = [
              ../darwin/module.nix
              stubHost
            ];
          };
        in
        evNixos.config.nix.settings.max-jobs == "auto"
        && hasInfix "!include /run/secrets/nix-access-tokens\n" evNixos.config.nix.extraOptions
        && evDarwin.config.nix.settings.max-jobs == "auto"
        && hasInfix "!include /run/secrets/nix-access-tokens\n" evDarwin.config.nix.extraOptions;
    }
  ];

  failed = lib.filter (t: !t.ok) tests;
in
if failed != [ ] then
  throw (
    "typed-nix-conf.nix eval tests failed (${toString (builtins.length failed)}/${toString (builtins.length tests)}):\n"
    + lib.concatMapStrings (t: "  - FAIL: ${t.name}\n") failed
  )
else
  {
    ok = true;
    count = builtins.length tests;
  }
