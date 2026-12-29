# typed-docker.nix

Eval-time validation and generation for Docker `daemon.json` (`25`, `29`), verified at build time
with `jq` and `dockerd --validate --config-file`.

## NixOS usage

```nix
{ pkgs, lib, ... }:
{
  imports = [ inputs.typed.nixosModules.docker ];

  typed.docker.settings = {
    storage-driver = "overlay2";
    live-restore = true;
    log-driver = "json-file";
    log-opts = {
      max-size = "10m";
      max-file = "3";
    };
    default-runtime = "youki";
    runtimes.youki.path = lib.getExe pkgs.youki;
  };
}
```

Validated settings are forwarded to `virtualisation.docker.daemon.settings`, checked against the
major version of `virtualisation.docker.package`.

## Standalone library

```nix
let
  docker = inputs.typed.lib.docker;
in
{
  # Pure eval check (does not throw)
  check = docker.checkConfig { storage-driver = "overlay2"; };

  # Build and verify with `jq` + `dockerd --validate --config-file`
  daemonJson = docker.buildConfig {
    inherit pkgs;
    config = import ./examples/production.nix;
  };
}
```

## What is validated

- **Version-aware schema**: generated from Moby's `daemon/config/{config,config_linux}.go` and
  `registry/config.go`, with `did-you-mean` suggestions and `introducedIn` / `removedIn`
  diagnostics across Docker 25 and 29.
- **Types and formats**: IPv4/IPv6 addresses, CIDRs (`bip`, `bip6`, `fixed-cidr`,
  `fixed-cidr-v6`), `default-address-pools`, `runtimes`, `default-ulimits`, `builder`,
  `extensions`, `nri-opts`, `proxies`, `exec-opts`, `hosts`, `registry-mirrors`,
  `insecure-registries`, `default-shm-size` (rejects bare integers), `log-level`, `log-format`,
  `firewall-backend`, `default-ipc-mode`, `default-cgroupns-mode`, `labels`, `metrics-addr`,
  `min-api-version`, and `bridge-accept-fwmark`.
- **Cross-checks and warnings**: `tlsverify`/`tls` without certificates, `fixed-cidr-v6` without
  `ipv6 = true`, `default-runtime` not defined in `runtimes`, `features.embedded-containerd` +
  `cri-containerd` conflict, `host-gateway-ip` + `host-gateway-ips` conflict, `live-restore`
  warnings with `userns-remap` / Swarm options, `insecure-registries`, deprecated options, and
  unauthenticated `tcp://` listeners.

## Updating schemas

```sh
nu docker/schema/update.nu --dry-run
nu docker/schema/update.nu
```
