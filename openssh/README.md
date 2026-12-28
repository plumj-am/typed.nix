# openssh.nix

Type-safe, version-aware eval-time validation and generation of OpenSSH `sshd_config`, modeled after [systemd.nix](https://github.com/jmbaur/systemd.nix).

Catch typos, invalid values, unsupported algorithms, disallowed `Match`-block directives, and version mismatches at **Nix evaluation time** — before a broken `sshd_config` ever reaches a server — and optionally verify the rendered file with `sshd -t` at build time.

## Features

- **Version-aware schemas**: Ships schemas for OpenSSH `9.6`, `9.8`, `9.9`, `10.0`, `10.2`, and `10.6` (`schema/openssh-*.json`), with `introducedIn` diagnostics when using directives or `Match` criteria newer than your target version (e.g. `PerSourcePenalties` in 9.8, `RefuseConnection` and `Match Invalid-User` in 9.9, `SshdAuthPath` and `Match Version` in 10.0, `WarnWeakCrypto` in 10.2, `AgentSocketPath` and `ssh-mldsa44-ed25519` in 10.6).
- **Case-insensitive lookup, canonical rendering**: OpenSSH directives and `Match` criteria are matched case-insensitively (`permitrootlogin` -> `PermitRootLogin`) with duplicate-case detection and Levenshtein "did you mean?" suggestions for typos.
- **Rich eval-time parsers**: Validates booleans, ports (`1..65535`), OpenSSH `convtime` durations (`5m`, `1h30m`, `none`), `ListenAddress` (IPv4, `[IPv6]:port`, `rdomain`), `MaxStartups` (`start:rate:full`), `PerSourceMaxStartups`, `PerSourceNetBlockSize`, `PerSourcePenalties`, `ChannelTimeout`, `RekeyLimit`, `IPQoS`, `Subsystem`, `AuthenticationMethods`, `PermitOpen`/`PermitListen`, and crypto algorithm lists (`Ciphers`, `MACs`, `KexAlgorithms`, `HostKeyAlgorithms`, `PubkeyAcceptedAlgorithms`, `CASignatureAlgorithms`) including `+`/`-`/`^` modifiers and `-` wildcards.
- **`Match`-block safety**:
  - Always emits all `Match` blocks **after** all global directives so you can never hit the classic `Match` scoping footgun.
  - Rejects directives that OpenSSH forbids inside `Match` blocks (e.g. `Port`, `ListenAddress`, `HostKey`, `PidFile`, `UsePAM`, `Ciphers`, `MACs`, `KexAlgorithms`, `MaxStartups`).
  - Validates `Match` criteria (`User`, `Group`, `Host`, `LocalAddress`, `LocalPort`, `RDomain`, `Address`, `All`, `Invalid-User`, `Version`, `!` negation, comma-separated patterns) as either strings or Nix attribute sets.
- **Whole-config semantic checks**: Detects duplicate `Port`/`ListenAddress`, `AuthorizedKeysCommand` without `AuthorizedKeysCommandUser`, `Match` blocks after `Match All`, `ChrootDirectory` with non-internal SFTP, and risky `PermitRootLogin = "yes"` + `PasswordAuthentication = true`.
- **Module system & NixOS integration**: Composable `settings`, `matchBlocks`, `assertions`, and `warnings` with file-location tracking (`definitionsWithLocations`), plus `nixosModules.default` that automatically selects the schema matching `config.services.openssh.package`.
- **Build-time `sshd -t` verification**: `buildConfig` generates a temporary ed25519 host key in `$TMPDIR` and runs `sshd -t -f $out -h ...` inside the Nix build sandbox.

## Quick Start

### Pure Nix (`mkConfig` / `checkConfig`)

```nix
let
  ssh = openssh-nix.lib; # defaults to newest schema (10.6)
  cfg = ssh.mkConfig {
    settings = {
      Port = 22;
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      Ciphers = [
        "chacha20-poly1305@openssh.com"
        "aes256-gcm@openssh.com"
      ];
      ChannelTimeout = "session=30m";
      Subsystem.sftp = "internal-sftp";
    };
    matchBlocks = [
      {
        match = { Group = "sftp-only"; };
        settings = {
          ChrootDirectory = "/srv/sftp/%u";
          ForceCommand = "internal-sftp";
          AllowTcpForwarding = "no";
        };
      }
    ];
  };
in
cfg.text
```

### Version Pinning (`forVersion` / `forOpenSSH`)

```nix
let
  ssh96 = openssh-nix.lib.forVersion "9.6";
  sshPkg = openssh-nix.lib.forOpenSSH pkgs.openssh;
in
ssh96.checkConfig {
  settings.RefuseConnection = true;
}
# => errors = [ "RefuseConnection: needs OpenSSH 9.9 or later (validating against 9.6)" ]
```

### Build & Verify Derivation (`buildConfig`)

```nix
openssh-nix.lib.buildConfig {
  inherit pkgs;
  config = import ./examples/hardened.nix;
  verify = true; # runs `sshd -t -f $out` at build time
}
```

### NixOS Module (`nixosModules.default`)

```nix
{
  imports = [ openssh-nix.nixosModules.default ];

  services.openssh.enable = true;

  openssh-nix = {
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      PerSourcePenalties = "crash:90s authfail:5s max:10m min:15s";
    };
    matchBlocks = [
      {
        match = "Invalid-User";
        settings.RefuseConnection = true;
      }
    ];
  };
}
```

## API Reference

| Export | Description |
|---|---|
| `lib.mkConfig cfg` | Validate and render `{ settings, matchBlocks }` (or flat directive attrset) to `{ text, settings, matchBlocks }`, throwing a consolidated report on errors. |
| `lib.checkConfig cfg` | Same validation without throwing; returns `{ errors, warnings, problems, text }`. |
| `lib.evalConfig { modules, specialArgs ? {} }` | Evaluate a list of modules against `lib.module`, returning `{ config, options, text, settings, matchBlocks }`. |
| `lib.buildConfig { pkgs, modules?, config?, openssh?, verify ? true, name? }` | Build a derivation containing `sshd_config` and verify it with `sshd -t`. |
| `lib.forVersion v` | Return the library bound to OpenSSH schema version `v` (e.g. `"9.6"`, `"10.6"`). |
| `lib.forOpenSSH pkg` | Return the library bound to the schema matching `pkg.version`. |
| `lib.module` | Reusable NixOS-style module declaring `settings`, `matchBlocks`, `assertions`, `warnings`. |
| `lib.schema` | Introspection of `{ version, directives, matchCriteria, algorithms, enums, missing }`. |
| `nixosModules.default` | NixOS module exposing `openssh-nix` and wiring validated config into `services.openssh.extraConfig`. |

## Examples & Tests

- [`examples/hardened.nix`](examples/hardened.nix): Hardened production server config.
- [`examples/jumphost.nix`](examples/jumphost.nix): Bastion / jump host with role-based `Match` blocks.
- [`examples/nixos.nix`](examples/nixos.nix): NixOS integration example.
- [`tests/eval.nix`](tests/eval.nix): Pure Nix evaluation test suite.
- [`tests/differential.nu`](tests/differential.nu): Differential test runner comparing `openssh.nix` verdicts against real `sshd -t`.

Run all checks:

```sh
nix flake check
```

Regenerate / live-verify schemas:

```sh
nu schema/generate.nu --verify-live
```
