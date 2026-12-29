# typed.openssh

Eval-time validator and generator for OpenSSH `sshd_config`, covering OpenSSH 9.6 through 10.6.

NixOS accepts arbitrary keys and strings in `services.openssh.settings` and `extraConfig` and hands
them to `sshd` at activation time. `typed.openssh` checks directives, values, `Match` blocks, and
version compatibility during Nix evaluation, and optionally runs `sshd -t` at build time.

```nix
inputs.typed.lib.openssh.mkConfig {
  settings = {
    PermitRootLogin = "no";
    Port = 70000;
    PasswrodAuthentication = false;
  };
}
```

```
error: typed-openssh.nix: invalid sshd_config (checked against OpenSSH 10.6):
  - PasswrodAuthentication: unknown directive; did you mean `PasswordAuthentication`?
  - Port: `70000`: expected an integer from 1 to 65535
```

## Usage

### NixOS

Import `nixosModules.openssh` (or `nixosModules.default`) and declare settings under
`typed.openssh`. The module matches the schema against `config.services.openssh.package`
automatically, emits global directives before other `extraConfig` entries, and appends `Match`
blocks after them.

```nix
{
  imports = [ inputs.typed.nixosModules.openssh ];

  services.openssh.enable = true;

  typed.openssh = {
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      PerSourcePenalties = "crash:90s authfail:5s max:10m min:15s";
      Subsystem.sftp = "internal-sftp";
    };
    matchBlocks = [
      {
        match = "Invalid-User";
        settings.RefuseConnection = true;
      }
      {
        match = {
          Group = "sftp-only";
        };
        settings = {
          ChrootDirectory = "/srv/sftp/%u";
          ForceCommand = "internal-sftp";
          AllowTcpForwarding = "no";
        };
      }
    ];
  };
}
```

### Standalone

```nix
let
  ssh = inputs.typed.lib.openssh.forOpenSSH pkgs.openssh;
in
ssh.buildConfig {
  inherit pkgs;
  config = import ./openssh/examples/hardened.nix;
  verify = true; # runs `sshd -t` in the build sandbox
}
```

Use `forVersion "9.6"` to pin a specific OpenSSH schema (`9.6`, `9.8`, `9.9`, `10.0`, `10.2`,
`10.6`).

## What it checks

- Directive names (case-insensitive, rendered in canonical case) with spelling suggestions and
  `introducedIn` version hints.
- Per-directive value parsers: booleans, ports, `convtime` durations, byte sizes, `ListenAddress`,
  `MaxStartups`, `PerSourceMaxStartups`, `PerSourceNetBlockSize`, `PerSourcePenalties`,
  `ChannelTimeout`, `RekeyLimit`, `IPQoS`, `Subsystem`, `SetEnv`, `AuthenticationMethods`,
  `PermitOpen`/`PermitListen`, and algorithm lists (`Ciphers`, `MACs`, `KexAlgorithms`,
  `HostKeyAlgorithms`, `PubkeyAcceptedAlgorithms`, `CASignatureAlgorithms`) including `+`/`-`/`^`
  modifiers and `-` wildcards.
- Automatic quoting of paths and `SetEnv` values containing whitespace, plus newline-smuggling
  rejection.
- `Match` criteria (`User`, `Group`, `Host`, `LocalAddress`, `LocalPort`, `RDomain`, `Address`,
  `All`, `Invalid-User`, `Version`), `!` pattern negation, per-version Match-block directive
  eligibility, and rendering all `Match` blocks after global settings.
- Whole-config checks: duplicate `Port`/`ListenAddress`, `AuthorizedKeysCommand` without
  `AuthorizedKeysCommandUser`, blocks after `Match All`, `ChrootDirectory` with non-internal SFTP,
  and `PermitRootLogin = "yes"` with `PasswordAuthentication = true`.

## API

| Export                                                                                | Purpose                                                                                              |
| ------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| `lib.openssh.mkConfig cfg`                                                            | Validate and render `{ settings, matchBlocks }` (or flat attrset); throws on error.                  |
| `lib.openssh.checkConfig cfg`                                                         | Non-throwing check returning `{ errors, warnings, problems, text, globalText, blocksText }`.         |
| `lib.openssh.evalConfig { modules, specialArgs ? {} }`                                | Evaluate modules with file-location tracking.                                                        |
| `lib.openssh.buildConfig { pkgs, modules?, config?, openssh?, verify ? true, name? }` | Build `sshd_config` and verify with `sshd -t`.                                                       |
| `lib.openssh.forVersion v`                                                            | Bind library to schema version `v`.                                                                  |
| `lib.openssh.forOpenSSH pkg`                                                          | Bind library to the schema matching `pkg.version`.                                                   |
| `lib.openssh.module`                                                                  | Reusable module (`settings`, `matchBlocks`, `assertions`, `warnings`).                               |
| `lib.openssh.schema`                                                                  | Active schema metadata (`version`, `directives`, `matchCriteria`, `algorithms`, `enums`, `missing`). |
| `nixosModules.openssh`                                                                | NixOS module exposing `typed.openssh`.                                                               |

## Schemas & testing

```sh
nix flake check
nu openssh/schema/generate.nu --verify-live
nu openssh/schema/update.nu --dry-run
```
