# Typical rootless workstation Podman configuration.
{
  containers = {
    containers = {
      log_driver = "journald";
      pids_limit = 2048;
      tz = "local";
      default_ulimits = [ "nofile=1024:2048" ];
      dns_servers = [
        "1.1.1.1"
        "9.9.9.9"
      ];
      init = true;
    };
    engine = {
      cgroup_manager = "systemd";
      events_logger = "journald";
      runtime = "crun";
      pull_policy = "missing";
      compose_warning_logs = false;
    };
    network = {
      network_backend = "netavark";
      default_rootless_network_cmd = "pasta";
      firewall_driver = "nftables";
    };
    secrets = {
      driver = "file";
    };
  };

  storage = {
    driver = "overlay";
    options.overlay = {
      mountopt = "nodev,metacopy=on";
      ignore_chown_errors = "true";
    };
  };

  registries = {
    unqualified-search-registries = [
      "docker.io"
      "quay.io"
      "ghcr.io"
    ];
    short-name-mode = "enforcing";
    registry = [
      {
        prefix = "docker.io";
        location = "docker.io";
        mirror = [
          {
            location = "mirror.gcr.io";
            pull-from-mirror = "all";
          }
        ];
      }
    ];
  };
}
