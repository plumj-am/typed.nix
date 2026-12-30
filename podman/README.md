# typed-podman.nix

Eval-time validator and TOML generator for Podman / containers configuration (`containers.conf`,
`storage.conf`, and `registries.conf`), with build-time verification against Nushell's TOML parser
and `podman`.

## Supported versions

- Podman `6.2` (extracted from `pkgs.podman.src` Go TOML structs)

## Usage

### NixOS

```nix
{
  imports = [ inputs.typed.nixosModules.podman ];

  virtualisation.podman.enable = true;

  typed.podman = {
    containers = {
      containers = {
        log_driver = "journald";
        pids_limit = 2048;
      };
      engine = {
        cgroup_manager = "systemd";
        events_logger = "journald";
      };
      network = {
        network_backend = "netavark";
        firewall_driver = "nftables";
      };
    };

    storage = {
      driver = "overlay";
      options.overlay.mountopt = "nodev";
    };

    registries = {
      unqualified-search-registries = [ "docker.io" "quay.io" ];
      short-name-mode = "enforcing";
    };
  };
}
```

Validated settings are forwarded to
`virtualisation.containers.{containersConf,storage,registries}.settings`.

### Standalone library

```nix
let
  podman = inputs.typed.lib.podman;
in
podman.buildConfig {
  inherit pkgs;
  config = import ./podman/examples/rootless.nix;
}
```

## Checks & schema updates

```sh
nix flake check
nu podman/schema/update.nu --dry-run
```
