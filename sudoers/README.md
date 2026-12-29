# typed.sudoers

Eval-time validator and generator for `sudoers` configuration (`Defaults`, aliases, and privilege
rules).

`security.sudo.extraConfig` in NixOS and nix-darwin takes raw strings, where typos in `Defaults`
options, wrong value types, invalid alias names, or undefined alias references only surface when
`visudo` runs at build time. `typed.sudoers` validates `Defaults`, `User_Alias`, `Runas_Alias`,
`Host_Alias`, `Cmnd_Alias`, and privilege rules at evaluation time and verifies generated output
with `visudo --check --strict`.

## Usage

### NixOS / nix-darwin

Import `nixosModules.sudoers` (or `nixosModules.default`, or `darwinModules.sudoers` on nix-darwin)
and configure `typed.sudoers`:

```nix
{
  imports = [ inputs.typed.nixosModules.sudoers ];

  typed.sudoers = {
    defaults = {
      pwfeedback = true;
      lecture = false;
      timestamp_timeout = 0;
      env_keep.add = [ "DISPLAY" "EDITOR" "PATH" ];
      ":%wheel".requiretty = false;
    };

    aliases.commands.SYSTEMCTL = [
      "/run/current-system/sw/bin/systemctl status *"
      "/run/current-system/sw/bin/systemctl restart *"
    ];

    rules = [
      {
        users = [ "%wheel" ];
        hosts = "ALL";
        runAs = "ALL:ALL";
        commands = [ "ALL" ];
      }
      {
        users = [ "ops" ];
        hosts = "ALL";
        runAs = "root";
        tags = [ "NOPASSWD" ];
        commands = [ "SYSTEMCTL" ];
      }
    ];
  };
}
```

## What it checks

- `Defaults` options against `schema/sudo-1.9.17.json` (extracted from `pkgs.sudo` `def_data.in`,
  163 options) with spelling suggestions:
   - Types: `flag`, `int`, `uint`, `str` (with `T_PATH` / `T_CHPATH` checks), `list`, `mode`,
     `logfac`, `logpri`, `tuple`, `timespec`, `timeout`, `rlimit`.
   - Negated options (`!flag` / `option = false`) only when allowed by sudo (`T_FLAG` / `T_BOOL`).
   - List operators (`set`, `add` -> `+=`, `remove` -> `-=`) restricted to `T_LIST` options.
   - Global and scoped `Defaults`: `@host`, `:user`, `!cmnd`, `>runas`.
- Aliases (`User_Alias`, `Runas_Alias`, `Host_Alias`, `Cmnd_Alias`):
   - Enforces `[A-Z][A-Z0-9_]*` naming and rejects reserved keywords.
   - Rejects undefined alias references in rules and alias definitions, and detects circular alias
     references.
- Privilege rules: `users`, `hosts`, `runAs` (`"ALL:ALL"` or `{ users, groups }`), `tags`
  (`NOPASSWD`, `PASSWD`, `SETENV`, `NOEXEC`, `LOG_INPUT`, `LOG_OUTPUT`, etc.), and `commands`.
- Cross-checks and warnings:
   - Warns on `NOPASSWD: ALL` (direct or via `Cmnd_Alias`).
   - Warns on duplicate or conflicting `Defaults` in the same scope.
   - Warns on undefined alias references in scoped `Defaults`.
   - Rejects newlines and carriage returns in all rendered values.

## API

| Export                                                                | Purpose                                                                     |
| --------------------------------------------------------------------- | --------------------------------------------------------------------------- |
| `lib.sudoers.mkConfig cfg`                                            | Validate and render to `{ config, text, warnings }`; throws on err.         |
| `lib.sudoers.checkConfig cfg`                                         | Non-throwing check returning `{ problems, errors, warnings, text }`.        |
| `lib.sudoers.evalConfig { modules, specialArgs ? {} }`                | Evaluate modules with file-location tracking.                               |
| `lib.sudoers.buildConfig { pkgs, config?, modules?, sudo?, verify? }` | Write sudoers file and verify with `visudo --check --strict`.               |
| `lib.sudoers.module`                                                  | Reusable module (`defaults`, `aliases`, `rules`, `assertions`, `warnings`). |
| `lib.sudoers.schema`                                                  | Schema metadata (`version`, `scopes`, `tags`, `enums`, `defaults`).         |
| `nixosModules.sudoers` / `darwinModules.sudoers`                      | NixOS and nix-darwin modules exposing `typed.sudoers`.                      |

## Schemas & testing

```sh
nix flake check
nu sudoers/schema/update.nu --dry-run
```
