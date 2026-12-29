# Differential test cases: evaluated by typed-openssh.nix and compared against real `sshd -t`.
{ lib }:
let
  ssh = import ../lib { inherit lib; };

  # Render a raw sshd_config text even for invalid cases so `sshd -t` can test
  # the exact same config that typed-openssh.nix rejected.
  mkCase =
    name: cfg: rawText:
    let
      res = ssh.checkConfig cfg;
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
  # --- Valid configs (both typed-openssh.nix and sshd -t must accept) -------------
  (validCase "example-hardened" (import ../examples/hardened.nix))
  (validCase "example-jumphost" (import ../examples/jumphost.nix))

  (validCase "basic-ports-and-listen" {
    Port = [
      22
      2222
    ];
    ListenAddress = [
      "0.0.0.0:22"
      "[::]:2222"
    ];
    AddressFamily = "any";
  })

  (validCase "auth-methods-chains" {
    AuthenticationMethods = [
      "publickey,keyboard-interactive"
      "publickey,password"
    ];
    PubkeyAuthentication = true;
    PubkeyAuthOptions = "touch-required max-pk-ok:4";
  })

  (validCase "durations-and-timeouts" {
    LoginGraceTime = "2m30s";
    ClientAliveInterval = "5m";
    ClientAliveCountMax = 3;
    ChannelTimeout = "session=1h direct-tcpip=15m";
    UnusedConnectionTimeout = "30m";
  })

  (validCase "penalties-full-10.6" {
    PerSourcePenalties = "crash:90s authfail:5s noauth:1s invaliduser:5s grace-exceeded:10s refuseconnection:10s max:10m min:15s max-sources4:65536 max-sources6:65536 overflow:permissive overflow6:deny-all";
    PerSourcePenaltyExemptList = "127.0.0.1/32,::1/128,10.0.0.0/8";
    PerSourceMaxStartups = 10;
    PerSourceNetBlockSize = "24:64";
  })

  (validCase "algorithm-modifiers" {
    Ciphers = "-*cbc";
    MACs = "+hmac-sha2-256-etm@openssh.com";
    KexAlgorithms = "^mlkem768x25519-sha256,mlkem768nistp256-sha256";
    HostKeyAlgorithms = "ssh-ed25519,ssh-mldsa44-ed25519";
    PubkeyAcceptedAlgorithms = "ssh-ed25519,rsa-sha2-512,rsa-sha2-256";
    CASignatureAlgorithms = "ssh-ed25519,ssh-mldsa44-ed25519";
  })

  (validCase "forwarding-and-qos" {
    AllowTcpForwarding = "local";
    AllowStreamLocalForwarding = "remote";
    GatewayPorts = "clientspecified";
    PermitOpen = [
      "127.0.0.1:8080"
      "[::1]:5432"
    ];
    PermitListen = "127.0.0.1:9000";
    PermitTunnel = "point-to-point";
    IPQoS = "ef cs0";
    RekeyLimit = "1G 1h";
    StreamLocalBindMask = "0177";
  })

  (validCase "quoted-paths-and-setenv" {
    ChrootDirectory = "/srv/my chroot";
    AuthorizedKeysFile = [
      "/etc/ssh/my keys/%u"
      ".ssh/authorized_keys"
    ];
    SetEnv = {
      FOO = "bar";
      GREETING = "hello world";
    };
  })

  (validCase "authorized-keys-command-pair" {
    AuthorizedKeysCommand = "/bin/true";
    AuthorizedKeysCommandUser = "nobody";
    AuthorizedPrincipalsCommand = "/bin/true";
    AuthorizedPrincipalsCommandUser = "nobody";
  })

  (validCase "match-blocks-comprehensive" {
    settings.PermitRootLogin = "no";
    matchBlocks = [
      {
        match = "User alice,bob Address !192.0.2.0/24,*";
        settings = {
          AllowTcpForwarding = "yes";
          LogLevel = "VERBOSE";
        };
      }
      {
        match = "LocalPort 2222";
        settings.Banner = "none";
      }
      {
        match = "Invalid-User";
        settings.RefuseConnection = true;
      }
      {
        match = "Version OpenSSH_*";
        settings.WarnWeakCrypto = null;
      }
      {
        match = "All";
        settings.PermitTTY = true;
      }
    ];
  })

  (validCase "agent-socket-path-10.6" {
    AgentSocketPath = "user:.ssh/agent";
    WarnWeakCrypto = true;
    FingerprintHash = "sha256";
  })

  # --- Invalid configs (both typed-openssh.nix and sshd -t must reject) -----------
  (invalidCase "unknown-directive" { PermitRotLogin = "no"; } "PermitRotLogin no\n")
  (invalidCase "bad-port-zero" { Port = 0; } "Port 0\n")
  (invalidCase "bad-port-high" { Port = 70000; } "Port 70000\n")
  (invalidCase "bad-boolean" { PasswordAuthentication = "maybe"; } "PasswordAuthentication maybe\n")
  (invalidCase "bad-permit-root-login" {
    PermitRootLogin = "sometimes";
  } "PermitRootLogin sometimes\n")
  (invalidCase "bad-log-level" { LogLevel = "SUPERLOUD"; } "LogLevel SUPERLOUD\n")
  (invalidCase "bad-syslog-facility" { SyslogFacility = "INVALID"; } "SyslogFacility INVALID\n")
  (invalidCase "bad-cipher" { Ciphers = "rot13-cbc"; } "Ciphers rot13-cbc\n")
  (invalidCase "bad-mac" { MACs = "hmac-md4"; } "MACs hmac-md4\n")
  (invalidCase "bad-kex" { KexAlgorithms = "bogus-kex"; } "KexAlgorithms bogus-kex\n")
  (invalidCase "removed-dsa-10.6" { HostKeyAlgorithms = "ssh-dss"; } "HostKeyAlgorithms ssh-dss\n")
  (invalidCase "bad-max-startups" { MaxStartups = "10:150:100"; } "MaxStartups 10:150:100\n")
  (invalidCase "bad-net-block-size" {
    PerSourceNetBlockSize = "33:128";
  } "PerSourceNetBlockSize 33:128\n")
  (invalidCase "bad-penalty-key" { PerSourcePenalties = "bogus:5s"; } "PerSourcePenalties bogus:5s\n")
  (invalidCase "bad-rsa-size" { RequiredRSASize = -1; } "RequiredRSASize -1\n")
  (invalidCase "bad-channel-timeout" { ChannelTimeout = "session=5x"; } "ChannelTimeout session=5x\n")
  (invalidCase "bad-pubkey-auth-client-only" {
    PubkeyAuthentication = "host-bound";
  } "PubkeyAuthentication host-bound\n")
  (invalidCase "bad-match-negated-keyword" {
    matchBlocks = [
      {
        match = "!Address 192.0.2.0/24";
        settings.PermitTTY = false;
      }
    ];
  } "Match !Address 192.0.2.0/24\n  PermitTTY no\n")
  (invalidCase "bad-ip-qos" { IPQoS = "turbo"; } "IPQoS turbo\n")
  (invalidCase "bad-compression" { Compression = "gzip"; } "Compression gzip\n")
  (invalidCase "bad-gateway-ports" { GatewayPorts = "always"; } "GatewayPorts always\n")
  (invalidCase "bad-forwarding-mode" {
    AllowTcpForwarding = "sometimes";
  } "AllowTcpForwarding sometimes\n")
  (invalidCase "bad-auth-methods" {
    AuthenticationMethods = "magic";
  } "AuthenticationMethods magic\n")
  (invalidCase "auth-cmd-missing-user" {
    AuthorizedKeysCommand = "/bin/true";
  } "AuthorizedKeysCommand /bin/true\n")
  (invalidCase "match-disallowed-port" {
    matchBlocks = [
      {
        match = "User alice";
        settings.Port = 2222;
      }
    ];
  } "Match User alice\n  Port 2222\n")
  (invalidCase "match-disallowed-ciphers" {
    matchBlocks = [
      {
        match = "User alice";
        settings.Ciphers = "aes256-gcm@openssh.com";
      }
    ];
  } "Match User alice\n  Ciphers aes256-gcm@openssh.com\n")
  (invalidCase "match-disallowed-usepam" {
    matchBlocks = [
      {
        match = "User alice";
        settings.UsePAM = true;
      }
    ];
  } "Match User alice\n  UsePAM yes\n")
  (invalidCase "match-unknown-criterion" {
    matchBlocks = [
      {
        match = "Bogus foo";
        settings.PermitTTY = false;
      }
    ];
  } "Match Bogus foo\n  PermitTTY no\n")
  (invalidCase "match-all-combined" {
    matchBlocks = [
      {
        match = "All User alice";
        settings.PermitTTY = false;
      }
    ];
  } "Match All User alice\n  PermitTTY no\n")
]
