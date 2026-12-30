# Pure Nix evaluation tests for typed-valkey.nix.
# Returns a list of failed test names; empty list means all tests passed.
{ lib, pkgs }:
let
  vk = import ../lib { inherit lib; };

  hasError = substr: res: lib.any (e: lib.hasInfix substr e) res.errors;
  hasWarning = substr: res: lib.any (w: lib.hasInfix substr w) res.warnings;

  tests = {
    # --- Schema completeness ------------------------------------------------
    schema-versions = vk.supportedVersions != [ ];
    schema-missing-none = vk.schema.missing == [ ];
    for-valkey-pkg = (vk.forValkey pkgs.valkey).version == vk.version;

    # --- Basic types and rendering ------------------------------------------
    basic-valid =
      let
        r = vk.checkConfig {
          port = 6379;
          bind = [
            "127.0.0.1"
            "-::1"
          ];
          protected-mode = true;
          rdbchecksum = true;
          daemonize = false;
          maxmemory = "256mb";
          maxmemory-policy = "allkeys-lru";
          appendonly = true;
          appendfsync = "everysec";
          loglevel = "notice";
          supervised = "systemd";
          unixsocketperm = "660";
        };
      in
      r.errors == [ ]
      && r.warnings == [ ]
      && lib.hasInfix "port 6379\n" r.text
      && lib.hasInfix "bind 127.0.0.1 -::1\n" r.text
      && lib.hasInfix "protected-mode yes\n" r.text
      && lib.hasInfix "daemonize no\n" r.text
      && lib.hasInfix "maxmemory 256mb\n" r.text
      && lib.hasInfix "maxmemory-policy allkeys-lru\n" r.text
      && lib.hasInfix "appendfsync everysec\n" r.text
      && lib.hasInfix "unixsocketperm 660\n" r.text;

    # --- Case-insensitivity, did-you-mean, duplicates -----------------------
    case-insensitive-lookup =
      let
        r = vk.checkConfig {
          PORT = 6380;
          MaxMemory = "1gb";
          Protected-Mode = "YES";
        };
      in
      r.errors == [ ]
      && lib.hasInfix "port 6380\n" r.text
      && lib.hasInfix "maxmemory 1gb\n" r.text
      && lib.hasInfix "protected-mode YES\n" r.text
      && r.nixosSettings.protected-mode == true;

    unknown-directive-suggestion = hasError "did you mean `maxmemory`" (
      vk.checkConfig { maxmemroy = "256mb"; }
    );

    case-insensitive-duplicate = hasError "duplicates" (
      vk.checkConfig {
        port = 6379;
        Port = 6380;
      }
    );

    alias-duplicate = hasError "duplicates" (
      vk.checkConfig {
        replicaof = "10.0.0.1 6379";
        slaveof = "10.0.0.2 6379";
      }
    );

    # --- Newline & quote safety ---------------------------------------------
    newline-smuggling = hasError "contains a newline" (
      vk.checkConfig {
        requirepass = "secret\nport 9999";
      }
    );

    cr-smuggling = hasError "contains a carriage return" (
      vk.checkConfig {
        requirepass = "secret\rport 9999";
      }
    );

    unbalanced-quote-multi-arg = hasError "unbalanced quotes" (
      vk.checkConfig {
        rename-command = "FLUSHALL \"unterminated";
      }
    );

    quoting-whitespace-and-quotes =
      let
        r = vk.checkConfig {
          requirepass = ''my "secret" pass'';
          logfile = "";
        };
      in
      r.errors == [ ]
      && lib.hasInfix ''requirepass "my \"secret\" pass"'' r.text
      && lib.hasInfix ''logfile ""'' r.text;

    # --- Booleans -----------------------------------------------------------
    bool-valid-strings =
      (vk.checkConfig {
        protected-mode = "yes";
        daemonize = "no";
      }).errors == [ ];

    bool-invalid = hasError "expected a boolean" (vk.checkConfig { protected-mode = "true"; });

    # --- Integer bounds -----------------------------------------------------
    port-bounds-low = hasError "between 0 and 65535" (vk.checkConfig { port = -1; });
    port-bounds-high = hasError "between 0 and 65535" (vk.checkConfig { port = 65536; });
    databases-min = hasError "between 1 and" (vk.checkConfig { databases = 0; });
    maxmemory-samples-bounds = hasError "between 1 and 64" (
      vk.checkConfig { maxmemory-samples = 100; }
    );
    octal-valid = (vk.checkConfig { unixsocketperm = "0770"; }).errors == [ ];
    octal-invalid-digit = hasError "octal" (vk.checkConfig { unixsocketperm = "888"; });
    octal-out-of-range = hasError "between 0 and 511" (vk.checkConfig { unixsocketperm = "1000"; });

    # --- Memory sizes & units -----------------------------------------------
    memory-units-valid =
      (vk.checkConfig {
        maxmemory = "2gb";
        repl-backlog-size = "10mb";
        auto-aof-rewrite-min-size = "64m";
        hash-max-listpack-value = "64b";
        stream-node-max-bytes = "4kb";
        hll-sparse-max-bytes = "3k";
        cluster-link-sendbuf-limit = "0";
      }).errors == [ ];

    memory-unit-case-insensitive =
      (vk.checkConfig {
        maxmemory = "256MB";
        repl-backlog-size = "1GB";
      }).errors == [ ];

    memory-invalid-unit = hasError "invalid memory unit `tb`" (vk.checkConfig { maxmemory = "1tb"; });
    memory-invalid-mib = hasError "invalid memory unit `MiB`" (
      vk.checkConfig { maxmemory = "256MiB"; }
    );
    memory-negative = hasError "expected a non-negative memory size" (
      vk.checkConfig { maxmemory = "-10mb"; }
    );
    memory-min-bound = hasError "at least 1048576" (vk.checkConfig { proto-max-bulk-len = "512kb"; });

    signed-memory-valid =
      (vk.checkConfig {
        commandlog-request-larger-than = -1;
        commandlog-reply-larger-than = "2mb";
      }).errors == [ ];

    memory-or-percent-valid =
      (vk.checkConfig {
        maxmemory-clients = "5%";
        maxmemory-scripts = "128mb";
      }).errors == [ ];

    memory-or-percent-invalid = hasError "between 0% and 100%" (
      vk.checkConfig { maxmemory-clients = "150%"; }
    );

    # --- Enums --------------------------------------------------------------
    enum-valid =
      (vk.checkConfig {
        maxmemory = "128mb";
        maxmemory-policy = "volatile-ttl";
        loglevel = "warning";
        supervised = "auto";
        appendonly = true;
        appendfsync = "always";
        rdbcompression = "lz4";
        shutdown-on-sigint = [
          "save"
          "now"
        ];
      }).errors == [ ];

    enum-invalid-suggestion = hasError "did you mean `allkeys-lru`" (
      vk.checkConfig {
        maxmemory = "128mb";
        maxmemory-policy = "allkeys-lur";
      }
    );

    enum-multi-invalid = hasError "invalid value `bogus`" (
      vk.checkConfig { shutdown-on-sigterm = "save bogus"; }
    );

    # --- Multi-valued & special directives ----------------------------------
    save-list-and-pairs =
      let
        r1 = vk.checkConfig {
          save = [
            "900 1"
            "300 10"
          ];
        };
        r2 = vk.checkConfig {
          save = [
            [
              900
              1
            ]
            [
              60
              10000
            ]
          ];
        };
        r3 = vk.checkConfig { save = [ ]; };
      in
      r1.errors == [ ]
      && r2.errors == [ ]
      && r3.errors == [ ]
      && lib.hasInfix "save 900 1\nsave 300 10\n" r1.text
      && lib.hasInfix "save 900 1\nsave 60 10000\n" r2.text
      && lib.hasInfix "save \"\"\n" r3.text
      && r3.nixosSettings.save == ''""'';

    save-invalid-odd = hasError "pairs" (vk.checkConfig { save = "900"; });
    save-invalid-zero-seconds = hasError "must be an integer >= 1" (vk.checkConfig { save = "0 1"; });

    replicaof-valid =
      (vk.checkConfig { replicaof = "10.0.0.5 6379"; }).errors == [ ]
      && (vk.checkConfig { replicaof = "no one"; }).errors == [ ];

    replicaof-invalid-port = hasError "invalid primary port" (
      vk.checkConfig { replicaof = "10.0.0.5 70000"; }
    );

    obuf-valid =
      (vk.checkConfig {
        client-output-buffer-limit = [
          "normal 0 0 0"
          "replica 256mb 64mb 60"
          "pubsub 32mb 8mb 60"
        ];
      }).errors == [ ];

    obuf-invalid-class = hasError "invalid client class `master`" (
      vk.checkConfig { client-output-buffer-limit = "master 0 0 0"; }
    );

    obuf-slave-warns = hasWarning "deprecated" (
      vk.checkConfig { client-output-buffer-limit = "slave 256mb 64mb 60"; }
    );

    oom-score-valid =
      (vk.checkConfig {
        oom-score-adj-values = [
          0
          200
          800
        ];
      }).errors == [ ];
    oom-score-invalid-count = hasError "exactly 3 integers" (
      vk.checkConfig { oom-score-adj-values = "0 200"; }
    );

    notify-keyspace-valid = (vk.checkConfig { notify-keyspace-events = "Ex"; }).errors == [ ];
    notify-keyspace-invalid = hasError "invalid event class character `Q`" (
      vk.checkConfig { notify-keyspace-events = "EQ"; }
    );

    percentiles-valid =
      (vk.checkConfig {
        latency-tracking-info-percentiles = [
          50
          99
          99.9
        ];
      }).errors == [ ];
    percentiles-invalid = hasError "between 0.0 and 100.0" (
      vk.checkConfig { latency-tracking-info-percentiles = "50 101"; }
    );

    rename-command-valid =
      (vk.checkConfig {
        rename-command = [
          ''FLUSHALL ""''
          ''FLUSHDB ""''
        ];
      }).errors == [ ];
    rename-command-invalid = hasError "expected `<command> <new-name>`" (
      vk.checkConfig { rename-command = "FLUSHALL"; }
    );

    # --- Cross-checks & warnings --------------------------------------------
    warn-protected-mode-exposed = hasWarning "security warning" (
      vk.checkConfig {
        protected-mode = false;
        bind = "0.0.0.0";
      }
    );

    no-warn-protected-mode-with-requirepass =
      !(hasWarning "security warning" (
        vk.checkConfig {
          protected-mode = false;
          bind = "0.0.0.0";
          requirepass = "s3cr3t";
        }
      ));

    no-warn-protected-mode-with-aclfile =
      !(hasWarning "security warning" (
        vk.checkConfig {
          protected-mode = false;
          bind = "0.0.0.0";
          aclfile = "/etc/valkey/users.acl";
        }
      ));

    no-warn-protected-mode-loopback =
      !(hasWarning "security warning" (
        vk.checkConfig {
          protected-mode = false;
          bind = [
            "127.0.0.1"
            "-::1"
          ];
        }
      ));

    err-tls-port-without-certs =
      let
        r = vk.checkConfig { tls-port = 6380; };
      in
      hasError "tls-cert-file" r && hasError "tls-key-file" r;

    tls-port-with-certs-ok =
      (vk.checkConfig {
        tls-port = 6380;
        tls-cert-file = "/etc/valkey/server.crt";
        tls-key-file = "/etc/valkey/server.key";
      }).errors == [ ];

    warn-maxmemory-policy-without-maxmemory = hasWarning "without `maxmemory` > 0" (
      vk.checkConfig { maxmemory-policy = "allkeys-lru"; }
    );

    no-warn-maxmemory-policy-with-maxmemory =
      !(hasWarning "without `maxmemory` > 0" (
        vk.checkConfig {
          maxmemory = "256mb";
          maxmemory-policy = "allkeys-lru";
        }
      ));

    warn-appendfsync-without-appendonly = hasWarning "while `appendonly` is disabled" (
      vk.checkConfig {
        appendonly = false;
        appendfsync = "always";
      }
    );

    no-warn-appendfsync-with-appendonly =
      !(hasWarning "while `appendonly` is disabled" (
        vk.checkConfig {
          appendonly = true;
          appendfsync = "always";
        }
      ));

    warn-deprecated-slave-aliases =
      let
        r1 = vk.checkConfig { slaveof = "10.0.0.1 6379"; };
        r2 = vk.checkConfig { slave-read-only = true; };
        r3 = vk.checkConfig { min-slaves-to-write = 1; };
      in
      r1.errors == [ ]
      && hasWarning "use `replicaof`" r1
      && lib.hasInfix "replicaof 10.0.0.1 6379\n" r1.text
      && r2.errors == [ ]
      && hasWarning "use `replica-read-only`" r2
      && r3.errors == [ ]
      && hasWarning "use `min-replicas-to-write`" r3;

    warn-deprecated-noop =
      let
        r = vk.checkConfig { dynamic-hz = "yes"; };
      in
      r.errors == [ ] && hasWarning "deprecated no-op directive" r;

    # --- Module system & examples -------------------------------------------
    examples-clean =
      (vk.checkConfig (import ../examples/cache.nix)).errors == [ ]
      && (vk.checkConfig (import ../examples/cache.nix)).warnings == [ ]
      && (vk.checkConfig (import ../examples/persistent.nix)).errors == [ ]
      && (vk.checkConfig (import ../examples/persistent.nix)).warnings == [ ];

    eval-config-module =
      let
        ev = vk.evalConfig {
          modules = [
            {
              settings = {
                port = 6380;
                maxmemory = "128mb";
                maxmemory-policy = "allkeys-lru";
              };
            }
          ];
        };
      in
      lib.hasInfix "port 6380\n" ev.text && ev.nixosSettings.port == 6380;

    eval-config-assertion-fails =
      let
        ev = lib.evalModules {
          modules = [
            vk.module
            {
              settings.port = 6379;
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
      ev.config.problems.assertions == [ "custom assertion failed" ];

    nixos-module-forwards-settings =
      let
        ev = lib.evalModules {
          specialArgs = { inherit pkgs; };
          modules = [
            ../nixos/module.nix
            {
              options.services.redis.servers = lib.mkOption {
                type = lib.types.attrsOf (
                  lib.types.submodule {
                    options = {
                      appendOnly = lib.mkOption {
                        type = lib.types.bool;
                        default = false;
                      };
                      settings = lib.mkOption {
                        type = lib.types.attrsOf lib.types.anything;
                        default = { };
                      };
                    };
                    config.settings = {
                      slowlog-max-len = 128;
                      slowlog-log-slower-than = 10000;
                    };
                  }
                );
                default = { };
              };
            }
            {
              typed.valkey.servers."" = {
                settings = {
                  port = 6380;
                  appendonly = true;
                  slowlog-max-len = 256;
                  slowlog-log-slower-than = 5000;
                };
              };
            }
          ];
        };
        srv = ev.config.services.redis.servers."";
      in
      srv.appendOnly == true
      && srv.settings.port == 6380
      && srv.settings.commandlog-slow-execution-max-len == 256
      && srv.settings.slowlog-max-len == 256
      && srv.settings.commandlog-execution-slower-than == 5000
      && srv.settings.slowlog-log-slower-than == 5000;
  };

  failed = lib.filter (name: !tests.${name}) (builtins.attrNames tests);
in
failed
