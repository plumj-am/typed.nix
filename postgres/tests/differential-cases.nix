# Differential test cases: evaluated by typed-postgres.nix (v17) and compared
# against real PostgreSQL 17 (`postgres -D ... -C config_file` and
# `pg_hba_file_rules`).
{ lib }:
let
  pg17 = (import ../lib { inherit lib; }).forVersion "17";

  mkConfCase =
    name: cfg: rawText:
    let
      res = pg17.checkConfig cfg;
    in
    {
      inherit name;
      kind = "conf";
      text = if rawText != null then rawText else res.confText;
      ourValid = res.errors == [ ];
      ourErrors = res.errors;
    };

  mkHbaCase =
    name: rules: rawText:
    let
      res = pg17.checkConfig { hba = rules; };
    in
    {
      inherit name;
      kind = "hba";
      text = if rawText != null then rawText else res.hbaText;
      ourValid = res.errors == [ ];
      ourErrors = res.errors;
    };

  validConf = name: cfg: mkConfCase name cfg null;
  invalidConf =
    name: cfg: rawText:
    mkConfCase name cfg rawText;

  validHba = name: rules: mkHbaCase name rules null;
  invalidHba =
    name: rules: rawText:
    mkHbaCase name rules rawText;
in
[
  # --- Valid postgresql.conf cases ------------------------------------------
  (validConf "example-production" (import ../examples/production.nix))

  (validConf "memory-units" {
    shared_buffers = "128MB";
    work_mem = "4096kB";
    maintenance_work_mem = "1.5GB";
    wal_buffers = -1;
    temp_buffers = "8192kB";
    effective_cache_size = "4GB";
  })

  (validConf "time-units" {
    statement_timeout = "30s";
    lock_timeout = "500ms";
    idle_in_transaction_session_timeout = "10min";
    checkpoint_timeout = "1h";
    wal_summary_keep_time = "7d";
    vacuum_cost_delay = "2.5ms";
    autovacuum_vacuum_cost_delay = -1;
  })

  (validConf "enums-and-booleans" {
    wal_level = "logical";
    synchronous_commit = "remote_write";
    log_statement = "ddl";
    ssl = true;
    jit = false;
    summarize_wal = true;
    allow_alter_system = false;
  })

  (validConf "strings-and-quoting" {
    listen_addresses = [
      "*"
    ];
    log_line_prefix = "%m [%p] %q%u@%d ";
    application_name = "jam's app";
    log_destination = "stderr,jsonlog";
    shared_preload_libraries = [
      "pg_stat_statements"
      "auto_explain"
    ];
  })

  # --- Invalid postgresql.conf cases ----------------------------------------
  (invalidConf "unknown-param" { shared_bufer = "128MB"; } "shared_bufer = '128MB'\n")
  (invalidConf "pg18-only-io-method" { io_method = "worker"; } "io_method = 'worker'\n")
  (invalidConf "removed-promote-trigger" {
    promote_trigger_file = "/tmp/p";
  } "promote_trigger_file = '/tmp/p'\n")
  (invalidConf "internal-block-size" { block_size = 8192; } "block_size = 8192\n")
  (invalidConf "bad-memory-unit-M" { shared_buffers = "10M"; } "shared_buffers = '10M'\n")
  (invalidConf "bad-memory-unit-KiB" { work_mem = "64KiB"; } "work_mem = '64KiB'\n")
  (invalidConf "bad-memory-unit-lowercase" { shared_buffers = "128mb"; } "shared_buffers = '128mb'\n")
  (invalidConf "memory-below-min" { shared_buffers = "100kB"; } "shared_buffers = '100kB'\n")
  (invalidConf "bad-time-unit-m" { statement_timeout = "5m"; } "statement_timeout = '5m'\n")
  (invalidConf "time-below-min" { checkpoint_timeout = "5s"; } "checkpoint_timeout = '5s'\n")
  (invalidConf "port-zero" { port = 0; } "port = 0\n")
  (invalidConf "port-too-high" { port = 70000; } "port = 70000\n")
  (invalidConf "bad-bool" { ssl = "maybe"; } "ssl = 'maybe'\n")
  (invalidConf "bad-enum" { wal_level = "turbo"; } "wal_level = 'turbo'\n")
  (invalidConf "real-too-high" {
    checkpoint_completion_target = 1.5;
  } "checkpoint_completion_target = 1.5\n")
  (invalidConf "bad-log-destination" { log_destination = "bogus"; } "log_destination = 'bogus'\n")

  # --- Valid pg_hba.conf cases ----------------------------------------------
  (validHba "hba-production" (import ../examples/production.nix).hba)

  (validHba "hba-nixos-plum-shape" [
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
  ])

  (validHba "hba-multi-db-user-and-options" [
    {
      type = "local";
      database = [
        "app"
        "analytics"
      ];
      user = [
        "alice"
        "bob"
      ];
      method = "peer";
      options.map = "mymap";
    }
    {
      type = "hostssl";
      database = "all";
      user = "all";
      address = "10.0.0.0/8";
      method = "cert";
      options.clientcert = "verify-full";
    }
    {
      type = "host";
      database = "replication";
      user = "repl";
      address = "samehost";
      method = "scram-sha-256";
    }
  ])

  # --- Invalid pg_hba.conf cases --------------------------------------------
  (invalidHba "hba-peer-on-host" [
    {
      type = "host";
      database = "all";
      user = "all";
      address = "127.0.0.1/32";
      method = "peer";
    }
  ] "host all all 127.0.0.1/32 peer\n")

  (validHba "hba-ident-on-local-compat" [
    {
      type = "local";
      database = "all";
      user = "all";
      method = "ident";
    }
  ])

  (invalidHba "hba-cert-on-hostnossl" [
    {
      type = "hostnossl";
      database = "all";
      user = "all";
      address = "10.0.0.0/8";
      method = "cert";
    }
  ] "hostnossl all all 10.0.0.0/8 cert\n")

  (invalidHba "hba-bad-type" [
    {
      type = "tcp";
      database = "all";
      user = "all";
      address = "127.0.0.1/32";
      method = "trust";
    }
  ] "tcp all all 127.0.0.1/32 trust\n")

  (invalidHba "hba-bad-method" [
    {
      type = "host";
      database = "all";
      user = "all";
      address = "127.0.0.1/32";
      method = "magic";
    }
  ] "host all all 127.0.0.1/32 magic\n")

  (invalidHba "hba-local-with-address" [
    {
      type = "local";
      database = "all";
      user = "all";
      address = "127.0.0.1/32";
      method = "peer";
    }
  ] "local all all 127.0.0.1/32 peer\n")

  (invalidHba "hba-host-missing-address" [
    {
      type = "host";
      database = "all";
      user = "all";
      method = "scram-sha-256";
    }
  ] "host all all scram-sha-256\n")
]
