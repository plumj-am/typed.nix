# Pure Nix evaluation tests for typed-docker.nix.
# Returns a list of failed test names; empty list means all tests passed.
{ lib, pkgs }:
let
  dk = import ../lib { inherit lib; };
  dk25 = dk.forVersion "25";
  dk29 = dk.forVersion "29";

  hasError = substr: res: lib.any (e: lib.hasInfix substr e) res.errors;
  hasWarning = substr: res: lib.any (w: lib.hasInfix substr w) res.warnings;

  tests = {
    # --- Schema completeness across all shipped versions --------------------
    schema-versions =
      dk.supportedVersions == [
        "25"
        "29"
      ];
    schema-missing-25 = dk25.schema.missing == [ ];
    schema-missing-29 = dk29.schema.missing == [ ];

    # --- forDocker version resolution ---------------------------------------
    for-docker-29 = (dk.forDocker pkgs.docker).version == "29";
    for-docker-25 = (dk.forDocker { version = "25.0.16"; }).version == "25";
    for-docker-28-clamps = (dk.forDocker { version = "28.3.0"; }).version == "25";
    for-docker-future-clamps = (dk.forDocker { version = "30.0.0"; }).version == "29";

    # --- Examples validate cleanly ------------------------------------------
    example-production =
      let
        r = dk29.checkConfig (import ../examples/production.nix);
      in
      r.errors == [ ] && r.warnings == [ ] && r.json != null;

    example-hardened =
      let
        r = dk29.checkConfig (import ../examples/hardened.nix);
      in
      r.errors == [ ] && r.warnings == [ ] && r.json != null;

    # --- Unknown keys, did-you-mean, and version diagnostics ----------------
    unknown-did-you-mean = hasError "did you mean `storage-driver`" (
      dk29.checkConfig { storage-drivr = "overlay2"; }
    );

    version-introduced-in-29 = hasError "needs Docker 29 or later" (
      dk25.checkConfig { firewall-backend = "nftables"; }
    );

    version-removed-in-29 = hasError "was removed in Docker 29" (
      dk29.checkConfig { oom-score-adjust = -500; }
    );

    oom-score-valid-in-25 = (dk25.checkConfig { oom-score-adjust = -500; }).errors == [ ];

    # --- Primitives, enums, and specialized types ---------------------------
    storage-driver-deprecated-warn = hasWarning "deprecated" (
      dk29.checkConfig { storage-driver = "aufs"; }
    );
    storage-driver-unknown = hasError "did you mean `overlay2`" (
      dk29.checkConfig { storage-driver = "overlay3"; }
    );

    log-driver-builtin = (dk29.checkConfig { log-driver = "journald"; }).errors == [ ];
    log-driver-plugin =
      (dk29.checkConfig { log-driver = "grafana/loki-docker-driver:latest"; }).errors == [ ];
    log-driver-unknown = hasError "unknown log driver" (dk29.checkConfig { log-driver = "bogus"; });

    log-level-case-insensitive = (dk29.checkConfig { log-level = "WARN"; }).errors == [ ];
    log-level-invalid = hasError "expected one of" (dk29.checkConfig { log-level = "verbose"; });

    log-format-valid = (dk29.checkConfig { log-format = "json"; }).errors == [ ];
    log-format-invalid = hasError "expected one of" (dk29.checkConfig { log-format = "yaml"; });

    firewall-backend-valid = (dk29.checkConfig { firewall-backend = "nftables"; }).errors == [ ];
    firewall-backend-invalid = hasError "expected one of" (
      dk29.checkConfig { firewall-backend = "pf"; }
    );

    ipc-mode-invalid = hasError "expected one of" (dk29.checkConfig { default-ipc-mode = "host"; });

    cgroupns-mode-invalid = hasError "expected one of" (
      dk29.checkConfig { default-cgroupns-mode = "other"; }
    );

    # --- Network: IP, CIDR, hosts, mirrors, metrics-addr --------------------
    dns-valid =
      (dk29.checkConfig {
        dns = [
          "1.1.1.1"
          "2606:4700:4700::1111"
        ];
      }).errors == [ ];
    dns-invalid = hasError "not a valid IP address" (dk29.checkConfig { dns = [ "999.1.1.1" ]; });
    dns-leading-zero = hasError "not a valid IP address" (dk29.checkConfig { dns = [ "01.1.1.1" ]; });

    bip-valid = (dk29.checkConfig { bip = "172.26.0.1/16"; }).errors == [ ];
    bip-invalid-prefix = hasError "must be between 0 and 32" (
      dk29.checkConfig { bip = "172.26.0.1/33"; }
    );
    bip-v6-rejected = hasError "expected an IPv4 CIDR" (dk29.checkConfig { bip = "fd00::/64"; });

    fixed-cidr-v6-requires-ipv6 = hasError "requires `ipv6 = true`" (
      dk29.checkConfig { fixed-cidr-v6 = "fd00:1::/64"; }
    );
    bip6-requires-ipv6 = hasError "requires `ipv6 = true`" (
      dk29.checkConfig { bip6 = "fd00:2::1/64"; }
    );
    default-gateway-v6-requires-ipv6 = hasError "requires `ipv6 = true`" (
      dk29.checkConfig { default-gateway-v6 = "fd00:1::1"; }
    );
    ip-accepts-ipv6 = (dk29.checkConfig { ip = "::1"; }).errors == [ ];
    fixed-cidr-v6-with-ipv6 =
      (dk29.checkConfig {
        ipv6 = true;
        fixed-cidr-v6 = "fd00:1::/64";
      }).errors == [ ];

    address-pools-valid =
      (dk29.checkConfig {
        default-address-pools = [
          {
            base = "10.10.0.0/16";
            size = 24;
          }
          {
            base = "fd00:10::/48";
            size = 64;
          }
        ];
      }).errors == [ ];
    address-pools-size-too-small = hasError "must be between base prefix" (
      dk29.checkConfig {
        default-address-pools = [
          {
            base = "10.10.0.0/24";
            size = 16;
          }
        ];
      }
    );
    address-pools-unknown-key = hasError "unknown key" (
      dk29.checkConfig {
        default-address-pools = [
          {
            base = "10.10.0.0/16";
            size = 24;
            extra = true;
          }
        ];
      }
    );

    hosts-valid =
      (dk29.checkConfig {
        hosts = [
          "unix:///var/run/docker.sock"
          "fd://"
        ];
      }).errors == [ ];
    hosts-invalid-proto = hasError "unsupported protocol" (
      dk29.checkConfig { hosts = [ "ftp://example.com" ]; }
    );
    hosts-tcp-unencrypted-warn = hasWarning "unauthenticated remote Docker API" (
      dk29.checkConfig { hosts = [ "tcp://0.0.0.0:2375" ]; }
    );

    mirrors-valid =
      (dk29.checkConfig {
        registry-mirrors = [ "https://mirror.gcr.io" ];
      }).errors == [ ];
    mirrors-missing-scheme = hasError "must use `http://` or `https://`" (
      dk29.checkConfig { registry-mirrors = [ "mirror.gcr.io" ]; }
    );

    insecure-registries-valid-and-warn =
      let
        r = dk29.checkConfig {
          insecure-registries = [
            "registry.local:5000"
            "10.0.0.0/8"
          ];
        };
      in
      r.errors == [ ] && hasWarning "disables TLS verification" r;

    metrics-addr-valid = (dk29.checkConfig { metrics-addr = "127.0.0.1:9323"; }).errors == [ ];
    metrics-addr-v6 = (dk29.checkConfig { metrics-addr = "[::1]:9323"; }).errors == [ ];
    metrics-addr-bad-port = hasError "invalid port" (
      dk29.checkConfig { metrics-addr = "127.0.0.1:99999"; }
    );

    # --- Runtimes, ulimits, mem-bytes, exec-opts, nri, extensions, builder --
    runtimes-youki-valid =
      let
        r = dk29.checkConfig {
          default-runtime = "youki";
          runtimes.youki.path = "/nix/store/0000-youki/bin/youki";
        };
      in
      r.errors == [ ] && r.warnings == [ ];

    runtimes-missing-default = hasError "not defined in `runtimes`" (
      dk29.checkConfig { default-runtime = "youki"; }
    );

    runtimes-cannot-override-runc = hasError "cannot override the built-in `runc`" (
      dk29.checkConfig { runtimes.runc.path = "/bin/runc"; }
    );

    runtimes-cannot-mix-legacy-and-shim = hasError "cannot be combined" (
      dk29.checkConfig {
        runtimes.custom = {
          path = "/usr/bin/custom";
          runtimeType = "io.containerd.custom.v1";
        };
      }
    );

    ulimits-valid =
      (dk29.checkConfig {
        default-ulimits.nofile = {
          Name = "nofile";
          Hard = 65536;
          Soft = 1024;
        };
      }).errors == [ ];

    ulimits-soft-exceeds-hard = hasError "must not exceed `Hard`" (
      dk29.checkConfig {
        default-ulimits.nofile = {
          Name = "nofile";
          Hard = 1024;
          Soft = 65536;
        };
      }
    );

    shm-size-rejects-int = hasError "Docker rejects bare integers" (
      dk29.checkConfig { default-shm-size = 67108864; }
    );
    shm-size-valid-str = (dk29.checkConfig { default-shm-size = "128M"; }).errors == [ ];

    exec-opts-valid =
      (dk29.checkConfig { exec-opts = [ "native.cgroupdriver=systemd" ]; }).errors == [ ];
    exec-opts-invalid-opt = hasError "unknown Linux exec-opt" (
      dk29.checkConfig { exec-opts = [ "foo=bar" ]; }
    );
    exec-opts-invalid-driver = hasError "must be `cgroupfs` or `systemd`" (
      dk29.checkConfig { exec-opts = [ "native.cgroupdriver=bogus" ]; }
    );

    nri-opts-unknown-key = hasError "unknown key" (
      dk29.checkConfig {
        nri-opts = {
          enable = true;
          bogus = 1;
        };
      }
    );

    extensions-overlap = hasError "cannot be in both `enable` and `disable`" (
      dk29.checkConfig {
        extensions = {
          enable = [ "com.example.ext.v1" ];
          disable = [ "com.example.ext.v1" ];
        };
      }
    );

    extensions-invalid-id = hasError "invalid extension id" (
      dk29.checkConfig {
        extensions.enable = [ "com.example.ext" ];
      }
    );

    builder-valid =
      (dk29.checkConfig {
        builder = {
          gc = {
            enabled = true;
            defaultReservedSpace = "10GB";
            policy = [
              {
                all = true;
                reservedSpace = "20GB";
              }
            ];
          };
          entitlements = {
            network-host = false;
            security-insecure = false;
          };
        };
      }).errors == [ ];

    # --- Cross-checks & warnings --------------------------------------------
    tlsverify-missing-certs = hasError "requires `tlscacert`, `tlscert`, `tlskey`" (
      dk29.checkConfig { tlsverify = true; }
    );
    tlsverify-complete =
      (dk29.checkConfig {
        tlsverify = true;
        tlscacert = "/etc/docker/ca.pem";
        tlscert = "/etc/docker/server-cert.pem";
        tlskey = "/etc/docker/server-key.pem";
      }).errors == [ ];

    tls-without-verify-warn = hasWarning "does not authenticate clients" (
      dk29.checkConfig {
        tls = true;
        tlscert = "/etc/docker/server-cert.pem";
        tlskey = "/etc/docker/server-key.pem";
      }
    );

    live-restore-userns-warn = hasWarning "live-restore" (
      dk29.checkConfig {
        live-restore = true;
        userns-remap = "default";
      }
    );

    live-restore-swarm-warn = hasWarning "incompatible with Docker Swarm" (
      dk29.checkConfig {
        live-restore = true;
        swarm-default-advertise-addr = "eth0";
      }
    );

    embedded-containerd-cri-conflict = hasError "cannot both be enabled" (
      dk29.checkConfig {
        features.embedded-containerd = true;
        cri-containerd = true;
      }
    );

    host-gateway-conflict = hasError "must not both be specified" (
      dk29.checkConfig {
        host-gateway-ip = "172.17.0.1";
        host-gateway-ips = [ "172.17.0.1" ];
      }
    );

    labels-conflict = hasError "conflicting values for key" (
      dk29.checkConfig {
        labels = [
          "env=prod"
          "env=dev"
        ];
      }
    );

    # --- Module system & NixOS integration ----------------------------------
    module-eval-merges-lists-and-attrs =
      let
        ev = dk29.evalConfig {
          modules = [
            {
              settings = {
                storage-driver = "overlay2";
                dns = [ "1.1.1.1" ];
                log-opts.max-size = "10m";
              };
            }
            {
              settings = {
                dns = [ "9.9.9.9" ];
                log-opts.max-file = "3";
              };
            }
          ];
        };
      in
      lib.elem "1.1.1.1" ev.settings.dns
      && lib.elem "9.9.9.9" ev.settings.dns
      && builtins.length ev.settings.dns == 2
      && ev.settings.log-opts.max-size == "10m"
      && ev.settings.log-opts.max-file == "3";

    module-assertion-fails =
      let
        ev = lib.evalModules {
          modules = [
            dk29.module
            {
              settings.storage-driver = "overlay2";
              assertions = [
                {
                  assertion = false;
                  message = "custom assertion failed";
                }
              ];
            }
          ];
        };
      in
      ev.config.problems.assertions == [ "custom assertion failed" ];

    nixos-overrides-default-group-and-hosts =
      let
        ev = lib.evalModules {
          modules = [
            (
              { lib, ... }:
              {
                options = {
                  virtualisation.docker.package = lib.mkOption {
                    type = lib.types.raw;
                    default = pkgs.docker;
                  };
                  virtualisation.docker.daemon.settings = lib.mkOption {
                    type = lib.types.attrsOf lib.types.anything;
                    default = { };
                  };
                  assertions = lib.mkOption {
                    type = lib.types.listOf lib.types.raw;
                    default = [ ];
                  };
                };
                config.virtualisation.docker.daemon.settings = {
                  group = "docker";
                  hosts = [ "fd://" ];
                };
              }
            )
            ../nixos/module.nix
            {
              _module.args.pkgs = pkgs;
              typed.docker.settings = {
                group = "wheel";
                hosts = [ "unix:///var/run/docker.sock" ];
              };
            }
          ];
        };
      in
      ev.config.virtualisation.docker.daemon.settings.group == "wheel"
      && ev.config.virtualisation.docker.daemon.settings.hosts == [ "unix:///var/run/docker.sock" ];
  };

  failed = lib.filter (name: !tests.${name}) (builtins.attrNames tests);
in
failed
