# Differential test cases comparing typed-nginx.nix verdicts against real `nginx -t`.
{ lib }:
let
  ngx = (import ../lib { inherit lib; }).forVersion "1.30";

  # Render raw nginx.conf even when our validator rejects it, so we can feed
  # the exact same directive to `nginx -t` and verify agreement.
  mkCase =
    name: cfg: rawText:
    let
      checked = ngx.checkConfig cfg;
    in
    {
      inherit name;
      text = if rawText != null then rawText else checked.text;
      ourValid = checked.errors == [ ];
      ourErrors = checked.errors;
    };

  wrapHttp = body: ''
    events {
    }
    http {
      ${body}
    }
  '';

  wrapServer = body: ''
    events {
    }
    http {
      server {
        ${body}
      }
    }
  '';
in
[
  # --- Valid cases ----------------------------------------------------------
  (mkCase "valid-minimal" {
    events.worker_connections = 1024;
    http.sendfile = true;
    servers = [
      {
        listen = "8080";
        server_name = "localhost";
        locations."/".return = ''200 "ok"'';
      }
    ];
  } null)

  (mkCase "valid-reverse-proxy" (import ../examples/reverse-proxy.nix) null)

  (mkCase "valid-sizes-and-times" {
    http = {
      client_max_body_size = "10m";
      client_body_buffer_size = "16k";
      client_body_timeout = "30s";
      keepalive_timeout = "65s 20s";
      send_timeout = "1m";
      gzip = true;
      gzip_comp_level = 6;
    };
  } null)

  (mkCase "valid-stream" {
    stream = {
      upstreams.tcp_backend = {
        servers = [ "127.0.0.1:9000" ];
      };
      servers = [
        {
          listen = "19000";
          proxy_pass = "tcp_backend";
          proxy_timeout = "10s";
        }
      ];
    };
  } null)

  (mkCase "valid-ssl-reject-handshake" {
    servers = [
      {
        listen = "8443 ssl default_server";
        ssl_reject_handshake = true;
      }
    ];
  } null)

  # --- Invalid cases (both typed-nginx.nix and nginx -t must reject) --------
  (mkCase "invalid-unknown-directive" {
    http.not_a_real_nginx_directive = "on";
  } (wrapHttp "not_a_real_nginx_directive on;"))

  (mkCase "invalid-context-worker-processes-in-server" {
    servers = [
      {
        listen = "8080";
        worker_processes = "auto";
      }
    ];
  } (wrapServer "listen 8080;\n    worker_processes auto;"))

  (mkCase "invalid-context-proxy-pass-in-http" {
    http.proxy_pass = "http://127.0.0.1:8080";
  } (wrapHttp "proxy_pass http://127.0.0.1:8080;"))

  (mkCase "invalid-flag-value" {
    http.sendfile = "yes";
  } (wrapHttp "sendfile yes;"))

  (mkCase "invalid-size-unit" {
    http.client_max_body_size = "10mb";
  } (wrapHttp "client_max_body_size 10mb;"))

  (mkCase "invalid-time-unit" {
    http.keepalive_timeout = "60sec";
  } (wrapHttp "keepalive_timeout 60sec;"))

  (mkCase "invalid-arity-too-many-args" {
    http.client_max_body_size = "10m 20m";
  } (wrapHttp "client_max_body_size 10m 20m;"))

  (mkCase "invalid-listen-port-out-of-range" {
    servers = [ { listen = "70000"; } ];
  } (wrapServer "listen 70000;"))

  (mkCase "invalid-listen-unknown-param" {
    servers = [ { listen = "8080 bogus_flag"; } ];
  } (wrapServer "listen 8080 bogus_flag;"))

  (mkCase "invalid-ssl-protocol" {
    http.ssl_protocols = "TLSv9.9";
  } (wrapHttp "ssl_protocols TLSv9.9;"))

  (mkCase "invalid-gzip-comp-level" {
    http.gzip_comp_level = 12;
  } (wrapHttp "gzip_comp_level 12;"))

  (mkCase "invalid-duplicate-default-server"
    {
      servers = [
        {
          listen = "8080 default_server";
          server_name = "a.local";
        }
        {
          listen = "8080 default_server";
          server_name = "b.local";
        }
      ];
    }
    ''
      events {
      }
      http {
        server {
          listen 8080 default_server;
          server_name a.local;
        }
        server {
          listen 8080 default_server;
          server_name b.local;
        }
      }
    ''
  )
]
