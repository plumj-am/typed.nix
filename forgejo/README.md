# typed-forgejo.nix

Eval-time validator and generator for Forgejo `app.ini` configurations, matching NixOS's
`services.forgejo.settings` structure.

## Supported versions

Schemas are generated from upstream Forgejo `custom/conf/app.example.ini`:

- Forgejo `15` (`forgejo-lts`)
- Forgejo `17` (`forgejo`)

## Usage

### NixOS

```nix
{
  imports = [ inputs.typed.nixosModules.forgejo ];

  services.forgejo.enable = true;

  typed.forgejo.settings = {
    default.APP_NAME = "My Git Forge";

    server = {
      DOMAIN = "git.example.com";
      ROOT_URL = "https://git.example.com/";
      HTTP_ADDR = "::1";
      HTTP_PORT = 8001;
    };

    service.DISABLE_REGISTRATION = true;

    session = {
      COOKIE_SECURE = true;
      SAME_SITE = "strict";
    };

    "cron.archive_cleanup" = {
      SCHEDULE = "@every 4h";
      OLDER_THAN = "4h";
    };
  };
}
```

### Standalone library

```nix
let
  forgejoLib = inputs.typed.lib.forgejo.forForgejo pkgs.forgejo;
in
forgejoLib.buildConfig {
  inherit pkgs;
  config = import ./forgejo.nix;
}
```

## What is checked

- **Sections**: static sections from `app.example.ini` (case-insensitive, `default` normalizes to
  `DEFAULT`) and dynamic subsections (`log.<logger>`, `storage.<name>`, `queue.<name>`,
  `cron.<task>`, `markup.<name>`, `markup.sanitizer.<name>`, `funding.<name>`), with did-you-mean
  suggestions and version hints.
- **Keys**: case-insensitive key lookup with uppercase canonicalization, duplicate detection, and
  freeform support for `git.config`, `highlight.mapping`, `repository.mimetype_mapping`, and
  `mailer.override_header`.
- **Value types**: `bool`, `int`, `float`, Go `duration`, human-readable byte `size`, `url`, `enum`
  (with did-you-mean), `path`, and single-line `string`.
- **Cross-setting invariants & warnings**:
   - `server.PROTOCOL = "https"` without `CERT_FILE`/`KEY_FILE` (unless `ENABLE_ACME = true`)
   - Unix socket `server.PROTOCOL` (`http+unix`, `fcgi+unix`) with non-path `HTTP_ADDR`
   - TCP port bounds (`1..65535`) on `HTTP_PORT`, `SSH_PORT`, `SSH_LISTEN_PORT`, `PORT_TO_REDIRECT`
   - `server.DISABLE_SSH = true` with `server.START_SSH_SERVER = true`
   - `service.DISABLE_REGISTRATION = true` with `service.ALLOW_ONLY_EXTERNAL_REGISTRATION = true`
   - `security.INSTALL_LOCK = false` warning
   - `session.COOKIE_SECURE = true` on non-HTTPS configs without an `https://` `ROOT_URL`
   - Plaintext secrets in `settings` (`SECRET_KEY`, `INTERNAL_TOKEN`, `PASSWD`, `JWT_SECRET`, etc.)
- **Build-time verification**: `buildConfig` verifies the generated `app.ini` with
  `forgejo --config "$out/app.ini" doctor check --list`.

## Updating schemas

```sh
nu forgejo/schema/update.nu --dry-run
nu forgejo/schema/update.nu
```
