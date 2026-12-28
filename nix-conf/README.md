# nix.conf.nix

Type-safe, version- and implementation-aware **eval-time validation and generation of `nix.conf`** for Nix, modeled after [systemd.nix](https://github.com/DeterminateSystems/systemd.nix).

Catch typos, invalid Ed25519 public keys, unsupported `extra-*` prefixes, conflicting aliases, missing experimental feature gates, and cross-dialect mismatches (CppNix vs. Lix vs. Determinate Nix) **before** you switch your system.

## Features

- **Multi-implementation & versioned schemas**:
  - **CppNix**: `2.24`, `2.28`, `2.31`, `2.37` (extracted live via `schema/generate.nu`)
  - **Lix**: `2.91`, `2.93` (including `repl-overlays`, `log-format`, `pipe-operator`, `lix-custom-sub-commands`)
  - **Determinate Nix**: `3.0` (including `lazy-trees`, `parallel-eval`, `eval-cores`, `flakehub-cache-server`)
- **Actionable diagnostics**:
  - Levenshtein "did you mean?" suggestions for setting names and experimental features.
  - Cross-version hints (e.g. `eval-profiler` on Nix 2.24 → *"requires CppNix 2.28 or later"*).
  - Cross-dialect hints (e.g. `lazy-trees` on CppNix → *"available in Determinate Nix 3.0"*; `pipe-operator` on CppNix → *"available in Lix 2.91+"*).
- **Rich value parsers**:
  - `trusted-public-keys` validates `<name>:<base64>` and verifies exact 32-byte Ed25519 decoded key length.
  - `experimental-features` validated against the exact feature set of the target implementation/version.
  - `sandbox` (`true`/`false`/`relaxed`), `max-jobs` (`auto`/uint), sizes (`K`/`M`/`G`/`T`/`P`/`E`), `sandbox-dev-shm-size` (`50%`, `2G`), `access-tokens` (`host=token` or attrset), `builders`, `store`, `substituters`, `eval-profiler`, `lint-*`, `log-format`, and newline-smuggling prevention.
- **Whole-config semantic checks**:
  - Rejects `extra-*` on non-appendable scalar settings (e.g. `extra-max-jobs`).
  - Warns when both `<name>` and `extra-<name>` are set in the same config.
  - Errors when both an alias and its canonical name are set (e.g. `substituters` + `binary-caches`).
  - Errors when a gated setting is used without enabling its required experimental feature (e.g. `accept-flake-config = true` without `flakes`, `auto-allocate-uids = true` without `auto-allocate-uids`, `impure-env` without `configurable-impure-env`, `use-cgroups = true` without `cgroups` on versions where it is gated).
  - Security warnings for `sandbox = false`, `require-sigs = false`, `allow-unsafe-native-code-during-evaluation = true`, and `trusted-users` containing `*`.
- **Module system & OS integration**:
  - `evalConfig` with `definitionsWithLocations` file-path tracking in error reports.
  - `nixosModules.default` and `darwinModules.default` with automatic `forNix config.nix.package` detection.
  - `buildConfig` with optional build-time verification via `NIX_USER_CONF_FILES=$out nix show-config`.

## Quick Start

### Standalone

```nix
let
  nixConf = inputs.nix-conf-nix.lib;
  cfg = nixConf.mkConfig {
    experimental-features = [ "nix-command" "flakes" ];
    accept-flake-config = true;
    max-jobs = "auto";
    cores = 0;
    sandbox = true;
    substituters = [ "https://cache.nixos.org" ];
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    ];
  };
in
cfg.text
```

### NixOS / nix-darwin

```nix
{
  imports = [
    inputs.nix-conf-nix.nixosModules.default
    # or: inputs.nix-conf-nix.darwinModules.default
  ];

  nix-conf.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    max-jobs = "auto";
    sandbox = true;
  };
}
```

### Targeting Another Implementation or Version

```nix
let
  lix = inputs.nix-conf-nix.lib.forImpl "lix" "2.93";
  det = inputs.nix-conf-nix.lib.forImpl "determinate" "3.0";
  old = inputs.nix-conf-nix.lib.forVersion "2.24";
  auto = inputs.nix-conf-nix.lib.forNix pkgs.nix;
in
...
```

## Public API (`flake.lib`)

| Function / Attr | Description |
|---|---|
| `mkConfig settings` | Validates `settings` and returns `{ settings, text, normalized }`, throwing a consolidated report on errors. |
| `checkConfig settings` | Non-throwing validation returning `{ errors, problems, warnings, text, normalized }`. |
| `checkSetting name value` | Validates a single setting. |
| `evalConfig { modules, specialArgs ? {} }` | Evaluates `nix.conf.nix` modules with file-location tracking and returns `{ config, options, settings, text, normalized }`. |
| `buildConfig { pkgs, modules ? null, settings ? null, nix ? pkgs.nix, verify ? true, name ? "nix.conf" }` | Builds a `nix.conf` derivation and optionally verifies it with `nix show-config`. |
| `forVersion version` | Returns the library targeting another version of the current implementation. |
| `forImpl impl version` | Returns the library targeting `(impl, version)` (`"nix"`, `"lix"`, `"determinate"`; `version = null` selects latest). |
| `forNix nixPkg` | Auto-detects implementation and closest supported version from a Nix package. |
| `module` | The NixOS-style module (`settings`, `assertions`, `warnings`). |
| `schema` | Introspection of the active schema (`impl`, `version`, `settings`, `experimentalFeatures`, `aliases`, `missing`). |

## Generating Schemas

Extract a fresh schema directly from any `nix` binary:

```bash
./schema/generate.nu --nix-bin /path/to/nix --output schema/nix-2.37.json
```

## Running Tests

```bash
# Pure Nix eval tests + verified buildConfig derivation
nix flake check

# Differential tests against the local `nix` binary
nu tests/differential.nu
```
