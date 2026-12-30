# Pure Nix eval test suite for typed-podman.nix.
# Returns `[]` when all tests pass, or a list of failure descriptions.
{
  lib,
  pkgs ? null,
}:
let
  podman = import ../lib { inherit lib; };
  rootlessExample = import ../examples/rootless.nix;
  productionExample = import ../examples/production.nix;

  inherit (builtins)
    any
    elem
    length
    ;
  inherit (lib) hasInfix;

  hasErr = substr: cfg: any (hasInfix substr) (podman.checkConfig cfg).errors;
  hasWarn = substr: cfg: any (hasInfix substr) (podman.checkConfig cfg).warnings;
  isOk = cfg: (podman.checkConfig cfg).errors == [ ];
  noWarn = cfg: (podman.checkConfig cfg).warnings == [ ];

  tests = [
    # --- Examples -----------------------------------------------------------
    {
      name = "rootless example is valid with no warnings";
      pass = isOk rootlessExample && noWarn rootlessExample;
    }
    {
      name = "production example is valid with no warnings";
      pass = isOk productionExample && noWarn productionExample;
    }

    # --- containers.conf validation -----------------------------------------
    {
      name = "unknown containers section triggers did-you-mean";
      pass = hasErr "did you mean `engine`" {
        containers.engin = { };
      };
    }
    {
      name = "unknown containers key triggers did-you-mean";
      pass = hasErr "did you mean `pids_limit`" {
        containers.containers.pid_limit = 1024;
      };
    }
    {
      name = "invalid cgroup_manager enum rejected with did-you-mean";
      pass = hasErr "did you mean `systemd`" {
        containers.engine.cgroup_manager = "systemed";
      };
    }
    {
      name = "invalid network_backend rejected (cni removed in Podman 6)";
      pass = hasErr "expected one of netavark" {
        containers.network.network_backend = "cni";
      };
    }
    {
      name = "invalid firewall_driver rejected (iptables removed in Podman 6)";
      pass = hasErr "expected one of nftables, none" {
        containers.network.firewall_driver = "iptables";
      };
    }
    {
      name = "invalid log_size_max between 0 and 8191 rejected";
      pass = hasErr "must be negative (unlimited) or >= 8192" {
        containers.containers.log_size_max = 100;
      };
    }
    {
      name = "log_size_max = -1 accepted";
      pass = isOk {
        containers.containers.log_size_max = -1;
      };
    }
    {
      name = "oom_score_adj out of range rejected";
      pass = hasErr "must be <= 1000" {
        containers.containers.oom_score_adj = 2000;
      };
    }
    {
      name = "invalid ulimit format rejected";
      pass = hasErr "expected `<type>=<soft>[:<hard>]`" {
        containers.containers.default_ulimits = [ "nofile=bad" ];
      };
    }
    {
      name = "invalid dns_servers IP rejected";
      pass = hasErr "expected an IPv4/IPv6 address" {
        containers.containers.dns_servers = [ "999.999.1.1" ];
      };
    }
    {
      name = "invalid umask rejected";
      pass = hasErr "octal umask" {
        containers.containers.umask = "0999";
      };
    }
    {
      name = "invalid default_subnet CIDR rejected";
      pass = hasErr "valid IPv4/IPv6 CIDR" {
        containers.network.default_subnet = "not-a-cidr";
      };
    }
    {
      name = "subnet pool size smaller than base prefix rejected";
      pass = hasErr "cannot be smaller than `base` prefix length" {
        containers.network.default_subnet_pools = [
          {
            base = "10.89.0.0/24";
            size = 16;
          }
        ];
      };
    }
    {
      name = "undeclared runtime in runtimes_flags rejected";
      pass = hasErr "not declared in `engine.runtimes`" {
        containers.engine.runtimes_flags.customrt = [ "--flag" ];
      };
    }
    {
      name = "privileged = true emits security warning";
      pass =
        isOk { containers.containers.privileged = true; }
        && hasWarn "disables container isolation" { containers.containers.privileged = true; };
    }
    {
      name = "both engine.init_path and containers.init_path emits warning";
      pass = hasWarn "engine.init_path" {
        containers = {
          containers.init_path = "/usr/bin/catatonit";
          engine.init_path = "/usr/bin/catatonit";
        };
      };
    }

    # --- storage.conf validation --------------------------------------------
    {
      name = "unknown storage key triggers did-you-mean";
      pass = hasErr "did you mean `driver`" {
        storage.drivr = "overlay";
      };
    }
    {
      name = "invalid storage driver rejected";
      pass = hasErr "expected one of overlay, vfs, btrfs, zfs, overlay2" {
        storage.driver = "aufs";
      };
    }
    {
      name = "storage.driver = vfs emits performance warning";
      pass =
        isOk { storage.driver = "vfs"; } && hasWarn "without copy-on-write" { storage.driver = "vfs"; };
    }
    {
      name = "storage.driver = overlay2 emits deprecation warning";
      pass = hasWarn "deprecated alias" { storage.driver = "overlay2"; };
    }
    {
      name = "nested storage.storage form is normalized identically";
      pass =
        let
          flat = podman.checkConfig {
            storage = {
              driver = "overlay";
              options.overlay.mountopt = "nodev";
            };
          };
          nested = podman.checkConfig {
            storage.storage = {
              driver = "overlay";
              options.overlay.mountopt = "nodev";
            };
          };
        in
        flat.errors == [ ] && nested.errors == [ ] && flat.storageText == nested.storageText;
    }
    {
      name = "storage imagestore == graphroot rejected";
      pass = hasErr "must differ from `storage.graphroot`" {
        storage = {
          graphroot = "/var/lib/containers/storage";
          imagestore = "/var/lib/containers/storage";
        };
      };
    }
    {
      name = "storage overlay invalid boolString rejected";
      pass = hasErr "expected `\"true\"` or `\"false\"`" {
        storage = {
          driver = "overlay";
          options.overlay.ignore_chown_errors = "yes";
        };
      };
    }
    {
      name = "storage mismatched driver options emits warning";
      pass = hasWarn "storage.options.zfs" {
        storage = {
          driver = "overlay";
          options.zfs.fsname = "zroot/containers";
        };
      };
    }

    # --- registries.conf validation -----------------------------------------
    {
      name = "unknown registries key triggers did-you-mean";
      pass = hasErr "did you mean `short-name-mode`" {
        registries.short-name-mod = "enforcing";
      };
    }
    {
      name = "invalid short-name-mode rejected";
      pass = hasErr "expected one of enforcing, permissive, disabled" {
        registries.short-name-mode = "strict";
      };
    }
    {
      name = "short-name-mode = disabled emits warning";
      pass =
        isOk { registries.short-name-mode = "disabled"; }
        && hasWarn "allows unqualified image names" { registries.short-name-mode = "disabled"; };
    }
    {
      name = "insecure registry emits warning";
      pass =
        let
          cfg = {
            registries.registry = [
              {
                location = "localhost:5000";
                insecure = true;
              }
            ];
          };
        in
        isOk cfg && hasWarn "skips TLS verification" cfg;
    }
    {
      name = "registry with prefix but no location (non-wildcard) rejected";
      pass = hasErr "`location` is required when `prefix`" {
        registries.registry = [
          {
            prefix = "example.com/team";
          }
        ];
      };
    }
    {
      name = "registry with wildcard prefix and no location accepted";
      pass = isOk {
        registries.registry = [
          {
            prefix = "*.example.com";
            blocked = true;
          }
        ];
      };
    }
    {
      name = "mirror missing location rejected";
      pass = hasErr "`location` is required on registry mirrors" {
        registries.registry = [
          {
            location = "docker.io";
            mirror = [ { insecure = false; } ];
          }
        ];
      };
    }
    {
      name = "mirror pull-from-mirror conflicts with mirror-by-digest-only";
      pass = hasErr "cannot be set when parent registry has `mirror-by-digest-only = true`" {
        registries.registry = [
          {
            location = "docker.io";
            mirror-by-digest-only = true;
            mirror = [
              {
                location = "mirror.gcr.io";
                pull-from-mirror = "tag-only";
              }
            ];
          }
        ];
      };
    }

    # --- TOML rendering & module system -------------------------------------
    {
      name = "TOML rendering emits expected headers for all three files";
      pass =
        let
          r = podman.checkConfig rootlessExample;
        in
        hasInfix "[containers]" r.containersText
        && hasInfix "[engine]" r.containersText
        && hasInfix "[network]" r.containersText
        && hasInfix "[storage]" r.storageText
        && hasInfix "[storage.options.overlay]" r.storageText
        && hasInfix "[[registry]]" r.registriesText
        && hasInfix "[[registry.mirror]]" r.registriesText;
    }
    {
      name = "evalConfig enforces custom assertions";
      pass =
        let
          ev =
            builtins.tryEval
              (podman.evalConfig {
                modules = [
                  {
                    containers.engine.cgroup_manager = "systemd";
                    assertions = [
                      {
                        assertion = false;
                        message = "custom podman assertion failed";
                      }
                    ];
                  }
                ];
              }).containersText;
        in
        !ev.success;
    }
    {
      name = "evalConfig merges nested settings across multiple modules";
      pass =
        let
          ev = podman.evalConfig {
            modules = [
              { containers.containers.pids_limit = 2048; }
              { containers.containers.log_driver = "journald"; }
              { containers.engine.cgroup_manager = "systemd"; }
            ];
          };
        in
        ev.nixosContainers.containers.pids_limit == 2048
        && ev.nixosContainers.containers.log_driver == "journald"
        && ev.nixosContainers.engine.cgroup_manager == "systemd";
    }
    {
      name = "version parsing extracts major.minor";
      pass = podman.internal.parsePodmanVersion "6.2.1" == "6.2" && elem "6.2" podman.supportedVersions;
    }
  ];

  failures = map (t: t.name) (builtins.filter (t: !t.pass) tests);
in
failures
