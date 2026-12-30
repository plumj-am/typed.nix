# typed.nix

Eval-time validators and config generators for NixOS and nix-darwin, modeled after
[systemd.nix](https://github.com/lucperkins/systemd.nix).

Each module checks directives, values, version compatibility, and cross-setting invariants during
Nix evaluation (before a broken config reaches activation) and verifies generated output against the
real upstream binary at build time where available.

## Modules

| Module                           | Target                                                              | NixOS / Darwin option | Build-time verifier              |
| -------------------------------- | ------------------------------------------------------------------- | --------------------- | -------------------------------- |
| [openssh](openssh/README.md)     | OpenSSH `sshd_config` & `ssh_config` (`9.6`–`10.6`)                 | `typed.openssh`       | `sshd -t` / `ssh -G -F`          |
| [nix-conf](nix-conf/README.md)   | `nix.conf` (CppNix, Lix, Determinate Nix)                           | `typed.nix-conf`      | `nix config show`                |
| [postgres](postgres/README.md)   | PostgreSQL `postgresql.conf` & `pg_hba.conf` (`14`–`18`)            | `typed.postgres`      | `postgres` / `pg_hba_file_rules` |
| [udev](udev/README.md)           | Linux `udev` `.rules` files                                         | `typed.udev`          | `udevadm verify`                 |
| [sysctl](sysctl/README.md)       | `boot.kernel.sysctl` & `boot.kernelParams` (`6.6`–`7.3`)            | `typed.sysctl`        | `sysctl.d` syntax + `/proc/sys`  |
| [sudoers](sudoers/README.md)     | `sudoers` `Defaults`, aliases, and rules (`1.9.17`)                 | `typed.sudoers`       | `visudo --check --strict`        |
| [gitconfig](gitconfig/README.md) | Git `gitconfig` (`2.56`)                                            | `typed.gitconfig`     | `git config --file --list`       |
| [docker](docker/README.md)       | Docker `daemon.json` (`25`, `29`)                                   | `typed.docker`        | `jq` + `dockerd --validate`      |
| [forgejo](forgejo/README.md)     | Forgejo `app.ini` (`15`, `17`)                                      | `typed.forgejo`       | `forgejo doctor check --list`    |
| [limits](limits/README.md)       | PAM `limits.conf` (`security.pam.loginLimits`)                      | `typed.limits`        | `limits.conf` + `pam_limits.c`   |
| [fstab](fstab/README.md)         | Linux `/etc/fstab` & `fileSystems.<name>.options`                   | `typed.fstab`         | `findmnt --verify`               |
| [nginx](nginx/README.md)         | Nginx `nginx.conf` (`1.30`–`1.31`)                                  | `typed.nginx`         | `nginx -t`                       |
| [nftables](nftables/README.md)   | `networking.nftables.ruleset` (`1.1.7`)                             | `typed.nftables`      | `nft --check` (via LKL)          |
| [valkey](valkey/README.md)       | Valkey / Redis `valkey.conf` (`9.2`)                                | `typed.valkey`        | `valkey-server`                  |
| [tmux](tmux/README.md)           | `tmux.conf` options & keybindings (`3.8`)                           | `typed.tmux`          | `tmux source-file`               |
| [podman](podman/README.md)       | Podman `containers.conf`, `storage.conf`, `registries.conf` (`6.2`) | `typed.podman`        | TOML parser + `podman`           |
| [wireguard](wireguard/README.md) | WireGuard `wg-quick` & `networking.wireguard`                       | `typed.wireguard`     | `wg-quick strip` + `wg setconf`  |
| [tmpfiles](tmpfiles/README.md)   | `systemd-tmpfiles` (`tmpfiles.d(5)`)                                | `typed.tmpfiles`      | `systemd-tmpfiles --dry-run`     |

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

  typed.openssh.client.settings.StrictHostKeyChecking = "accept-new";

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
inputs.typed.lib.sudoers
inputs.typed.lib.gitconfig
inputs.typed.lib.docker
inputs.typed.lib.forgejo
inputs.typed.lib.limits
inputs.typed.lib.fstab
inputs.typed.lib.nginx
inputs.typed.lib.nftables
inputs.typed.lib.valkey
inputs.typed.lib.tmux
inputs.typed.lib.podman
inputs.typed.lib.wireguard
inputs.typed.lib.tmpfiles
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
