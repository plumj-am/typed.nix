# typed.postgres

Eval-time validator and generator for PostgreSQL `postgresql.conf` and `pg_hba.conf`, covering
PostgreSQL 14 through 18.

NixOS exposes `services.postgresql.settings` as a freeform attribute set and `authentication` as a
raw string, so unit mistakes (`256M` instead of `256MB`), removed GUCs, out-of-range bounds, and
broken `pg_hba.conf` rules only fail when PostgreSQL starts. `typed.postgres` catches them at
evaluation time and verifies both files against real PostgreSQL at build time.

## Usage

### NixOS

Import `nixosModules.postgres` (or `nixosModules.default`) and configure `typed.postgres`. The
module selects the schema matching `config.services.postgresql.package` via `forPostgres` and wires
the validated output into `services.postgresql.settings` and `services.postgresql.authentication`.

```nix
{
  imports = [ inputs.typed.nixosModules.postgres ];

  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_17;
  };

  typed.postgres = {
    settings = {
      shared_buffers = "256MB";
      max_connections = 200;
      listen_addresses = [ "localhost" "::1" ];
      summarize_wal = true;
    };
    hba = [
      { type = "local"; database = "all"; user = "all"; method = "peer"; }
      { type = "host"; database = "all"; user = "all"; address = "127.0.0.1/32"; method = "scram-sha-256"; }
    ];
  };
}
```

### Standalone

```nix
let
  pg = inputs.typed.lib.postgres.forVersion "17";
in
pg.buildConfig {
  inherit pkgs;
  config = import ./postgres/examples/production.nix;
  verify = true; # verifies postgresql.conf and pg_hba.conf with real PostgreSQL
}
```

## What it checks

- GUC names (case-insensitive, canonicalized to lowercase) against versioned schemas (`14`–`18`,
  354–393 GUCs per version) with spelling suggestions and `introducedIn` / `removedIn` diagnostics.
- GUC types and bounds: `bool`, `integer`, `real`, `enum`, `string`, case-sensitive memory (`B`,
  `kB`, `MB`, `GB`, `TB`, including `8kB` block units) and time (`us`, `ms`, `s`, `min`, `h`, `d`)
  units, `internal` GUC rejection, single-quote escaping, and newline-smuggling rejection.
- Structured `pg_hba.conf` rules: rejects `address` on `local`, requires `address` on `host*`,
  validates CIDR/IP/hostname/`all`/`samehost`/`samenet`, rejects `peer` on `host*` and `cert` on
  non-`hostssl`, warns on `md5`, non-loopback `trust`, and shadowed rules.
- Cross-setting checks: `max_wal_size < min_wal_size`, `work_mem > shared_buffers`, `ssl = on` with
  empty cert/key, and `hostssl` rules when `ssl = off`.

## API

| Export                                                                              | Purpose                                                                                 |
| ----------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| `lib.postgres.mkConfig cfg`                                                         | Validate and render `{ settings, hba }`; throws on error.                               |
| `lib.postgres.checkConfig cfg`                                                      | Non-throwing check returning `{ errors, warnings, problems, confText, hbaText, text }`. |
| `lib.postgres.evalConfig { modules, specialArgs ? {} }`                             | Evaluate modules with file-location tracking.                                           |
| `lib.postgres.buildConfig { pkgs, modules?, config?, postgresql?, verify?, name? }` | Build `{postgresql,pg_hba}.conf` and verify against real PostgreSQL.                    |
| `lib.postgres.forVersion v`                                                         | Bind library to PostgreSQL major version `v` (`"14"`..`"18"`).                          |
| `lib.postgres.forPostgres pkg`                                                      | Bind library to the schema matching `pkg.version`.                                      |
| `lib.postgres.module`                                                               | Reusable module (`settings`, `hba`, `assertions`, `warnings`).                          |
| `lib.postgres.schema`                                                               | Active schema metadata (`version`, `gucs`, `missing`).                                  |
| `nixosModules.postgres`                                                             | NixOS module exposing `typed.postgres`.                                                 |

## Schemas & testing

```sh
nix flake check
nu postgres/schema/generate.nu --help
nu postgres/schema/update.nu --dry-run
```
