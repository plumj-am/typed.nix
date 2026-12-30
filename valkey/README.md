# typed-valkey.nix

Eval-time validator and config generator for Valkey / Redis (`valkey.conf` / `redis.conf`).

Directives, types, bounds, enums, aliases, and deprecated directives are extracted directly from
upstream `pkgs.valkey.src` (`src/config.c` and `valkey.conf`). Generated configs are verified at
build time against real `valkey-server`.

## NixOS usage

```nix
{
  imports = [ inputs.typed.nixosModules.valkey ];

  services.redis.package = pkgs.valkey;
  services.redis.servers."" = {
    enable = true;
  };

  typed.valkey.servers."" = {
    settings = {
      bind = [
        "127.0.0.1"
        "-::1"
      ];
      port = 6379;
      maxmemory = "512mb";
      maxmemory-policy = "allkeys-lru";
      appendonly = true;
      appendfsync = "everysec";
      save = [
        "3600 1"
        "300 100"
      ];
    };
  };
}
```

Each entry under `typed.valkey.servers.<name>` forwards its validated `settings` to
`services.redis.servers.<name>.settings` (and mirrors `appendonly` to `appendOnly`).

## Standalone library

```nix
let
  vk = inputs.typed.lib.valkey;
in
vk.buildConfig {
  inherit pkgs;
  config = import ./valkey/examples/cache.nix;
}
```

API:

- `vk.checkConfig settings` — validate without throwing
  (`{ errors, warnings, problems, text, nixosSettings }`)
- `vk.mkConfig settings` — validate and throw on error (`{ settings, text, nixosSettings }`)
- `vk.evalConfig { modules; }` — evaluate NixOS-style modules (`settings`, `assertions`, `warnings`)
- `vk.buildConfig { pkgs, config ? null, modules ? [], valkey ? pkgs.valkey, verify ? true }` —
  build and verify `valkey.conf`
- `vk.forVersion "9.2"` / `vk.forValkey pkgs.valkey` — select target schema version

## Validation highlights

- Case-insensitive directive lookup with Levenshtein did-you-mean suggestions and duplicate/alias
  collision detection
- Type validation for booleans (`yes`/`no`), bounded integers, octal permissions (`unixsocketperm`),
  memory sizes (`b`/`k`/`kb`/`m`/`mb`/`g`/`gb`), percentages (`maxmemory-clients`), enums, and
  multi-valued directives (`save`, `bind`, `replicaof`, `client-output-buffer-limit`,
  `rename-command`, `oom-score-adj-values`, `notify-keyspace-events`,
  `latency-tracking-info-percentiles`)
- Newline smuggling rejection and quote safety for `sdssplitargs()`
- Cross-checks and warnings:
   - `protected-mode = false` with non-loopback `bind` and no `requirepass`/`aclfile`/`user`
     (security warning)
   - `tls-port > 0` without `tls-cert-file` or `tls-key-file` (error, or warning when `include` is
     used)
   - `maxmemory-policy` set without `maxmemory > 0` (warning)
   - `appendfsync` set while `appendonly` is disabled (warning)
   - Deprecated `slave*` aliases recommending `replica*` (warning)
   - Deprecated no-op directives ignored by Valkey (warning)

## Schema updates

```sh
nu valkey/schema/update.nu --dry-run
nu valkey/schema/update.nu
```
