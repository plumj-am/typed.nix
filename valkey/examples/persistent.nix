# Durable Valkey configuration with RDB snapshots, AOF, and client buffer limits.
{
  bind = [
    "127.0.0.1"
    "-::1"
  ];
  port = 6379;
  protected-mode = true;
  databases = 16;
  maxmemory = "2gb";
  maxmemory-policy = "volatile-lfu";
  save = [
    "3600 1"
    "300 100"
    "60 10000"
  ];
  rdbcompression = "yes";
  rdbchecksum = true;
  appendonly = true;
  appendfsync = "everysec";
  aof-use-rdb-preamble = true;
  auto-aof-rewrite-percentage = 100;
  auto-aof-rewrite-min-size = "64mb";
  client-output-buffer-limit = [
    "normal 0 0 0"
    "replica 256mb 64mb 60"
    "pubsub 32mb 8mb 60"
  ];
  commandlog-execution-slower-than = 10000;
  commandlog-slow-execution-max-len = 128;
  loglevel = "notice";
  supervised = "systemd";
}
