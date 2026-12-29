# Pure Nix evaluation tests for typed-nginx.nix.
{
  lib,
  pkgs ? null,
}:
let
  ngx = import ../lib { inherit lib; };
  ngx130 = ngx.forVersion "1.30";

  errorsOf = cfg: (ngx.checkConfig cfg).errors;
  warningsOf = cfg: (ngx.checkConfig cfg).warnings;
  hasInfix = lib.hasInfix;
  anyInfix = needle: list: lib.any (hasInfix needle) list;

  tests = {
    testSupportedVersionsNonEmpty = {
      expr = ngx.supportedVersions != [ ] && builtins.elem "1.30" ngx.supportedVersions;
      expected = true;
    };

    testSchemaHasCoreDirectives = {
      expr =
        ngx130.schema.directives ? worker_processes
        && ngx130.schema.directives ? worker_connections
        && ngx130.schema.directives ? sendfile
        && ngx130.schema.directives ? listen
        && ngx130.schema.directives ? proxy_pass
        && ngx130.schema.directives ? ssl_protocols
        && ngx130.schema.directives ? server_tokens;
      expected = true;
    };

    testReverseProxyExampleValid = {
      expr = errorsOf (import ../examples/reverse-proxy.nix);
      expected = [ ];
    };

    testReverseProxyExampleNoWarnings = {
      expr = warningsOf (import ../examples/reverse-proxy.nix);
      expected = [ ];
    };

    testMkExtraConfigHttp = {
      expr = ngx.mkExtraConfig {
        context = "http";
        directives = {
          sendfile = true;
          client_max_body_size = "10m";
          server_tokens = false;
        };
      };
      expected = ''
        client_max_body_size 10m;
        sendfile on;
        server_tokens off;
      '';
    };

    testMkExtraConfigLocation = {
      expr = ngx.mkExtraConfig {
        context = "location";
        directives = {
          proxy_pass = "http://127.0.0.1:8080";
          proxy_read_timeout = "30s";
          internal = true;
        };
      };
      expected = ''
        internal;
        proxy_pass http://127.0.0.1:8080;
        proxy_read_timeout 30s;
      '';
    };

    testUnknownDirectiveDidYouMean = {
      expr =
        let
          errs = errorsOf {
            http.client_max_body_siz = "10m";
          };
        in
        builtins.length errs == 1 && anyInfix "did you mean `client_max_body_size`" errs;
      expected = true;
    };

    testContextRejectionWorkerProcessesInServer = {
      expr =
        let
          errs = errorsOf {
            servers = [
              {
                listen = "80";
                worker_processes = "auto";
              }
            ];
          };
        in
        builtins.length errs == 1 && anyInfix "not allowed in `server` context" errs;
      expected = true;
    };

    testContextRejectionProxyPassInHttp = {
      expr =
        let
          errs = errorsOf {
            http.proxy_pass = "http://127.0.0.1:8080";
          };
        in
        builtins.length errs == 1 && anyInfix "not allowed in `http` context" errs;
      expected = true;
    };

    testContextRejectionListenInLocation = {
      expr =
        let
          errs =
            (ngx.checkExtraConfig {
              context = "location";
              directives.listen = "80";
            }).errors;
        in
        builtins.length errs == 1 && anyInfix "not allowed in `location` context" errs;
      expected = true;
    };

    testBlockDirectiveRejectedInFlatMap = {
      expr =
        let
          errs = errorsOf {
            http.server = "foo";
          };
        in
        builtins.length errs == 1 && anyInfix "block directive" errs;
      expected = true;
    };

    testServerAllowedInUpstreamContext = {
      expr = errorsOf {
        upstreams.backend = {
          servers = [ "127.0.0.1:8080" ];
          directives.keepalive = 16;
        };
      };
      expected = [ ];
    };

    testArityMismatchTake1 = {
      expr =
        let
          errs = errorsOf {
            http.client_max_body_size = "10m 20m";
          };
        in
        builtins.length errs == 1 && anyInfix "expected 1 argument, got 2" errs;
      expected = true;
    };

    testArityMismatchNoargs = {
      expr =
        let
          errs = errorsOf {
            upstreams.backend = {
              servers = [ "127.0.0.1:8080" ];
              directives.least_conn = "yes";
            };
          };
        in
        builtins.length errs == 1 && anyInfix "expected 0 arguments, got 1" errs;
      expected = true;
    };

    testFlagTypeValidation = {
      expr =
        let
          errs = errorsOf {
            http.sendfile = "yes";
          };
        in
        builtins.length errs == 1 && anyInfix "expected `on` or `off`" errs;
      expected = true;
    };

    testSizeTypeValidation = {
      expr =
        let
          errs = errorsOf {
            http.client_max_body_size = "10mb";
          };
        in
        builtins.length errs == 1 && anyInfix "expected a size" errs;
      expected = true;
    };

    testTimeTypeValidation = {
      expr =
        let
          errs = errorsOf {
            http.keepalive_timeout = "60sec";
          };
        in
        builtins.length errs == 1 && anyInfix "expected a time duration" errs;
      expected = true;
    };

    testPortOutOfRange = {
      expr =
        let
          errs = errorsOf {
            servers = [ { listen = "70000"; } ];
          };
        in
        builtins.length errs == 1 && anyInfix "out of range" errs;
      expected = true;
    };

    testReturnStatusCodeOutOfRange = {
      expr =
        let
          errs = errorsOf {
            servers = [
              {
                listen = "80";
                locations."/".return = ''999 "nope"'';
              }
            ];
          };
        in
        builtins.length errs == 1 && anyInfix "status code" errs;
      expected = true;
    };

    testReturnQuotedStringCountsAsOneArg = {
      expr = errorsOf {
        servers = [
          {
            listen = "80";
            locations."/".return = ''200 "hello world with spaces"'';
          }
        ];
      };
      expected = [ ];
    };

    testSemicolonSmugglingRejected = {
      expr =
        let
          errs = errorsOf {
            http.server_tokens = "off; sendfile on";
          };
        in
        builtins.length errs == 1 && anyInfix "unquoted `;`" errs;
      expected = true;
    };

    testNewlineSmugglingRejected = {
      expr =
        let
          errs = errorsOf {
            http.client_max_body_size = "10m\nsendfile on";
          };
        in
        builtins.length errs == 1 && anyInfix "newline" errs;
      expected = true;
    };

    testSslListenWithoutCertificateRejected = {
      expr =
        let
          errs = errorsOf {
            servers = [
              {
                listen = "443 ssl";
                server_name = "secure.example.com";
              }
            ];
          };
        in
        builtins.length errs == 2 && anyInfix "ssl_certificate" errs && anyInfix "ssl_certificate_key" errs;
      expected = true;
    };

    testSslListenWithHttpInheritedCertAllowed = {
      expr = errorsOf {
        http = {
          ssl_certificate = "/etc/ssl/cert.pem";
          ssl_certificate_key = "/etc/ssl/key.pem";
        };
        servers = [
          {
            listen = "443 ssl";
            server_name = "secure.example.com";
          }
        ];
      };
      expected = [ ];
    };

    testSslRejectHandshakeWithoutCertAllowed = {
      expr = errorsOf {
        servers = [
          {
            listen = "443 ssl default_server";
            ssl_reject_handshake = true;
          }
        ];
      };
      expected = [ ];
    };

    testWeakTlsProtocolsWarning = {
      expr =
        let
          warns = warningsOf {
            http.ssl_protocols = "TLSv1 TLSv1.1 TLSv1.2";
          };
        in
        builtins.length warns == 1 && anyInfix "weak/deprecated TLS protocol" warns;
      expected = true;
    };

    testServerTokensOnWarning = {
      expr =
        let
          warns = warningsOf {
            http.server_tokens = true;
          };
        in
        builtins.length warns == 1 && anyInfix "server_tokens on" warns;
      expected = true;
    };

    testProxyPassUndefinedUpstreamRejected = {
      expr =
        let
          errs = errorsOf {
            upstreams.backend = {
              servers = [ "127.0.0.1:8080" ];
            };
            servers = [
              {
                listen = "80";
                locations."/".proxy_pass = "http://backnd";
              }
            ];
          };
        in
        builtins.length errs == 1 && anyInfix "undefined upstream `backnd`; did you mean `backend`" errs;
      expected = true;
    };

    testProxyPassIpAndLocalhostAllowedWithUpstreams = {
      expr = errorsOf {
        upstreams.backend = {
          servers = [ "127.0.0.1:8080" ];
        };
        servers = [
          {
            listen = "80";
            locations = {
              "/a".proxy_pass = "http://backend";
              "/b".proxy_pass = "http://127.0.0.1:9000";
              "/c".proxy_pass = "http://localhost:3000";
              "/d".proxy_pass = "http://unix:/run/app.sock:";
            };
          }
        ];
      };
      expected = [ ];
    };

    testDuplicateDefaultServerRejected = {
      expr =
        let
          errs = errorsOf {
            servers = [
              {
                listen = "80 default_server";
                server_name = "a.example.com";
              }
              {
                listen = "80 default_server";
                server_name = "b.example.com";
              }
            ];
          };
        in
        builtins.length errs == 1 && anyInfix "duplicate `default_server`" errs;
      expected = true;
    };

    testEvalConfigModuleMergesAndTracksAssertions = {
      expr =
        let
          res = ngx.evalConfig {
            modules = [
              {
                http.sendfile = true;
                http.server_tokens = false;
                virtualHosts."example.com".locations."/".return = ''200 "hi"'';
              }
              {
                http.gzip = true;
              }
            ];
          };
        in
        hasInfix "sendfile on;" res.httpDirectivesText
        && hasInfix "gzip on;" res.httpDirectivesText
        && hasInfix ''return 200 "hi";'' res.vhostFragments."example.com".locations."/";
      expected = true;
    };

    testStreamUpstreamUndefinedRejected = {
      expr =
        let
          errs = errorsOf {
            stream = {
              upstreams.pg = {
                servers = [ "127.0.0.1:5432" ];
              };
              servers = [
                {
                  listen = "15432";
                  proxy_pass = "pg_typo";
                }
              ];
            };
          };
        in
        builtins.length errs == 1 && anyInfix "undefined stream upstream `pg_typo`" errs;
      expected = true;
    };
  }
  // lib.optionalAttrs (pkgs != null) {
    testForNginxMatchesPackage = {
      expr = (ngx.forNginx pkgs.nginx).version;
      expected = ngx.internal.resolveSchemaVersion (ngx.internal.parseNginxVersion pkgs.nginx.version);
    };

    testEvalConfigStreamFlatServer = {
      expr =
        let
          res = ngx.evalConfig {
            modules = [
              {
                stream = {
                  upstreams.pg.servers = [ "127.0.0.1:5432" ];
                  servers = [
                    {
                      listen = "15432";
                      proxy_pass = "pg";
                    }
                  ];
                };
              }
            ];
          };
        in
        hasInfix "proxy_pass pg;" res.streamInnerText;
      expected = true;
    };

    testNixosModuleRoutesManagedOptions = {
      expr =
        let
          eval = lib.evalModules {
            specialArgs = { inherit pkgs; };
            modules = [
              ../nixos/module.nix
              {
                options = {
                  warnings = lib.mkOption {
                    type = lib.types.listOf lib.types.str;
                    default = [ ];
                  };
                  services.nginx = {
                    package = lib.mkOption {
                      type = lib.types.package;
                      default = pkgs.nginx;
                    };
                    workerProcesses = lib.mkOption {
                      type = lib.types.str;
                      default = "auto";
                    };
                    logError = lib.mkOption {
                      type = lib.types.str;
                      default = "stderr";
                    };
                    appendConfig = lib.mkOption {
                      type = lib.types.lines;
                      default = "";
                    };
                    eventsConfig = lib.mkOption {
                      type = lib.types.lines;
                      default = "";
                    };
                    clientMaxBodySize = lib.mkOption {
                      type = lib.types.str;
                      default = "10m";
                    };
                    serverTokens = lib.mkOption {
                      type = lib.types.bool;
                      default = false;
                    };
                    sslProtocols = lib.mkOption {
                      type = lib.types.str;
                      default = "TLSv1.2 TLSv1.3";
                    };
                    sslCiphers = lib.mkOption {
                      type = lib.types.nullOr lib.types.str;
                      default = null;
                    };
                    appendHttpConfig = lib.mkOption {
                      type = lib.types.lines;
                      default = "";
                    };
                    upstreams = lib.mkOption {
                      type = lib.types.attrsOf lib.types.anything;
                      default = { };
                    };
                    virtualHosts = lib.mkOption {
                      type = lib.types.attrsOf lib.types.anything;
                      default = { };
                    };
                    streamConfig = lib.mkOption {
                      type = lib.types.lines;
                      default = "";
                    };
                  };
                };
              }
              {
                typed.nginx = {
                  main.worker_processes = 4;
                  http = {
                    client_max_body_size = "50m";
                    server_tokens = false;
                    ssl_protocols = "TLSv1.2 TLSv1.3";
                    keepalive_timeout = "65s";
                  };
                  stream = {
                    upstreams.pg.servers = [ "127.0.0.1:5432" ];
                    servers = [
                      {
                        listen = "15432";
                        proxy_pass = "pg";
                      }
                    ];
                  };
                };
              }
            ];
          };
          sn = eval.config.services.nginx;
        in
        sn.workerProcesses == "4"
        && sn.clientMaxBodySize == "50m"
        && sn.serverTokens == false
        && sn.sslProtocols == "TLSv1.2 TLSv1.3"
        && hasInfix "keepalive_timeout 65s;" sn.appendHttpConfig
        && !(hasInfix "client_max_body_size" sn.appendHttpConfig)
        && !(hasInfix "server_tokens" sn.appendHttpConfig)
        && !(hasInfix "ssl_protocols" sn.appendHttpConfig)
        && hasInfix "proxy_pass pg;" sn.streamConfig;
      expected = true;
    };
  };
in
lib.debug.runTests tests
