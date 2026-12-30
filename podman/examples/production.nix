# Hardened server Podman configuration with custom runtimes, subnet pools, and
# strict registry rules.
{
  containers = {
    containers = {
      log_driver = "journald";
      log_size_max = 10485760;
      pids_limit = 1024;
      read_only = true;
      oom_score_adj = 500;
      shm_size = "64m";
      umask = "0027";
      tz = "UTC";
      default_sysctls = [ "net.ipv4.ping_group_range=0 0" ];
      default_ulimits = [
        "nofile=4096:8192"
        "nproc=1024:2048"
      ];
    };
    engine = {
      cgroup_manager = "systemd";
      events_logger = "journald";
      database_backend = "sqlite";
      runtime = "crun";
      stop_timeout = 15;
      retry = 3;
      retry_delay = "2s";
      image_default_format = "oci";
      compression_format = "zstd:chunked";
      runtimes = {
        crun = [ "/usr/bin/crun" ];
      };
      runtimes_flags = {
        crun = [ "--systemd-cgroup" ];
      };
    };
    network = {
      network_backend = "netavark";
      firewall_driver = "nftables";
      default_subnet = "10.88.0.0/16";
      default_subnet_pools = [
        {
          base = "10.89.0.0/16";
          size = 24;
        }
      ];
    };
    machine = {
      cpus = 4;
      memory = 4096;
      disk_size = 50;
    };
    farms = {
      default = "prod";
      list = {
        prod = [
          "builder-amd64"
          "builder-arm64"
        ];
      };
    };
  };

  storage = {
    driver = "overlay";
    options.overlay = {
      mountopt = "nodev";
      force_mask = "0755";
    };
  };

  registries = {
    unqualified-search-registries = [ "quay.io" ];
    short-name-mode = "enforcing";
    aliases = {
      alpine = "docker.io/library/alpine";
    };
    registry = [
      {
        prefix = "internal.example.com";
        location = "registry.internal.example.com:5000";
        mirror-by-digest-only = true;
        mirror = [
          {
            location = "cache.internal.example.com:5000";
          }
        ];
      }
      {
        prefix = "legacy.example.com";
        location = "legacy.example.com";
        blocked = true;
      }
    ];
  };
}
