# typed-nginx.nix

Eval-time validation and generation for `nginx.conf` (`1.30`–`1.31`), with build-time verification
against `nginx -t`.

## Features

- Directive existence (with did-you-mean) and context validation (`main`, `events`, `http`,
  `server`, `location`, `upstream`, `if`, `limit_except`, `stream`, `stream_server`,
  `stream_upstream`, `mail`, `mail_server`) extracted from nginx `ngx_command_t` tables.
- Argument arity (`noargs`, `take1`–`take7`, `1more`, `2more`, `flag`) and type checks (`on`/`off`,
  sizes like `10m`, times like `60s`, ports `1`–`65535`, HTTP status codes `100`–`599`, `listen`
  flags, `ssl_protocols`), plus semicolon, brace, and newline smuggling protection.
- Cross-checks and warnings:
   - `listen ... ssl` without `ssl_certificate` / `ssl_certificate_key` (unless
     `ssl_reject_handshake on`).
   - Weak/deprecated TLS protocols (`SSLv2`, `SSLv3`, `TLSv1`, `TLSv1.1`).
   - `server_tokens on` hardening warning.
   - `proxy_pass` referencing an undefined upstream when `upstreams` are declared.
   - Duplicate `default_server` on the same listen address.
- Standalone `nginx.conf` generation (`buildConfig` verified via `nginx -t -c <file> -p <tmpdir>`),
  context-checked fragments (`mkExtraConfig`), and NixOS integration (`typed.nginx`).

## NixOS Usage

```nix
{
  imports = [ inputs.typed.nixosModules.nginx ];

  services.nginx.enable = true;

  typed.nginx = {
    http = {
      server_tokens = false;
      client_max_body_size = "50m";
      ssl_protocols = "TLSv1.2 TLSv1.3";
    };

    upstreams.api = {
      servers."127.0.0.1:3000".weight = 5;
      directives.keepalive = 16;
    };

    virtualHosts."api.example.com" = {
      directives.add_header = [ "X-Content-Type-Options nosniff always" ];
      locations."/" = {
        proxy_pass = "http://api";
        proxy_read_timeout = "60s";
      };
    };
  };
}
```

## Standalone Library

```nix
let
  ngx = inputs.typed.lib.nginx;
in
{
  # Render and validate a context-specific fragment
  extra = ngx.mkExtraConfig {
    context = "location";
    directives = {
      proxy_pass = "http://127.0.0.1:8080";
      proxy_read_timeout = "30s";
    };
  };

  # Build and verify a full nginx.conf with `nginx -t`
  conf = ngx.buildConfig {
    inherit pkgs;
    config = import ./examples/reverse-proxy.nix;
  };
}
```
