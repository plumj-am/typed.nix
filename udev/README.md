# typed.udev

Eval-time validator and generator for Linux `udev` rules (`.rules` files).

`services.udev.extraRules` in NixOS takes raw strings, where common mistakes like `=` instead of
`==` on `KERNEL` or `SUBSYSTEM`, invalid `{attr}` usage, or broken `GOTO` targets fail silently or
only show up at boot. `typed.udev` validates keys, operators, attributes, values, and label jumps at
evaluation time and verifies the generated rules with `udevadm verify` at build time.

## Usage

### NixOS

Import `nixosModules.udev` (or `nixosModules.default`) and declare rules under `typed.udev.rules`.

```nix
{
  imports = [ inputs.typed.nixosModules.udev ];

  typed.udev.rules = [
    {
      comment = "Corne v4 keyboard";
      match = {
        KERNEL = "hidraw*";
        SUBSYSTEM = "hidraw";
        ATTRS = {
          idVendor = "4653";
          idProduct = "0004";
        };
      };
      set = {
        MODE = "0660";
        GROUP = "users";
      };
      add.TAG = [ "uaccess" ];
    }
  ];
}
```

### Ordered clauses

When clause order matters (`IMPORT`, `PROGRAM`, `RESULT`, `GOTO`, `LABEL`, `!=`, `-=`, `:=`), use
explicit `clauses`:

```nix
inputs.typed.lib.udev.mkRules [
  {
    clauses = [
      { key = "KERNEL"; op = "=="; value = "nvme*p*"; }
      { key = "IMPORT"; attr = "builtin"; op = "="; value = "blkid"; }
      { key = "ENV"; attr = "ID_FS_TYPE"; op = "=="; value = "ext4"; }
      { key = "OPTIONS"; op = "+="; value = "watch"; }
    ];
    final.MODE = "0660";
  }
]
```

## What it checks

- Keys against `schema/udev.json` (29 active systemd/udev keys, plus migration hints for removed
  keys like `DEVNAME` and `WAIT_FOR`) with spelling suggestions.
- Per-key operator rules (`==`, `!=`, `=`, `+=`, `-=`, `:=`): rejects assignments on match-only keys
  and matches on assign-only keys.
- `{attribute}` rules: required on `ATTR`, `ATTRS`, `ENV`, `SYSCTL`, `SECLABEL`, `CONST`, `IMPORT`;
  forbidden on `KERNEL`, `SUBSYSTEM`, `MODE`, `OWNER`, `GROUP`, `TAG`, `SYMLINK`, `LABEL`, `GOTO`,
  `OPTIONS`; optional on `TEST` and `RUN`.
- Value parsers: `ACTION` enums/alternations, octal `MODE` and `TEST{mode}`,
  `IMPORT{builtin|program|file|db|cmdline|parent}`, `RUN{program|builtin}`, systemd builtin names,
  `CONST{arch|virt}`, `OPTIONS` flags/values (rejecting removed `last_rule`, `ignore_device`,
  `ignore_remove`, `event_timeout`), and quote/backslash escaping.
- Whole-ruleset checks: undefined `GOTO` targets, backwards `GOTO` jumps, duplicate or unused
  `LABEL`s, empty/match-only rules, and deprecated `TAG+="udev-acl"`.

## API

| Export                                                                         | Purpose                                                                           |
| ------------------------------------------------------------------------------ | --------------------------------------------------------------------------------- |
| `lib.udev.mkRules rules`                                                       | Validate and render a list of rules to `{ rules, text }`; throws on error.        |
| `lib.udev.checkRules rules`                                                    | Non-throwing check returning `{ errors, warnings, problems, text }`.              |
| `lib.udev.evalRules { modules, specialArgs ? {} }`                             | Evaluate modules with file-location tracking.                                     |
| `lib.udev.buildRules { pkgs, modules?, rules?, systemd?, verify?, fileName? }` | Build `etc/udev/rules.d/<fileName>` and verify with `udevadm verify`.             |
| `lib.udev.module`                                                              | Reusable module (`rules`, `assertions`, `warnings`).                              |
| `lib.udev.schema`                                                              | Active schema metadata (`keys`, `removedKeys`, `builtins`, `options`, `missing`). |
| `nixosModules.udev`                                                            | NixOS module exposing `typed.udev`.                                               |

## Schemas & testing

```sh
nix flake check
nu udev/schema/generate.nu --verify-live
nu udev/schema/update.nu --dry-run
```
