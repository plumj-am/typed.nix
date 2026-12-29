# typed.limits

Eval-time validator and generator for Linux-PAM `limits.conf(5)` (`security.pam.loginLimits`).

`security.pam.loginLimits` in NixOS accepts free-form `domain` and `value` strings without checking
value ranges, `soft > hard` inversions, `%` domain restrictions, or typos. `typed.limits` validates
entries against a schema extracted from nixpkgs `pkgs.linux-pam` at evaluation time and verifies the
rendered `limits.conf` at build time.

## Usage

### NixOS

Import `nixosModules.limits` (or `nixosModules.default`) and declare entries under
`typed.limits.limits` (or its alias `typed.limits.rules`):

```nix
{
  imports = [ inputs.typed.nixosModules.limits ];

  typed.limits.limits = [
    {
      domain = "*";
      type = "soft";
      item = "nofile";
      value = 65536;
    }
    {
      domain = "@audio";
      type = "-";
      item = "rtprio";
      value = 95;
    }
  ];
}
```

### Standalone

```nix
inputs.typed.lib.limits.buildConfig {
  inherit pkgs;
  config = import ./limits/examples/desktop.nix;
}
```

## What it checks

- Domains: `*`, usernames, `@group`, `@gid`, `%group`, `%`, `%:<gid>`, and `min:max` / `min:` /
  `:max` UID and `@` GID ranges (rejecting whitespace, newlines, `#`, inverted ranges, and `%`
  ranges).
- Types: `soft`, `hard`, `-` (defaulting to `-` when omitted, matching NixOS) with did-you-mean
  suggestions.
- Items: all 20 `pam_limits.c` items (`as`, `core`, `cpu`, `data`, `fsize`, `locks`, `maxlogins`,
  `maxsyslogins`, `memlock`, `msgqueue`, `nice`, `nofile`, `nonewprivs`, `nproc`, `priority`, `rss`,
  `rtprio`, `rttime`, `sigpending`, `stack`) plus `chroot`, with did-you-mean suggestions.
- Per-item values: non-negative integers and `unlimited`/`infinity`/`-1` for resource limits; `nice`
  and `priority` in `[-20, 19]`; `rtprio` in `[0, 99]`; `nonewprivs` in `[0, 1]`; absolute paths for
  `chroot`.
- Cross-checks & warnings: `%`/`%group`/`%:<gid>` restricted to `maxlogins`; `soft > hard` errors
  (including `nice` polarity and `unlimited` vs finite); warnings for duplicate
  `(domain, type, item)` entries, `nofile` above typical `fs.nr_open` (`1048576`), and
  `memlock = "unlimited"` on `*`.

## API

| Export                                                                          | Purpose                                                               |
| ------------------------------------------------------------------------------- | --------------------------------------------------------------------- |
| `lib.limits.mkConfig cfg`                                                       | Validate and render `{ limits, loginLimits, text }`; throws on error. |
| `lib.limits.checkConfig cfg`                                                    | Non-throwing check returning `{ errors, warnings, problems, ... }`.   |
| `lib.limits.checkEntry entry`                                                   | Validate a single limit entry.                                        |
| `lib.limits.evalConfig { modules, specialArgs ? {} }`                           | Evaluate modules with file-location tracking.                         |
| `lib.limits.buildConfig { pkgs, modules?, config?, verify?, name?, fileName? }` | Build `etc/security/limits.conf` and verify syntax.                   |
| `lib.limits.forVersion v`                                                       | Bind library to Linux-PAM schema version `v`.                         |
| `lib.limits.module`                                                             | Reusable module (`limits`, `rules`, `assertions`, `warnings`).        |
| `lib.limits.schema`                                                             | Active schema metadata (`version`, `types`, `items`, `missing`).      |
| `nixosModules.limits`                                                           | NixOS module exposing `typed.limits`.                                 |

## Schemas & testing

```sh
nix flake check
nu limits/schema/update.nu --dry-run
nu limits/tests/differential.nu --schema limits/schema/pam-1.7.4.json
```
