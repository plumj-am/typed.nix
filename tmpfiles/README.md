# typed-tmpfiles.nix

Eval-time validator and config generator for `systemd-tmpfiles` (`tmpfiles.d(5)`), with build-time
verification against real `systemd-tmpfiles --dry-run`.

## Features

- Schema extracted directly from nixpkgs `pkgs.systemd.src` (`src/tmpfiles/tmpfiles.c`): all
  `ItemType` codes, modifier flags (`!`, `+`, `-`, `=`, `~`, `^`, `$`, `?`), chattr attribute flags,
  and age-by flags.
- Accepts both structured Nix attribute sets and raw `tmpfiles.d` rule strings.
- Validates per-type modifiers, paths and `%X` specifiers, octal modes (with `~`/`:` prefixes),
  users/groups, systemd timespans (with `~` and `[abcmABCM]+:` prefixes), and type-specific
  arguments (`L`, `b`/`c`, `h`/`H`, `a`/`A`, `t`/`T`, `w`, `C`, base64 `~`, credentials `^`).
- Cross-rule checks for conflicting rules on the same path, duplicate entries, meaningless fields,
  and destructive `D`/`R` rules on `/` or critical system directories.
- NixOS module (`typed.tmpfiles`) forwarding validated rules to `systemd.tmpfiles.rules`, plus
  `checkExisting = true` to validate all raw `config.systemd.tmpfiles.rules` via assertions and
  warnings.

## NixOS Usage

```nix
{
  imports = [ inputs.typed.nixosModules.tmpfiles ];

  typed.tmpfiles = {
    checkExisting = true;
    rules = [
      {
        type = "d";
        path = "/var/lib/myapp";
        mode = "0750";
        user = "myapp";
        group = "myapp";
      }
      {
        type = "L";
        force = true;
        path = "/var/lib/myapp/current";
        argument = "/var/lib/myapp/releases/v1";
      }
      {
        type = "h";
        path = "/var/lib/myapp/db";
        argument = "+C";
      }
    ];
  };
}
```

## Standalone Library

```nix
let
  tmpfiles = inputs.typed.lib.tmpfiles;
in
{
  # Validate without throwing
  checked = tmpfiles.checkRules [ "d /var/lib/app 0750 root root -" ];

  # Validate a single raw rule string
  single = tmpfiles.validateRuleString "L+ /run/app - - - - /run/target";

  # Build and verify with `systemd-tmpfiles --dry-run`
  drv = tmpfiles.buildConfig {
    inherit pkgs;
    rules = import ./examples/server.nix;
  };
}
```

## Schema Updates

```sh
nu tmpfiles/schema/update.nu
nu tmpfiles/schema/update.nu --dry-run
```
