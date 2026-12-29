# Hardened reverse proxy nginx.conf example with upstream and stream blocks.
{
  main = {
    worker_processes = "auto";
  };

  events = {
    worker_connections = 2048;
    multi_accept = true;
  };

  http = {
    sendfile = true;
    tcp_nopush = true;
    server_tokens = false;
    keepalive_timeout = "65s";
    client_max_body_size = "25m";
    gzip = true;
    gzip_comp_level = 5;
    ssl_protocols = "TLSv1.2 TLSv1.3";
  };

  upstreams.app_backend = {
    servers = [
      "127.0.0.1:8080 weight=5"
      "127.0.0.1:8081 backup"
    ];
    directives = {
      least_conn = true;
      keepalive = 16;
    };
  };

  servers = [
    {
      listen = [
        "8080 default_server"
        "[::]:8080 default_server"
      ];
      server_name = "app.example.com";
      add_header = [
        "X-Content-Type-Options nosniff always"
        "X-Frame-Options DENY always"
      ];
      locations = {
        "/" = {
          proxy_pass = "http://app_backend";
          proxy_http_version = "1.1";
          proxy_read_timeout = "60s";
          proxy_set_header = {
            Host = "$host";
            X-Real-IP = "$remote_addr";
            X-Forwarded-For = "$proxy_add_x_forwarded_for";
            X-Forwarded-Proto = "$scheme";
          };
        };
        "/healthz" = {
          access_log = "off";
          return = ''200 "ok"'';
        };
      };
    }
  ];

  stream = {
    upstreams.pg_pool = {
      servers = [ "127.0.0.1:5432" ];
    };
    servers = [
      {
        listen = "15432";
        proxy_pass = "pg_pool";
        proxy_connect_timeout = "5s";
        proxy_timeout = "60s";
      }
    ];
  };
}
