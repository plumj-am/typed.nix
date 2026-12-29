# Pure Nix evaluation tests for typed-forgejo.nix.
# Returns a list of failed test names; empty list means all tests passed.
{ lib, pkgs }:
let
  fj = import ../lib { inherit lib; };
  fj15 = fj.forVersion "15";
  fj17 = fj.forVersion "17";

  hasError = substr: res: lib.any (e: lib.hasInfix substr e) res.errors;
  hasWarning = substr: res: lib.any (w: lib.hasInfix substr w) res.warnings;

  tests = {
    # --- Schema completeness across shipped versions ------------------------
    schema-versions =
      fj.supportedVersions == [
        "15"
        "17"
      ];
    schema-missing-15 = fj15.schema.missing == [ ];
    schema-missing-17 = fj17.schema.missing == [ ];

    # --- forForgejo version resolution --------------------------------------
    for-forgejo-17 = (fj.forForgejo pkgs.forgejo).version == "17";
    for-forgejo-15 = (fj.forForgejo pkgs.forgejo-lts).version == "15";
    for-forgejo-16-clamps = (fj.forForgejo { version = "16.2.1"; }).version == "15";
    for-forgejo-future-clamps = (fj.forForgejo { version = "19.0.0"; }).version == "17";

    # --- Basic valid config & rendering -------------------------------------
    basic-valid =
      let
        r = fj17.checkConfig {
          default.APP_NAME = "My Forge";
          server = {
            DOMAIN = "git.example.com";
            ROOT_URL = "https://git.example.com/";
            HTTP_PORT = 3000;
            OFFLINE_MODE = false;
          };
          database = {
            DB_TYPE = "sqlite3";
            PATH = "/var/lib/forgejo/data/forgejo.db";
          };
          packages = {
            ENABLED = true;
            LIMIT_TOTAL_OWNER_SIZE = "4 GiB";
          };
          actions = {
            ENABLED = true;
            ZOMBIE_TASK_TIMEOUT = "10m";
            LOG_COMPRESSION = "zstd";
          };
          webhook.ALLOWED_HOST_LIST = [
            "127.0.0.1"
            "::1"
            "localhost"
          ];
        };
      in
      r.errors == [ ]
      && r.warnings == [ ]
      && lib.hasInfix "APP_NAME = My Forge\n" r.iniText
      && lib.hasInfix "[server]\n" r.iniText
      && lib.hasInfix "HTTP_PORT = 3000\n" r.iniText
      && lib.hasInfix "OFFLINE_MODE = false\n" r.iniText
      && lib.hasInfix "ALLOWED_HOST_LIST = 127.0.0.1,::1,localhost\n" r.iniText
      && r.nixosSettings.DEFAULT.APP_NAME == "My Forge";

    # --- Examples validate cleanly ------------------------------------------
    example-minimal =
      let
        r = fj17.checkConfig (import ../examples/minimal.nix).settings;
      in
      r.errors == [ ] && r.warnings == [ ];

    example-production =
      let
        r = fj17.checkConfig (import ../examples/production.nix).settings;
      in
      r.errors == [ ] && r.warnings == [ ];

    # --- Case-insensitivity & canonicalization ------------------------------
    case-insensitive-section-and-key =
      let
        r = fj17.checkConfig {
          Server = {
            http_port = 8001;
            domain = "git.example.com";
          };
          default = {
            app_name = "Test";
          };
        };
      in
      r.errors == [ ]
      && lib.hasInfix "APP_NAME = Test\n" r.iniText
      && lib.hasInfix "[server]\n" r.iniText
      && lib.hasInfix "HTTP_PORT = 8001\n" r.iniText
      && r.nixosSettings ? DEFAULT
      && r.nixosSettings.server ? HTTP_PORT;

    duplicate-section-case =
      let
        r = fj17.checkConfig {
          default.APP_NAME = "A";
          DEFAULT.RUN_MODE = "prod";
        };
      in
      hasError "duplicates" r;

    duplicate-key-case =
      let
        r = fj17.checkConfig {
          server = {
            HTTP_PORT = 3000;
            http_port = 3001;
          };
        };
      in
      hasError "duplicates" r;

    # --- Unknown section & key with did-you-mean ----------------------------
    unknown-section-typo =
      let
        r = fj17.checkConfig {
          servr.DOMAIN = "git.example.com";
        };
      in
      hasError "unknown Forgejo section `servr`" r && hasError "did you mean `server`" r;

    unknown-key-typo =
      let
        r = fj17.checkConfig {
          server.HTP_PORT = 3000;
        };
      in
      hasError "unknown key `HTP_PORT`" r && hasError "did you mean `HTTP_PORT`" r;

    unknown-key-wrong-section-hint =
      let
        r = fj17.checkConfig {
          repository.DEFAULT_MERGE_STYLE = "merge";
        };
      in
      hasError "unknown key `DEFAULT_MERGE_STYLE`" r
      && hasError "key exists in `[repository.pull-request]`" r;

    # --- Dynamic subsections ------------------------------------------------
    dynamic-log-subsection =
      let
        r = fj17.checkConfig {
          "log.my_logger" = {
            MODE = "file";
            LEVEL = "Debug";
            FILE_NAME = "custom.log";
            LOG_ROTATE = true;
          };
        };
      in
      r.errors == [ ] && lib.hasInfix "[log.my_logger]\n" r.iniText;

    dynamic-storage-subsection =
      let
        r = fj17.checkConfig {
          "storage.custom_s3" = {
            STORAGE_TYPE = "minio";
            MINIO_ENDPOINT = "s3.example.com:9000";
            MINIO_BUCKET = "forgejo";
            MINIO_USE_SSL = true;
          };
        };
      in
      r.errors == [ ];

    dynamic-queue-subsection =
      let
        r = fj17.checkConfig {
          "queue.mail" = {
            TYPE = "persistable-channel";
            LENGTH = 1000;
          };
        };
      in
      r.errors == [ ];

    dynamic-cron-subsection =
      let
        r = fj17.checkConfig {
          "cron.custom_cleanup" = {
            ENABLED = true;
            SCHEDULE = "@every 6h";
            RUN_AT_START = false;
          };
        };
      in
      r.errors == [ ];

    dynamic-markup-and-sanitizer =
      let
        r = fj17.checkConfig {
          "markup.pandoc" = {
            ENABLED = true;
            FILE_EXTENSIONS = ".org";
            RENDER_COMMAND = "pandoc -f org -t html";
            RENDER_CONTENT_MODE = "sanitized";
          };
          "markup.sanitizer.custom" = {
            ELEMENT = "div";
            ALLOW_ATTR = "class";
            REGEXP = "^note$";
          };
        };
      in
      r.errors == [ ];

    dynamic-bad-key-rejected =
      let
        r = fj17.checkConfig {
          "queue.mail".BOGUS_KEY = 123;
        };
      in
      hasError "unknown key `BOGUS_KEY`" r;

    dynamic-invalid-subname =
      let
        r = fj17.checkConfig {
          "log.bad name".LEVEL = "Info";
        };
      in
      hasError "invalid dynamic section name" r;

    # --- Freeform sections --------------------------------------------------
    freeform-sections =
      let
        r = fj17.checkConfig {
          "git.config" = {
            "diff.algorithm" = "histogram";
            "core.logAllRefUpdates" = true;
          };
          "highlight.mapping" = {
            ".nix" = "nix";
          };
          "repository.mimetype_mapping" = {
            ".apk" = "application/vnd.android.package-archive";
          };
          "mailer.override_header" = {
            "X-Forge" = "forgejo";
          };
        };
      in
      r.errors == [ ]
      && lib.hasInfix "diff.algorithm = histogram\n" r.iniText
      && lib.hasInfix ".nix = nix\n" r.iniText
      && lib.hasInfix "X-Forge = forgejo\n" r.iniText;

    # --- Value type validation ----------------------------------------------
    bad-bool = hasError "expected boolean" (fj17.checkConfig { server.OFFLINE_MODE = "maybe"; });
    bad-int = hasError "expected integer" (fj17.checkConfig { server.HTTP_PORT = "abc"; });
    bad-duration = hasError "expected Go duration" (
      fj17.checkConfig { actions.ZOMBIE_TASK_TIMEOUT = "10minutes"; }
    );
    valid-duration-zero =
      (fj17.checkConfig { server.PROXY_PROTOCOL_HEADER_TIMEOUT = 0; }).errors == [ ];
    valid-duration-negative = (fj17.checkConfig { server.PER_WRITE_TIMEOUT = "-1s"; }).errors == [ ];
    bad-size = hasError "expected byte size" (
      fj17.checkConfig { packages.LIMIT_TOTAL_OWNER_SIZE = "4 bananas"; }
    );
    valid-size-unlimited = (fj17.checkConfig { packages.LIMIT_TOTAL_OWNER_SIZE = -1; }).errors == [ ];
    bad-url = hasError "expected URL" (fj17.checkConfig { server.ROOT_URL = "not a url"; });
    valid-url-interpolation =
      (fj17.checkConfig { server.ROOT_URL = "%(PROTOCOL)s://%(DOMAIN)s:%(HTTP_PORT)s/"; }).errors == [ ];
    valid-url-file-uri =
      (fj17.checkConfig { database.PASSWD_URI = "file:/run/secrets/db-pass"; }).errors == [ ];
    bad-enum-db-type =
      let
        r = fj17.checkConfig { database.DB_TYPE = "postgrez"; };
      in
      hasError "expected one of" r && hasError "did you mean `postgres`" r;
    bad-enum-protocol =
      let
        r = fj17.checkConfig { server.PROTOCOL = "gopher"; };
      in
      hasError "expected one of" r;
    valid-enum-log-level-ci = (fj17.checkConfig { log.LEVEL = "info"; }).errors == [ ];
    bad-newline-smuggling = hasError "newline" (
      fj17.checkConfig { default.APP_NAME = "ok\n[server]\nHTTP_PORT = 1"; }
    );

    # --- Cross-setting invariants & warnings --------------------------------
    https-missing-certs = hasError "CERT_FILE" (fj17.checkConfig { server.PROTOCOL = "https"; });
    https-with-certs =
      (fj17.checkConfig {
        server = {
          PROTOCOL = "https";
          CERT_FILE = "/etc/ssl/cert.pem";
          KEY_FILE = "/etc/ssl/key.pem";
        };
      }).errors == [ ];
    https-with-acme =
      (fj17.checkConfig {
        server = {
          PROTOCOL = "https";
          ENABLE_ACME = true;
        };
      }).errors == [ ];

    unix-socket-bad-addr = hasError "Unix socket path" (
      fj17.checkConfig {
        server = {
          PROTOCOL = "http+unix";
          HTTP_ADDR = "127.0.0.1";
        };
      }
    );
    unix-socket-good-addr =
      (fj17.checkConfig {
        server = {
          PROTOCOL = "http+unix";
          HTTP_ADDR = "/run/forgejo/forgejo.sock";
        };
      }).errors == [ ];

    port-out-of-range = hasError "outside valid TCP range" (
      fj17.checkConfig { server.HTTP_PORT = 70000; }
    );
    ssh-conflict = hasError "conflicts with" (
      fj17.checkConfig {
        server = {
          DISABLE_SSH = true;
          START_SSH_SERVER = true;
        };
      }
    );

    warn-registration-conflict = hasWarning "ALLOW_ONLY_EXTERNAL_REGISTRATION" (
      fj17.checkConfig {
        service = {
          DISABLE_REGISTRATION = true;
          ALLOW_ONLY_EXTERNAL_REGISTRATION = true;
        };
      }
    );

    warn-install-lock-false = hasWarning "INSTALL_LOCK = false" (
      fj17.checkConfig { security.INSTALL_LOCK = false; }
    );

    warn-cookie-secure-http = hasWarning "COOKIE_SECURE = true" (
      fj17.checkConfig {
        server.ROOT_URL = "http://git.example.com/";
        session.COOKIE_SECURE = true;
      }
    );

    no-warn-cookie-secure-reverse-proxy =
      !(hasWarning "COOKIE_SECURE" (
        fj17.checkConfig {
          server = {
            PROTOCOL = "http";
            ROOT_URL = "https://git.example.com/";
          };
          session.COOKIE_SECURE = true;
        }
      ));

    warn-plaintext-secret = hasWarning "services.forgejo.secrets" (
      fj17.checkConfig { security.SECRET_KEY = "supersecret"; }
    );

    # --- Version-specific key detection (15 vs 17) --------------------------
    version-hint-15-vs-17 =
      let
        r15 = fj15.checkConfig { authorized_integration.CACHE_TTL = "10m"; };
        r17 = fj17.checkConfig { authorized_integration.CACHE_TTL = "10m"; };
      in
      r17.errors == [ ] && hasError "introduced in Forgejo 17" r15;

    # --- INI quoting for values containing `;` or `#` -----------------------
    ini-quoting-semicolon =
      let
        r = fj17.checkConfig {
          "mailer.override_header"."Content-Type" = "text/html; charset=utf-8";
        };
      in
      r.errors == [ ] && lib.hasInfix "Content-Type = \"text/html; charset=utf-8\"\n" r.iniText;

    # --- Module evaluation --------------------------------------------------
    module-eval-ok =
      let
        res = fj17.eval {
          settings = {
            server.DOMAIN = "git.example.com";
            security.INSTALL_LOCK = true;
          };
        };
      in
      lib.hasInfix "DOMAIN = git.example.com\n" res.iniText
      && res.nixosSettings.server.DOMAIN == "git.example.com";

    module-eval-assertion-fails =
      let
        res = builtins.tryEval (
          builtins.deepSeq (fj17.eval {
            settings.server.DOMAIN = "git.example.com";
            assertions = [
              {
                assertion = false;
                message = "custom forgejo assertion failed";
              }
            ];
          }) true
        );
      in
      !res.success;
  };
in
builtins.filter (name: !tests.${name}) (builtins.attrNames tests)
