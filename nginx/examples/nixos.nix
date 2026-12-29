# Example NixOS configuration using `typed.nginx`.
{
  services.nginx.enable = true;

  typed.nginx = {
    http = {
      server_tokens = false;
      client_max_body_size = "50m";
      keepalive_timeout = "65s";
      ssl_protocols = "TLSv1.2 TLSv1.3";
    };

    upstreams.api = {
      servers = {
        "127.0.0.1:3000" = {
          weight = 5;
        };
        "127.0.0.1:3001" = {
          backup = true;
        };
      };
      directives = {
        least_conn = true;
        keepalive = 16;
      };
    };

    virtualHosts."api.example.com" = {
      directives = {
        add_header = [
          "X-Content-Type-Options nosniff always"
          "X-Frame-Options DENY always"
        ];
      };
      locations."/" = {
        proxy_pass = "http://api";
        proxy_http_version = "1.1";
        proxy_read_timeout = "60s";
        proxy_set_header = {
          Host = "$host";
          X-Real-IP = "$remote_addr";
        };
      };
    };
  };
}
