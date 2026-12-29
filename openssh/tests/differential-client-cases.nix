# Differential test cases: evaluated by typed-openssh.nix client validator and
# compared against real `ssh -G -F <file> testhost`.
{ lib }:
let
  ssh = import ../lib { inherit lib; };

  mkCase =
    name: cfg: rawText:
    let
      res = ssh.validateClient cfg;
    in
    {
      inherit name;
      text = if rawText != null then rawText else res.text;
      ourValid = res.errors == [ ];
      ourErrors = res.errors;
    };

  validCase = name: cfg: mkCase name cfg null;
  invalidCase =
    name: cfg: rawText:
    mkCase name cfg rawText;
in
[
  # --- Valid configs (both validateClient and `ssh -G -F` must accept) ------
  (validCase "example-client" (import ../examples/client.nix))

  (validCase "multiplexing-and-timeouts" {
    hosts = [
      {
        host = "*";
        settings = {
          ControlMaster = "auto";
          ControlPath = "~/.ssh/cm-%r@%h:%p";
          ControlPersist = "60m";
          ConnectTimeout = 10;
          ServerAliveInterval = 30;
          ServerAliveCountMax = 3;
        };
      }
    ];
  })

  (validCase "forwarding-and-proxy" {
    hosts = [
      {
        host = "app.internal";
        settings = {
          ProxyJump = "user@bastion.example.com:2222";
          LocalForward = [
            "127.0.0.1:8080 127.0.0.1:80"
            "[::1]:5432 127.0.0.1:5432"
          ];
          RemoteForward = "127.0.0.1:9000 127.0.0.1:3000";
          DynamicForward = "127.0.0.1:1080";
          ExitOnForwardFailure = true;
          PermitRemoteOpen = [
            "127.0.0.1:8080"
            "localhost:5432"
          ];
        };
      }
    ];
  })

  (validCase "algorithms-and-10.6-features" {
    settings = {
      Ciphers = "-*cbc";
      MACs = "+hmac-sha2-256-etm@openssh.com";
      KexAlgorithms = "^mlkem768x25519-sha256,mlkem768nistp256-sha256";
      HostKeyAlgorithms = "ssh-ed25519,ssh-mldsa44-ed25519";
      PubkeyAcceptedAlgorithms = "ssh-ed25519,rsa-sha2-512,rsa-sha2-256";
      CASignatureAlgorithms = "ssh-ed25519,ssh-mldsa44-ed25519";
      PubkeyAuthentication = "host-bound";
      ObscureKeystrokeTiming = "interval:20";
      WarnWeakCrypto = "no-pq-kex";
      TCPKeepAlive = "transport";
      VersionAddendum = "custom-client";
    };
    hosts = [
      {
        host = "deprecated.example.com";
        settings.RefuseConnection = "use newhost.example.com instead";
      }
    ];
  })

  (validCase "auth-and-agent" {
    settings = {
      AddKeysToAgent = "confirm 30m";
      PreferredAuthentications = [
        "publickey"
        "keyboard-interactive"
      ];
      IdentityAgent = "SSH_AUTH_SOCK";
      StrictHostKeyChecking = "accept-new";
      UpdateHostKeys = "ask";
      VerifyHostKeyDNS = "ask";
      RequestTTY = "auto";
      SessionType = "default";
      EscapeChar = "^a";
      Tunnel = "point-to-point";
      TunnelDevice = "any:any";
    };
  })

  (validCase "quoted-paths-and-setenv" {
    hosts = [
      {
        host = "work";
        settings = {
          IdentityFile = "~/.ssh/my key";
          SetEnv = {
            COLORTERM = "truecolor";
            GREETING = "hello world";
          };
          SendEnv = [
            "LANG"
            "LC_*"
          ];
        };
      }
    ];
  })

  (validCase "client-match-criteria" {
    matches = [
      {
        match = "host *.example.com !user root";
        settings.Port = 2222;
      }
      {
        match = "originalhost testhost localuser *";
        settings.Compression = false;
      }
      {
        match = "localnetwork 127.0.0.0/8,::1/128";
        settings.IPQoS = "ef cs0";
      }
      {
        match = "tagged prod";
        settings.BatchMode = true;
      }
      {
        match = "version OpenSSH_10.*";
        settings.FingerprintHash = "sha256";
      }
      {
        match = "sessiontype shell";
        settings.VisualHostKey = false;
      }
      {
        match = "command git-*";
        settings.RequestTTY = "no";
      }
      {
        match = "canonical host *.corp.example";
        settings.LogLevel = "INFO";
      }
      {
        match = "final all";
        settings.HashKnownHosts = true;
      }
    ];
  })

  # --- Invalid configs (both validateClient and `ssh -G -F` must reject) ----
  (invalidCase "unknown-directive" { StrictHostKeyCheking = "yes"; } "StrictHostKeyCheking yes\n")
  (invalidCase "bad-port-zero" { Port = 0; } "Port 0\n")
  (invalidCase "bad-port-high" { Port = 70000; } "Port 70000\n")
  (invalidCase "bad-bool" { BatchMode = "maybe"; } "BatchMode maybe\n")
  (invalidCase "bad-strict-host-key" {
    StrictHostKeyChecking = "always";
  } "StrictHostKeyChecking always\n")
  (invalidCase "bad-control-master" { ControlMaster = "sometimes"; } "ControlMaster sometimes\n")
  (invalidCase "bad-control-persist" { ControlPersist = "5x"; } "ControlPersist 5x\n")
  (invalidCase "bad-compression-delayed" { Compression = "delayed"; } "Compression delayed\n")
  (invalidCase "bad-gateway-ports-clientspecified" {
    GatewayPorts = "clientspecified";
  } "GatewayPorts clientspecified\n")
  (invalidCase "bad-pubkey-auth" { PubkeyAuthentication = "magic"; } "PubkeyAuthentication magic\n")
  (invalidCase "bad-request-tty" { RequestTTY = "sometimes"; } "RequestTTY sometimes\n")
  (invalidCase "bad-session-type" { SessionType = "interactive"; } "SessionType interactive\n")
  (invalidCase "bad-obscure-timing" {
    ObscureKeystrokeTiming = "interval:5000";
  } "ObscureKeystrokeTiming interval:5000\n")
  (invalidCase "bad-escape-char" { EscapeChar = "abc"; } "EscapeChar abc\n")
  (invalidCase "bad-tunnel-device" { TunnelDevice = "foo:bar"; } "TunnelDevice foo:bar\n")
  (invalidCase "bad-cipher" { Ciphers = "rot13-cbc"; } "Ciphers rot13-cbc\n")
  (invalidCase "bad-mac" { MACs = "hmac-md4"; } "MACs hmac-md4\n")
  (invalidCase "bad-kex" { KexAlgorithms = "bogus-kex"; } "KexAlgorithms bogus-kex\n")
  (invalidCase "removed-dsa-10.6" { HostKeyAlgorithms = "ssh-dss"; } "HostKeyAlgorithms ssh-dss\n")
  (invalidCase "bad-ip-qos" { IPQoS = "turbo"; } "IPQoS turbo\n")
  (invalidCase "bad-local-forward" { LocalForward = "8080"; } "LocalForward 8080\n")
  (invalidCase "bad-match-criterion" {
    matches = [
      {
        match = "bogus foo";
        settings.Port = 22;
      }
    ];
  } "Match bogus foo\n  Port 22\n")
  (invalidCase "bad-match-all-combined" {
    matches = [
      {
        match = "all host foo";
        settings.Port = 22;
      }
    ];
  } "Match all host foo\n  Port 22\n")
  (invalidCase "bad-match-localnetwork" {
    matches = [
      {
        match = "localnetwork not-a-cidr";
        settings.Port = 22;
      }
    ];
  } "Match localnetwork not-a-cidr\n  Port 22\n")
  (invalidCase "bad-match-localnetwork-negated-entry" {
    matches = [
      {
        match = "localnetwork !10.0.0.0/8";
        settings.Port = 22;
      }
    ];
  } "Match localnetwork !10.0.0.0/8\n  Port 22\n")
  (validCase "match-negated-localnetwork" {
    matches = [
      {
        match = "!localnetwork 10.0.0.0/8";
        settings.ConnectTimeout = 5;
      }
    ];
  })
]
