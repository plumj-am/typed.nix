# Differential test cases comparing typed-podman.nix against real `podman`
# and Nushell's TOML parser.
{ lib }:
let
  podman = import ../lib { inherit lib; };

  mkCase =
    {
      name,
      config,
      expectValid ? true,
      expectPodmanReject ? false,
    }:
    let
      checked = podman.checkConfig config;
    in
    {
      inherit name expectValid expectPodmanReject;
      typedValid = checked.errors == [ ];
      typedErrors = checked.errors;
      containersText = checked.containersText;
      storageText = checked.storageText;
      registriesText = checked.registriesText;
    };
in
[
  (mkCase {
    name = "rootless-example";
    config = import ../examples/rootless.nix;
    expectValid = true;
  })
  (mkCase {
    name = "production-example";
    config = import ../examples/production.nix;
    expectValid = true;
  })
  (mkCase {
    name = "minimal-overlay";
    config = {
      containers.engine.cgroup_manager = "systemd";
      storage = {
        driver = "overlay";
        options.overlay.mountopt = "nodev";
      };
      registries = {
        unqualified-search-registries = [ "docker.io" ];
        short-name-mode = "permissive";
      };
    };
    expectValid = true;
  })
  (mkCase {
    name = "bad-pids-limit-type";
    config = {
      containers.containers.pids_limit = "not-an-int";
    };
    expectValid = false;
    expectPodmanReject = true;
  })
  (mkCase {
    name = "bad-storage-driver-type";
    config = {
      storage.driver = 123;
    };
    expectValid = false;
    expectPodmanReject = true;
  })
  (mkCase {
    name = "bad-log-size-max";
    config = {
      containers.containers.log_size_max = 100;
    };
    expectValid = false;
    expectPodmanReject = true;
  })
  (mkCase {
    name = "bad-short-name-mode";
    config = {
      registries.short-name-mode = "bogus";
    };
    expectValid = false;
  })
  (mkCase {
    name = "bad-pull-policy";
    config = {
      containers.engine.pull_policy = "whenever";
    };
    expectValid = false;
    expectPodmanReject = true;
  })
]
