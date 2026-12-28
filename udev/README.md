# udev.nix

Type-safe, eval-time validation and generation of Linux `udev` rules (`.rules` files) in Nix.

## Features

- **Schema-backed key & operator validation** (`schema/udev.json`, generated and live-verified against `udevadm verify` via `schema/generate.nu`).
- **Operator enforcement**: rejects assignments on match-only keys (`KERNEL`, `SUBSYSTEM`, `ACTION`, `ATTRS`, `DEVPATH`, `DRIVER`, `RESULT`, `TAGS`, `CONST`, `TEST`), rejects matches on assign-only keys (`MODE`, `OWNER`, `GROUP`, `RUN`, `GOTO`, `LABEL`, `OPTIONS`, `SECLABEL`), and enforces exact per-key operators (`==`, `!=`, `=`, `+=`, `-=`, `:=`).
- **`{attribute}` enforcement**: requires `{attr}` on `ATTR`, `ATTRS`, `ENV`, `SYSCTL`, `SECLABEL`, `CONST`, `IMPORT`; forbids `{attr}` on `KERNEL`, `SUBSYSTEM`, `MODE`, `OWNER`, `GROUP`, `TAG`, `SYMLINK`, `LABEL`, `GOTO`, `OPTIONS`; supports optional `{attr}` on `TEST` and `RUN`.
- **Value validation with Levenshtein suggestions**: validates `ACTION` enums (and `|` alternations), octal `MODE` and `TEST{mode}`, `IMPORT{builtin|program|file|db|cmdline|parent}`, `RUN{program|builtin}`, systemd builtin names, `CONST{arch|virt}`, `OPTIONS` flags and key-value pairs, and escapes quotes/backslashes safely.
- **Whole-ruleset semantic checks**: catches undefined `GOTO` targets, backwards `GOTO` jumps, duplicate `LABEL` definitions, unused `LABEL`s, empty / match-only rules, and deprecated `TAG+="udev-acl"` (replaced by `uaccess`).
- **Build-time verification**: `buildRules` builds `etc/udev/rules.d/<fileName>` and verifies it with `udevadm verify --resolve-names=never --no-summary`.
- **NixOS integration**: `nixosModules.default` exposes `udev-nix.{rules,assertions,warnings}` and wires validated rules into `services.udev.extraRules`.

## Quick Start

```nix
let
  udev = inputs.udev-nix.lib;
in
udev.mkRules [
  {
    comment = "Universal Vial rule.";
    match = {
      KERNEL = "hidraw*";
      SUBSYSTEM = "hidraw";
      ATTRS.serial = "*vial:f64c2b3c*";
    };
    set = {
      MODE = "0660";
      GROUP = "users";
    };
    add = {
      TAG = [ "uaccess" ];
    };
  }
]
```

For complex ordered rules (`IMPORT`, `PROGRAM`, `RESULT`, `GOTO`, `LABEL`), use explicit `clauses` (or a raw list of clauses):

```nix
udev.mkRules [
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

## NixOS Module

```nix
{
  imports = [ inputs.udev-nix.nixosModules.default ];

  udev-nix.rules = [
    {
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

## Testing

```sh
nix flake check
nu tests/differential.nu
nu schema/generate.nu --verify-live
```
