# In-memory LRU cache Valkey configuration (no disk persistence).
{
  bind = [
    "127.0.0.1"
    "-::1"
  ];
  port = 6379;
  protected-mode = true;
  databases = 16;
  maxclients = 10000;
  maxmemory = "512mb";
  maxmemory-policy = "allkeys-lru";
  maxmemory-samples = 5;
  save = [ ];
  appendonly = false;
  loglevel = "notice";
  supervised = "systemd";
  tcp-keepalive = 300;
  lazyfree-lazy-eviction = true;
  lazyfree-lazy-expire = true;
  lazyfree-lazy-server-del = true;
}
