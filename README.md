# typed.nix

Eval-time validators and config generators for NixOS and nix-darwin, modeled after
[systemd.nix](https://github.com/lucperkins/systemd.nix).

Each module checks directives, values, version compatibility, and cross-setting invariants during
Nix evaluation (before a broken config reaches activation) and verifies generated output against the
real upstream binary at build time where available.

## Modules

| Module                         | Target                                                              | NixOS / Darwin option | Build-time verifier              |
| ------------------------------ | ------------------------------------------------------------------- | --------------------- | -------------------------------- |
| [openssh](openssh/README.md)   | OpenSSH `sshd_config` (`9.6`–`10.6`)                                | `typed.openssh`       | `sshd -t`                        |
| [nix-conf](nix-conf/README.md) | `nix.conf` (CppNix, Lix, Determinate Nix)                           | `typed.nix-conf`      | `nix config show`                |
| [postgres](postgres/README.md) | PostgreSQL `postgresql.conf` & `pg_hba.conf` (`14`–`18`)            | `typed.postgres`      | `postgres` / `pg_hba_file_rules` |
| [udev](udev/README.md)         | Linux `udev` `.rules` files                                         | `typed.udev`          | `udevadm verify`                 |
| [sysctl](sysctl/README.md)     | `boot.kernel.sysctl` & `boot.kernelParams` (`6.6`–`7.3`)            | `typed.sysctl`        | `sysctl.d` syntax + `/proc/sys`  |
| [podman](podman/README.md)     | Podman `containers.conf`, `storage.conf`, `registries.conf` (`6.2`) | `typed.podman`        | TOML parser + `podman`           |

## Usage

### NixOS

Import `nixosModules.default` to enable all modules (each is a no-op until configured under
`typed.<name>`), or import individual modules such as `nixosModules.openssh`:

```nix
{
  imports = [ inputs.typed.nixosModules.default ];

  typed.openssh.settings = {
    PermitRootLogin = "no";
    PasswordAuthentication = false;
  };

  typed.nix-conf.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    max-jobs = "auto";
  };

  typed.sysctl.sysctl."kernel.sysrq" = 0;
}
```

### nix-darwin

```nix
{
  imports = [ inputs.typed.darwinModules.default ];

  typed.nix-conf.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    max-jobs = "auto";
  };
}
```

### Standalone libraries

Each sub-library is exported under `lib`:

```nix
inputs.typed.lib.openssh
inputs.typed.lib.nix-conf
inputs.typed.lib.postgres
inputs.typed.lib.udev
inputs.typed.lib.sysctl
inputs.typed.lib.podman
```

## Checks & schema updates

```sh
# Run all eval, build, and differential checks
nix flake check

# Dry-run schema updates against the flake's nixpkgs input
nu schema/update.nu --dry-run

# Update a single module's schemas
nu schema/update.nu --only [ postgres ]
```
