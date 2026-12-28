# Production PostgreSQL 17 configuration example.
{
  settings = {
    listen_addresses = [
      "localhost"
      "::1"
    ];
    port = 5432;
    max_connections = 200;
    shared_buffers = "256MB";
    effective_cache_size = "1GB";
    work_mem = "16MB";
    maintenance_work_mem = "128MB";
    wal_level = "replica";
    min_wal_size = "512MB";
    max_wal_size = "2GB";
    checkpoint_completion_target = 0.9;
    random_page_cost = 1.1;
    effective_io_concurrency = 200;
    log_min_duration_statement = "500ms";
    log_checkpoints = true;
    log_connections = true;
    log_disconnections = true;
    password_encryption = "scram-sha-256";
    summarize_wal = true;
    allow_alter_system = false;
  };

  hba = [
    {
      type = "local";
      database = "all";
      user = "postgres";
      method = "peer";
    }
    {
      type = "local";
      database = "all";
      user = "all";
      method = "scram-sha-256";
    }
    {
      type = "host";
      database = "all";
      user = "all";
      address = "127.0.0.1/32";
      method = "scram-sha-256";
    }
    {
      type = "host";
      database = "all";
      user = "all";
      address = "::1/128";
      method = "scram-sha-256";
    }
    {
      type = "hostssl";
      database = "app";
      user = "appuser";
      address = "10.0.0.0/8";
      method = "scram-sha-256";
    }
  ];
}
