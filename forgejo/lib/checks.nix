# Whole-config semantic checks and warnings for Forgejo `app.ini`.
{ lib, schema }:
let
  str = import ../../lib/strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    elem
    fromJSON
    ;
  inherit (lib)
    concatMap
    hasInfix
    hasPrefix
    optional
    toLower
    ;

  getVal =
    norm: sec: key:
    if norm ? ${sec} && norm.${sec} ? ${key} then norm.${sec}.${key} else null;

  isTrue =
    norm: sec: key:
    let
      v = getVal norm sec key;
    in
    v != null && toLower v == "true";

  isFalse =
    norm: sec: key:
    let
      v = getVal norm sec key;
    in
    v != null && toLower v == "false";

  mkError = section: key: message: {
    scope = "settings";
    path = [
      section
      key
    ];
    inherit message;
  };

  checkPort =
    norm: sec: key:
    let
      v = getVal norm sec key;
    in
    if v == null || v == "" || !str.matches "-?[0-9]+" v then
      [ ]
    else
      let
        n = fromJSON v;
      in
      optional (n < 1 || n > 65535) (
        mkError sec key "${sec}.${key}: port `${v}` is outside valid TCP range 1..65535"
      );

  # Check all settings together for cross-key invariants and warnings.
  checkAll =
    norm:
    let
      proto = getVal norm "server" "PROTOCOL";
      httpAddr = getVal norm "server" "HTTP_ADDR";
      rootUrl = getVal norm "server" "ROOT_URL";
      certFile = getVal norm "server" "CERT_FILE";
      keyFile = getVal norm "server" "KEY_FILE";
      enableAcme = isTrue norm "server" "ENABLE_ACME";

      dbType = getVal norm "database" "DB_TYPE";
      dbPath = getVal norm "database" "PATH";

      # --- Hard errors ---
      httpsCertErrors =
        optional
          (
            proto == "https"
            && !enableAcme
            && (certFile == null || certFile == "" || keyFile == null || keyFile == "")
          )
          (
            mkError "server" "PROTOCOL"
              "server.PROTOCOL = \"https\" requires both `server.CERT_FILE` and `server.KEY_FILE` (or `server.ENABLE_ACME = true`)"
          );

      unixAddrErrors =
        optional
          (
            (proto == "http+unix" || proto == "fcgi+unix")
            && httpAddr != null
            && httpAddr != ""
            && !hasInfix "/" httpAddr
          )
          (
            mkError "server" "HTTP_ADDR"
              "server.PROTOCOL = \"${proto}\" requires `server.HTTP_ADDR` to be a Unix socket path, got `${httpAddr}`"
          );

      sshConflictErrors =
        optional (isTrue norm "server" "DISABLE_SSH" && isTrue norm "server" "START_SSH_SERVER")
          (
            mkError "server" "START_SSH_SERVER"
              "server.START_SSH_SERVER = true conflicts with `server.DISABLE_SSH = true`"
          );

      sqlitePathErrors = optional (dbType == "sqlite3" && dbPath != null && dbPath == "") (
        mkError "database" "PATH" "database.DB_TYPE = \"sqlite3\" requires a non-empty `database.PATH`"
      );

      portErrors =
        checkPort norm "server" "HTTP_PORT"
        ++ checkPort norm "server" "SSH_PORT"
        ++ checkPort norm "server" "SSH_LISTEN_PORT"
        ++ checkPort norm "server" "PORT_TO_REDIRECT";

      # Check minio storage sections for empty endpoint.
      storageErrors = concatMap (
        sec:
        let
          stype = getVal norm sec "STORAGE_TYPE";
          endpoint = getVal norm sec "MINIO_ENDPOINT";
        in
        optional (stype == "minio" && endpoint != null && endpoint == "") (
          mkError sec "MINIO_ENDPOINT"
            "${sec}.STORAGE_TYPE = \"minio\" requires a non-empty `${sec}.MINIO_ENDPOINT`"
        )
      ) (builtins.filter (s: s == "storage" || hasPrefix "storage." s) (attrNames norm));

      errors =
        httpsCertErrors
        ++ unixAddrErrors
        ++ sshConflictErrors
        ++ sqlitePathErrors
        ++ portErrors
        ++ storageErrors;

      # --- Warnings ---
      regWarning =
        optional
          (
            isTrue norm "service" "DISABLE_REGISTRATION"
            && isTrue norm "service" "ALLOW_ONLY_EXTERNAL_REGISTRATION"
          )
          "service.ALLOW_ONLY_EXTERNAL_REGISTRATION = true has no effect when service.DISABLE_REGISTRATION = true";

      installLockWarning = optional (isFalse norm "security"
        "INSTALL_LOCK"
      ) "security.INSTALL_LOCK = false leaves the Forgejo web installer unlocked";

      # Warn on COOKIE_SECURE = true only when neither PROTOCOL=https nor an
      # https:// ROOT_URL (reverse proxy) is configured.
      cookieSecureWarning =
        optional
          (
            isTrue norm "session" "COOKIE_SECURE"
            && proto != "https"
            && (
              (rootUrl != null && !hasPrefix "https://" rootUrl && !hasInfix "%(PROTOCOL)s" rootUrl)
              || (rootUrl == null && proto != null && proto != "https")
            )
          )
          "session.COOKIE_SECURE = true requires HTTPS (set server.PROTOCOL = \"https\" or an https:// server.ROOT_URL behind a TLS reverse proxy)";

      redirectWarning = optional (
        isTrue norm "server" "REDIRECT_OTHER_PORT" && proto != null && proto != "https"
      ) "server.REDIRECT_OTHER_PORT = true only applies when server.PROTOCOL = \"https\"";

      runModeWarning = optional (
        getVal norm "DEFAULT" "RUN_MODE" == "dev"
      ) "DEFAULT.RUN_MODE = \"dev\" is intended for development and not recommended for production";

      secretKeys = [
        {
          sec = "security";
          key = "SECRET_KEY";
        }
        {
          sec = "security";
          key = "INTERNAL_TOKEN";
        }
        {
          sec = "database";
          key = "PASSWD";
        }
        {
          sec = "mailer";
          key = "PASSWD";
        }
        {
          sec = "oauth2";
          key = "JWT_SECRET";
        }
        {
          sec = "server";
          key = "LFS_JWT_SECRET";
        }
        {
          sec = "camo";
          key = "HMAC_KEY";
        }
      ];

      secretWarnings = concatMap (
        { sec, key }:
        let
          v = getVal norm sec key;
        in
        optional (v != null && v != "")
          "${sec}.${key} is set directly in app.ini (world-readable in the Nix store); prefer services.forgejo.secrets or ${sec}.${key}_URI"
      ) secretKeys;

      warnings =
        regWarning
        ++ installLockWarning
        ++ cookieSecureWarning
        ++ redirectWarning
        ++ runModeWarning
        ++ secretWarnings;
    in
    {
      inherit errors warnings;
    };
in
{
  inherit checkAll;
}
