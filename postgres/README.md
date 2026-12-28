# postgres.nix

Type-safe, version-aware eval-time validation and generation of PostgreSQL `postgresql.conf` and `pg_hba.conf` in pure Nix.

## Features

- **Versioned schemas** (`14`, `15`, `16`, `17`, `18`) extracted from live PostgreSQL `pg_settings` via `schema/generate.nu` (Nushell).
- **Eval-time GUC validation**: case-insensitive parameter resolution, `bool`/`integer`/`real`/`enum`/`string` type checks, PostgreSQL memory (`B`, `kB`, `MB`, `GB`, `TB`) and time (`us`, `ms`, `s`, `min`, `h`, `d`) unit conversion & bounds checks, `internal` context rejection, newline-smuggling protection, single-quote escaping, `introducedIn` / `removedIn` version diagnostics, and Levenshtein "did you mean?" suggestions.
- **Structured `pg_hba.conf` validation**: rejects `address` on `local`, requires `address` on `host*`, validates CIDR/IP/hostname/`all`/`samehost`/`samenet`, rejects `peer` on `host*` and `cert` on non-`hostssl`, warns on deprecated `md5`, non-loopback `trust`, and shadowed/unreachable rules.
- **Build-time verification**: `buildConfig` verifies both `postgresql.conf` (`postgres -D ... -C config_file`) and `pg_hba.conf` (`pg_hba_file_rules`) against real PostgreSQL.
- **NixOS integration**: `nixosModules.default` exposes `postgres-nix.{settings,hba,assertions,warnings}`, auto-selecting the schema via `forPostgres config.services.postgresql.package`.

## Usage

```nix
let
  pg = postgres-nix.lib.forVersion "17";
  cfg = pg.mkConfig {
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
in
  cfg # { confText, hbaText, text, settings, hba, nixosSettings }
```

## Testing

```sh
nix flake check
```
