# Differential test cases comparing typed-valkey.nix verdicts against real
# `valkey-server`.
{ lib }:
let
  vk = import ../lib { inherit lib; };

  # Build a test case from a config attrset, or raw valkey.conf text.
  mkCase =
    name: cfg:
    let
      r = vk.checkConfig cfg;
      # For cases where our validator rejected a directive, synthesize the raw
      # conf line so `valkey-server` can also be tested against the exact input.
      rawText =
        if r.errors == [ ] then
          r.text
        else
          lib.concatStringsSep "\n" (
            lib.mapAttrsToList (
              k: v:
              if builtins.isBool v then
                "${k} ${if v then "yes" else "no"}"
              else if builtins.isList v then
                lib.concatMapStringsSep "\n" (x: "${k} ${toString x}") v
              else
                "${k} ${toString v}"
            ) cfg
          )
          + "\n";
    in
    {
      inherit name;
      ourValid = r.errors == [ ];
      ourErrors = r.errors;
      text = rawText;
    };
in
[
  # Valid cases
  (mkCase "example-cache" (import ../examples/cache.nix))
  (mkCase "example-persistent" (import ../examples/persistent.nix))
  (mkCase "bool-yes-no" {
    protected-mode = "yes";
    rdbchecksum = "no";
    activerehashing = true;
  })
  (mkCase "memory-units" {
    maxmemory = "256mb";
    repl-backlog-size = "10m";
    auto-aof-rewrite-min-size = "64kb";
    stream-node-max-bytes = "4k";
    hll-sparse-max-bytes = "3000b";
    cluster-link-sendbuf-limit = "1gb";
  })
  (mkCase "memory-or-percent" {
    maxmemory-clients = "5%";
    maxmemory-scripts = "128mb";
  })
  (mkCase "signed-memory" {
    commandlog-request-larger-than = -1;
    commandlog-reply-larger-than = "2mb";
  })
  (mkCase "octal-perm" {
    unixsocketperm = "660";
  })
  (mkCase "enums-all" {
    maxmemory = "128mb";
    maxmemory-policy = "allkeys-lfu";
    loglevel = "verbose";
    supervised = "systemd";
    appendonly = true;
    appendfsync = "always";
    rdbcompression = "yes";
    shutdown-on-sigint = [
      "save"
      "now"
    ];
  })
  (mkCase "save-disabled" {
    save = [ ];
  })
  (mkCase "save-multiple" {
    save = [
      "900 1"
      "300 10"
      "60 10000"
    ];
  })
  (mkCase "replicaof-valid" {
    replicaof = "127.0.0.1 6380";
  })
  (mkCase "replicaof-no-one" {
    replicaof = "no one";
  })
  (mkCase "obuf-limits" {
    client-output-buffer-limit = [
      "normal 0 0 0"
      "replica 256mb 64mb 60"
      "pubsub 32mb 8mb 60"
    ];
  })
  (mkCase "oom-score" {
    oom-score-adj = "relative";
    oom-score-adj-values = [
      0
      200
      800
    ];
  })
  (mkCase "notify-keyspace" {
    notify-keyspace-events = "Ex";
  })
  (mkCase "percentiles" {
    latency-tracking-info-percentiles = [
      50
      99
      99.9
    ];
  })
  (mkCase "rename-command" {
    rename-command = [
      ''FLUSHALL ""''
      ''CONFIG ""''
    ];
  })
  (mkCase "deprecated-slave-alias" {
    slave-read-only = true;
  })
  (mkCase "deprecated-noop" {
    dynamic-hz = "yes";
  })

  # Invalid cases (both typed-valkey and valkey-server must reject)
  (mkCase "unknown-directive" {
    not-a-real-valkey-directive = "123";
  })
  (mkCase "port-out-of-range" {
    port = 70000;
  })
  (mkCase "port-negative" {
    port = -1;
  })
  (mkCase "databases-zero" {
    databases = 0;
  })
  (mkCase "bad-bool" {
    protected-mode = "maybe";
  })
  (mkCase "bad-memory-unit" {
    maxmemory = "256mib";
  })
  (mkCase "bad-memory-negative" {
    maxmemory = "-10mb";
  })
  (mkCase "bad-percent-over-100" {
    maxmemory-clients = "150%";
  })
  (mkCase "bad-octal" {
    unixsocketperm = "999";
  })
  (mkCase "bad-enum-policy" {
    maxmemory = "128mb";
    maxmemory-policy = "random-bogus";
  })
  (mkCase "bad-enum-loglevel" {
    loglevel = "trace";
  })
  (mkCase "bad-save-odd" {
    save = "900";
  })
  (mkCase "bad-save-zero-sec" {
    save = "0 10";
  })
  (mkCase "bad-replicaof-port" {
    replicaof = "127.0.0.1 99999";
  })
  (mkCase "bad-obuf-class" {
    client-output-buffer-limit = "master 0 0 0";
  })
  (mkCase "bad-oom-count" {
    oom-score-adj-values = "0 200";
  })
  (mkCase "bad-keyspace-char" {
    notify-keyspace-events = "EQ";
  })
  (mkCase "bad-percentile" {
    latency-tracking-info-percentiles = "50 150";
  })
  (mkCase "bad-rename-arity" {
    rename-command = "FLUSHALL";
  })
]
