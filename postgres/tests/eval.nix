# Pure Nix evaluation tests for typed-postgres.nix.
# Returns a list of failed test names; empty list means all tests passed.
{ lib, pkgs }:
let
  pg = import ../lib { inherit lib; };
  pg14 = pg.forVersion "14";
  pg15 = pg.forVersion "15";
  pg16 = pg.forVersion "16";
  pg17 = pg.forVersion "17";
  pg18 = pg.forVersion "18";

  hasError = substr: res: lib.any (e: lib.hasInfix substr e) res.errors;
  hasWarning = substr: res: lib.any (w: lib.hasInfix substr w) res.warnings;

  tests = {
    # --- Schema completeness across all shipped versions --------------------
    schema-versions =
      pg.supportedVersions == [
        "14"
        "15"
        "16"
        "17"
        "18"
      ];
    schema-missing-14 = pg14.schema.missing == [ ];
    schema-missing-15 = pg15.schema.missing == [ ];
    schema-missing-16 = pg16.schema.missing == [ ];
    schema-missing-17 = pg17.schema.missing == [ ];
    schema-missing-18 = pg18.schema.missing == [ ];

    # --- forPostgres version resolution -------------------------------------
    for-postgres-17 = (pg.forPostgres pkgs.postgresql_17).version == "17";
    for-postgres-18 = (pg.forPostgres { version = "18.7"; }).version == "18";
    for-postgres-16 = (pg.forPostgres { version = "16.16"; }).version == "16";
    for-postgres-15 = (pg.forPostgres { version = "15.20"; }).version == "15";
    for-postgres-14 = (pg.forPostgres { version = "14.15"; }).version == "14";
    for-postgres-future-clamps = (pg.forPostgres { version = "19.0"; }).version == "18";

    # --- Basic GUC types and rendering --------------------------------------
    basic-valid =
      let
        r = pg17.checkConfig {
          port = 5432;
          max_connections = 100;
          shared_buffers = "256MB";
          work_mem = "16MB";
          random_page_cost = 1.1;
          ssl = true;
          jit = false;
          wal_level = "replica";
          listen_addresses = [
            "localhost"
            "::1"
          ];
          shared_preload_libraries = [
            "pg_stat_statements"
            "auto_explain"
          ];
        };
      in
      r.errors == [ ]
      && r.warnings == [ ]
      && lib.hasInfix "port = 5432\n" r.confText
      && lib.hasInfix "ssl = on\n" r.confText
      && lib.hasInfix "jit = off\n" r.confText
      && lib.hasInfix "shared_buffers = '256MB'\n" r.confText
      && lib.hasInfix "listen_addresses = 'localhost,::1'\n" r.confText
      && lib.hasInfix "shared_preload_libraries = 'pg_stat_statements,auto_explain'\n" r.confText;

    # --- Case-insensitivity & duplicate detection ---------------------------
    case-insensitive-canonical =
      let
        r = pg17.checkConfig {
          Shared_Buffers = "128MB";
          PORT = 5433;
        };
      in
      r.errors == [ ]
      && lib.hasInfix "port = 5433\n" r.confText
      && lib.hasInfix "shared_buffers = '128MB'\n" r.confText;

    case-insensitive-duplicate =
      let
        r = pg17.checkConfig {
          port = 5432;
          Port = 5433;
        };
      in
      hasError "duplicates" r;

    # --- Single-line smuggling & quoting ------------------------------------
    newline-smuggling-settings = hasError "contains a newline" (
      pg17.checkConfig {
        log_line_prefix = "%m\nport = 9999";
      }
    );

    cr-smuggling-settings = hasError "contains a carriage return" (
      pg17.checkConfig {
        log_line_prefix = "%m\rport = 9999";
      }
    );

    single-quote-escaping =
      let
        r = pg17.checkConfig {
          application_name = "jam's db";
        };
      in
      r.errors == [ ] && lib.hasInfix "application_name = 'jam''s db'\n" r.confText;

    # --- Memory units & bounds ----------------------------------------------
    memory-invalid-M = hasError "invalid memory unit `M`" (
      pg17.checkConfig { shared_buffers = "10M"; }
    );
    memory-invalid-KiB = hasError "invalid memory unit `KiB`" (
      pg17.checkConfig { work_mem = "64KiB"; }
    );
    memory-invalid-lowercase-mb = hasError "invalid memory unit `mb`" (
      pg17.checkConfig { shared_buffers = "128mb"; }
    );
    memory-below-min = hasError "below minimum" (pg17.checkConfig { shared_buffers = "64kB"; });
    memory-fractional-gb =
      (pg17.checkConfig {
        shared_buffers = "1.5GB";
      }).errors == [ ];
    memory-wal-buffers-auto =
      (pg17.checkConfig {
        wal_buffers = -1;
      }).errors == [ ];

    # --- Time units & bounds ------------------------------------------------
    time-valid-units =
      (pg17.checkConfig {
        statement_timeout = "30s";
        idle_in_transaction_session_timeout = "5min";
        log_min_duration_statement = "250ms";
        checkpoint_timeout = "15min";
        wal_summary_keep_time = "7d";
        vacuum_cost_delay = "2.5ms";
      }).errors == [ ];

    time-invalid-m = hasError "invalid time unit `m`" (pg17.checkConfig { statement_timeout = "5m"; });
    time-invalid-sec = hasError "invalid time unit `sec`" (
      pg17.checkConfig { statement_timeout = "10sec"; }
    );
    time-below-min = hasError "below minimum" (pg17.checkConfig { checkpoint_timeout = "5s"; });

    # --- Int / real / bool / enum / internal --------------------------------
    int-out-of-range = hasError "exceeds maximum" (pg17.checkConfig { port = 70000; });
    int-below-min = hasError "below minimum" (pg17.checkConfig { port = 0; });
    real-out-of-range = hasError "exceeds maximum" (
      pg17.checkConfig { checkpoint_completion_target = 1.5; }
    );
    bool-invalid = hasError "expected a boolean" (pg17.checkConfig { ssl = "maybe"; });
    enum-valid-case-insensitive = (pg17.checkConfig { wal_level = "LOGICAL"; }).errors == [ ];
    enum-invalid-did-you-mean = hasError "did you mean `replica`" (
      pg17.checkConfig { wal_level = "replika"; }
    );
    unknown-param-did-you-mean = hasError "did you mean `shared_buffers`" (
      pg17.checkConfig { shared_bufer = "128MB"; }
    );
    internal-param-rejected = hasError "context is `internal`" (
      pg17.checkConfig { block_size = 8192; }
    );

    # --- Special string GUCs ------------------------------------------------
    listen-addresses-valid =
      (pg17.checkConfig {
        listen_addresses = "::,plum.example.ts.net,127.0.0.1";
      }).errors == [ ];
    listen-addresses-invalid = hasError "invalid listen address" (
      pg17.checkConfig {
        listen_addresses = "127.0.0.1,not a host!";
      }
    );
    log-destination-invalid = hasError "invalid log destination" (
      pg17.checkConfig {
        log_destination = "stderr,boguslog";
      }
    );

    # --- Version deltas (14..18) --------------------------------------------
    pg18-io-method-ok = (pg18.checkConfig { io_method = "io_uring"; }).errors == [ ];
    pg17-io-method-needs-18 = hasError "needs PostgreSQL 18 or later" (
      pg17.checkConfig { io_method = "worker"; }
    );
    pg17-summarize-wal-ok =
      (pg17.checkConfig {
        summarize_wal = true;
        allow_alter_system = false;
      }).errors == [ ];
    pg16-summarize-wal-needs-17 = hasError "needs PostgreSQL 17 or later" (
      pg16.checkConfig { summarize_wal = true; }
    );
    pg16-scram-iterations-ok =
      (pg16.checkConfig {
        scram_iterations = 4096;
        reserved_connections = 3;
      }).errors == [ ];
    pg15-scram-iterations-needs-16 = hasError "needs PostgreSQL 16 or later" (
      pg15.checkConfig { scram_iterations = 4096; }
    );
    pg15-promote-trigger-ok =
      (pg15.checkConfig {
        promote_trigger_file = "/tmp/promote";
      }).errors == [ ];
    pg16-promote-trigger-removed = hasError "was removed in PostgreSQL 16" (
      pg16.checkConfig { promote_trigger_file = "/tmp/promote"; }
    );
    pg15-startup-progress-ok =
      (pg15.checkConfig {
        log_startup_progress_interval = "10s";
      }).errors == [ ];
    pg14-startup-progress-needs-15 = hasError "needs PostgreSQL 15 or later" (
      pg14.checkConfig { log_startup_progress_interval = "10s"; }
    );
    pg14-stats-temp-dir-ok =
      (pg14.checkConfig {
        stats_temp_directory = "pg_stat_tmp";
      }).errors == [ ];
    pg15-stats-temp-dir-removed = hasError "was removed in PostgreSQL 15" (
      pg15.checkConfig { stats_temp_directory = "pg_stat_tmp"; }
    );

    # --- pg_hba.conf validation & semantic checks ---------------------------
    hba-local-with-address-rejected = hasError "`address` is not allowed on `local`" (
      pg17.checkConfig {
        hba = [
          {
            type = "local";
            database = "all";
            user = "all";
            address = "127.0.0.1/32";
            method = "peer";
          }
        ];
      }
    );

    hba-host-missing-address-rejected = hasError "missing required attribute `address`" (
      pg17.checkConfig {
        hba = [
          {
            type = "host";
            database = "all";
            user = "all";
            method = "scram-sha-256";
          }
        ];
      }
    );

    hba-peer-on-host-rejected = hasError "`peer` authentication is only valid for `local`" (
      pg17.checkConfig {
        hba = [
          {
            type = "host";
            database = "all";
            user = "all";
            address = "127.0.0.1/32";
            method = "peer";
          }
        ];
      }
    );

    hba-cert-on-hostnossl-rejected = hasError "`cert` authentication is only valid for `hostssl`" (
      pg17.checkConfig {
        hba = [
          {
            type = "hostnossl";
            database = "all";
            user = "all";
            address = "10.0.0.0/8";
            method = "cert";
          }
        ];
      }
    );

    hba-md5-warns = hasWarning "`md5` authentication is deprecated" (
      pg17.checkConfig {
        hba = [
          {
            type = "host";
            database = "all";
            user = "all";
            address = "::/0";
            method = "md5";
          }
        ];
      }
    );

    hba-trust-non-loopback-warns = hasWarning "`trust` authentication on non-loopback" (
      pg17.checkConfig {
        hba = [
          {
            type = "host";
            database = "all";
            user = "all";
            address = "10.0.0.0/8";
            method = "trust";
          }
        ];
      }
    );

    hba-trust-loopback-no-warn =
      let
        r = pg17.checkConfig {
          hba = [
            {
              type = "host";
              database = "all";
              user = "all";
              address = "127.0.0.1/32";
              method = "trust";
            }
          ];
        };
      in
      r.errors == [ ] && r.warnings == [ ];

    hba-shadowing-v4 = hasWarning "shadowed by earlier catch-all rule #1" (
      pg17.checkConfig {
        hba = [
          {
            type = "host";
            database = "all";
            user = "all";
            address = "0.0.0.0/0";
            method = "scram-sha-256";
          }
          {
            type = "host";
            database = "app";
            user = "alice";
            address = "10.0.0.5/32";
            method = "reject";
          }
        ];
      }
    );

    hba-shadowing-v6 = hasWarning "shadowed by earlier catch-all rule #1" (
      pg17.checkConfig {
        hba = [
          {
            type = "host";
            database = "all";
            user = "all";
            address = "::/0";
            method = "scram-sha-256";
          }
          {
            type = "host";
            database = "app";
            user = "bob";
            address = "2001:db8::1/128";
            method = "reject";
          }
        ];
      }
    );

    hba-v4-does-not-shadow-v6 =
      let
        r = pg17.checkConfig {
          hba = [
            {
              type = "host";
              database = "all";
              user = "all";
              address = "0.0.0.0/0";
              method = "scram-sha-256";
            }
            {
              type = "host";
              database = "all";
              user = "all";
              address = "::/0";
              method = "scram-sha-256";
            }
          ];
        };
      in
      r.errors == [ ] && r.warnings == [ ];

    # --- Whole-config checks ------------------------------------------------
    whole-wal-size-warning = hasWarning "smaller than min_wal_size" (
      pg17.checkConfig {
        min_wal_size = "2GB";
        max_wal_size = "1GB";
      }
    );

    whole-work-mem-warning = hasWarning "exceeds shared_buffers" (
      pg17.checkConfig {
        shared_buffers = "128MB";
        work_mem = "256MB";
      }
    );

    whole-ssl-empty-cert-error = hasError "ssl_cert_file" (
      pg17.checkConfig {
        ssl = true;
        ssl_cert_file = "";
      }
    );

    # --- User's real ~/nixos/modules/postgres.nix shape ---------------------
    real-nixos-postgres-shape =
      let
        r = pg17.checkConfig {
          settings.listen_addresses = "::,plum.example.ts.net";
          hba = [
            {
              type = "local";
              database = "all";
              user = "all";
              method = "peer";
            }
            {
              type = "host";
              database = "all";
              user = "all";
              address = "::/0";
              method = "md5";
            }
          ];
        };
      in
      r.errors == [ ]
      && hasWarning "`md5` authentication is deprecated" r
      && lib.hasInfix "local all all peer\n" r.hbaText
      && lib.hasInfix "host all all ::/0 md5\n" r.hbaText;

    # --- Module system & file location tracking -----------------------------
    module-eval-ok =
      let
        e = pg17.evalConfig {
          modules = [
            {
              settings.max_connections = 150;
              hba = [
                {
                  type = "local";
                  database = "all";
                  user = "all";
                  method = "peer";
                }
              ];
            }
          ];
        };
      in
      lib.hasInfix "max_connections = 150\n" e.confText && lib.hasInfix "local all all peer\n" e.hbaText;

    module-file-location-tracking =
      let
        eval = lib.evalModules {
          modules = [
            pg17.module
            {
              _file = "/fake/db.nix";
              settings.port = 99999;
            }
          ];
        };
      in
      lib.length eval.config.problems.errors == 1
      && (lib.head eval.config.problems.errors).files == [ "/fake/db.nix" ];

    # --- NixOS module namespace (`typed.postgres`) --------------------------
    nixos-module-typed-postgres =
      let
        stubServicesPostgresql = {
          options.services.postgresql = {
            package = lib.mkOption {
              type = lib.types.raw;
              default = pkgs.postgresql_17;
            };
            settings = lib.mkOption {
              type = lib.types.attrsOf lib.types.anything;
              default = { };
            };
            authentication = lib.mkOption {
              type = lib.types.lines;
              default = "";
            };
          };
        };
        eval = lib.evalModules {
          specialArgs = { inherit pkgs; };
          modules = [
            stubServicesPostgresql
            ../nixos/module.nix
            {
              typed.postgres = {
                settings = {
                  shared_buffers = "256MB";
                  max_connections = 200;
                };
                hba = [
                  {
                    type = "local";
                    database = "all";
                    user = "all";
                    method = "peer";
                  }
                ];
              };
            }
          ];
        };
      in
      eval.config.services.postgresql.settings.shared_buffers == "256MB"
      && eval.config.services.postgresql.settings.max_connections == 200
      && lib.hasInfix "local all all peer\n" eval.config.services.postgresql.authentication;
  };
in
lib.attrNames (lib.filterAttrs (_: ok: !ok) tests)
