# typed.nix-conf

Eval-time validator and generator for `nix.conf` across CppNix (`2.24`, `2.28`, `2.31`, `2.37`), Lix
(`2.91`, `2.93`), and Determinate Nix (`3.0`).

NixOS and nix-darwin expose `nix.settings` as a freeform attribute set, so misspelled keys, invalid
public keys, unsupported `extra-*` prefixes, and dialect mismatches only show up as runtime warnings
or ignored settings. `typed.nix-conf` catches them at evaluation time and optionally verifies the
rendered file with `nix config show` at build time.

```nix
inputs.typed.lib.nix-conf.mkConfig {
  experimental-feature = [ "flakes" ];
  extra-max-jobs = 4;
}
```

```
error: typed-nix-conf.nix: invalid configuration (checked against nix 2.37):
  - `experimental-feature`: unknown setting; did you mean `experimental-features`?
  - `extra-max-jobs`: `extra-` prefix is not supported for scalar setting `max-jobs`
```

## Usage

### NixOS & nix-darwin

Import `nixosModules.nix-conf` (or `nixosModules.default`) or `darwinModules.nix-conf` (or
`darwinModules.default`) and configure `typed.nix-conf`. The module detects the implementation and
version from `config.nix.package` via `forNix`, forwards validated settings to `nix.settings`, and
wires `includes` / `optionalIncludes` into `nix.extraOptions`.

```nix
{
  imports = [
    inputs.typed.nixosModules.nix-conf
    # or: inputs.typed.darwinModules.nix-conf
  ];

  typed.nix-conf = {
    settings = {
      experimental-features = [ "nix-command" "flakes" ];
      accept-flake-config = true;
      max-jobs = "auto";
      cores = 0;
      sandbox = true;
      min-free = "3G";
    };
    optionalIncludes = [ "/run/secrets/rendered/nix-access-tokens" ];
  };
}
```

### Standalone & dialect selection

```nix
let
  lix = inputs.typed.lib.nix-conf.forImpl "lix" "2.93";
  det = inputs.typed.lib.nix-conf.forImpl "determinate" "3.0";
  auto = inputs.typed.lib.nix-conf.forNix pkgs.nix;
in
auto.buildConfig {
  inherit pkgs;
  settings = {
    experimental-features = [ "nix-command" "flakes" ];
    max-jobs = "auto";
  };
}
```

## What it checks

- Setting names, aliases (`binary-caches` -> `substituters`), and `extra-*` prefixes (rejected on
  non-appendable scalar settings), with spelling suggestions, version hints, and cross-dialect hints
  (e.g. `lazy-trees` in Determinate Nix, `pipe-operator` in Lix).
- Value parsers: `trusted-public-keys` (`<name>:<base64>` with 32-byte Ed25519 length check),
  impl/version-specific `experimental-features`, `sandbox` (`true`/`false`/`relaxed`), `max-jobs`
  (`auto`/uint), sizes (`K`/`M`/`G`/`T`/`P`/`E`), `sandbox-dev-shm-size`, `access-tokens`,
  `builders` (list entries joined with `;`), `store`, `substituters`, `eval-profiler`, `lint-*`,
  `log-format`, and newline-smuggling rejection.
- Whole-config checks: alias/canonical conflicts, duplicate entries across `<name>` and
  `extra-<name>`, gated settings used without enabling their required experimental feature
  (`experimental-features` is emitted first in rendered output), and security warnings
  (`sandbox = false`, `require-sigs = false`, `allow-unsafe-native-code-during-evaluation = true`,
  `trusted-users` containing `*`).

## API

| Export                                                                         | Purpose                                                                                               |
| ------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------- |
| `lib.nix-conf.mkConfig settings`                                               | Validate and render `settings` to `{ settings, text, normalized }`; throws on error.                  |
| `lib.nix-conf.checkConfig settings`                                            | Non-throwing check returning `{ errors, problems, warnings, text, normalized }`.                      |
| `lib.nix-conf.checkSetting name value`                                         | Validate a single setting.                                                                            |
| `lib.nix-conf.evalConfig { modules, specialArgs ? {} }`                        | Evaluate modules with file-location tracking.                                                         |
| `lib.nix-conf.buildConfig { pkgs, modules?, settings?, nix?, verify?, name? }` | Build `nix.conf` and verify with `nix config show`.                                                   |
| `lib.nix-conf.forVersion v`                                                    | Bind library to version `v` of the current implementation.                                            |
| `lib.nix-conf.forImpl impl v`                                                  | Bind library to `(impl, v)` (`"nix"`, `"lix"`, `"determinate"`).                                      |
| `lib.nix-conf.forNix pkg`                                                      | Auto-detect implementation and closest schema from a Nix package.                                     |
| `lib.nix-conf.module`                                                          | Reusable module (`settings`, `includes`, `optionalIncludes`, `assertions`, `warnings`).               |
| `lib.nix-conf.schema`                                                          | Active schema metadata (`impl`, `version`, `settings`, `experimentalFeatures`, `aliases`, `missing`). |
| `nixosModules.nix-conf` / `darwinModules.nix-conf`                             | OS modules exposing `typed.nix-conf`.                                                                 |

## Schemas & testing

```sh
nix flake check
nu nix-conf/tests/differential.nu
nu nix-conf/schema/generate.nu --nix-bin /path/to/nix --output nix-conf/schema/nix-2.37.json
nu nix-conf/schema/update.nu --dry-run
```
