# Differential test cases: evaluated by typed-docker.nix (v29) and compared
# against real `dockerd --validate --config-file`.
{ lib }:
let
  dk29 = (import ../lib { inherit lib; }).forVersion "29";

  mkCase =
    name: cfg: rawJson:
    let
      res = dk29.checkConfig cfg;
    in
    {
      inherit name;
      json = if rawJson != null then rawJson else res.json;
      ourValid = res.errors == [ ];
      ourErrors = res.errors;
    };

  valid = name: cfg: mkCase name cfg null;
  invalid = name: cfg: mkCase name cfg (builtins.toJSON cfg);
in
[
  # --- Valid daemon.json cases ----------------------------------------------
  (valid "empty" { })
  (valid "example-production" (import ../examples/production.nix))
  (valid "example-hardened" (import ../examples/hardened.nix))

  (valid "networking-and-dns" {
    ip = "::1";
    bip = "172.26.0.1/16";
    fixed-cidr = "172.26.1.0/24";
    dns = [
      "1.1.1.1"
      "2606:4700:4700::1111"
    ];
    dns-search = [ "example.com" ];
    dns-opts = [ "ndots:2" ];
    host-gateway-ips = [ "172.17.0.1" ];
    firewall-backend = "nftables";
    bridge-accept-fwmark = "0x10/0xff";
  })

  (valid "runtimes-and-ulimits" {
    default-runtime = "youki";
    runtimes.youki = {
      path = "/bin/sh";
      runtimeArgs = [ "--debug" ];
    };
    default-ulimits.nofile = {
      Name = "nofile";
      Hard = 65536;
      Soft = 32768;
    };
  })

  (valid "proxies-and-mirrors" {
    proxies = {
      http-proxy = "http://proxy.example.com:8080";
      https-proxy = "https://proxy.example.com:8443";
      no-proxy = "localhost,127.0.0.1";
    };
    registry-mirrors = [ "https://mirror.gcr.io" ];
    labels = [
      "env=prod"
      "tier=web"
    ];
  })

  (valid "nri-and-extensions" {
    nri-opts = {
      enable = true;
      plugin-path = "/opt/nri/plugins";
      plugin-config-path = "/etc/nri/conf.d";
      socket-path = "/var/run/nri/nri.sock";
    };
    extensions = {
      enable = [ "com.example.ext.v1" ];
      dirs = [ "/usr/lib/docker/extensions" ];
    };
  })

  # --- Invalid daemon.json cases (rejected by both typed-docker & dockerd) --
  (invalid "unknown-option" { storage-drivr = "overlay2"; })
  (invalid "removed-in-29-oom-score-adjust" { oom-score-adjust = -500; })
  (invalid "bad-log-level" { log-level = "verbose"; })
  (invalid "bad-log-format" { log-format = "yaml"; })
  (invalid "bad-firewall-backend" { firewall-backend = "pf"; })
  (invalid "bad-ipc-mode" { default-ipc-mode = "host"; })
  (invalid "bad-cgroupns-mode" { default-cgroupns-mode = "other"; })
  (invalid "bad-exec-opt" { exec-opts = [ "foo=bar" ]; })
  (invalid "bad-dns-ip" { dns = [ "not-an-ip" ]; })
  (invalid "bad-fixed-cidr-v6" {
    ipv6 = true;
    fixed-cidr-v6 = "not-a-cidr";
  })
  (invalid "bad-shm-size-int" { default-shm-size = 67108864; })
  (invalid "bad-address-pool-cidr" {
    default-address-pools = [
      {
        base = "not-cidr";
        size = 24;
      }
    ];
  })
  (invalid "bad-ulimit-hard-type" {
    default-ulimits.nofile = {
      Name = "nofile";
      Hard = "bad";
      Soft = 1024;
    };
  })
  (invalid "bad-nri-unknown-key" { nri-opts.bogus = true; })
  (invalid "conflict-embedded-containerd-cri" {
    features.embedded-containerd = true;
    cri-containerd = true;
  })
  (invalid "conflict-host-gateway-ip-and-ips" {
    host-gateway-ip = "1.2.3.4";
    host-gateway-ips = [ "1.2.3.4" ];
  })
  (invalid "bad-registry-mirror-no-scheme" { registry-mirrors = [ "not-a-url" ]; })
  (invalid "bad-host-proto" { hosts = [ "ftp://example.com" ]; })
  (invalid "bad-label-no-equals" { labels = [ "no-equals-sign" ]; })
  (invalid "bad-diagnostic-port" { network-diagnostic-port = 70000; })
  (invalid "negative-mtu" { mtu = -1; })
  (invalid "tlsverify-without-certs" { tlsverify = true; })
  (invalid "extensions-enable-and-disable" {
    extensions = {
      enable = [ "com.example.ext.v1" ];
      disable = [ "com.example.ext.v1" ];
    };
  })
  (invalid "extensions-invalid-id" {
    extensions.enable = [ "com.example.ext" ];
  })
]
