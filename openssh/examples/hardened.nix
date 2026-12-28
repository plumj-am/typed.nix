# Hardened production OpenSSH server configuration (OpenSSH 10.6+).
{
  settings = {
    Port = 22;
    AddressFamily = "any";
    ListenAddress = [
      "0.0.0.0:22"
      "[::]:22"
    ];

    # Authentication
    PermitRootLogin = "no";
    PubkeyAuthentication = true;
    PasswordAuthentication = false;
    KbdInteractiveAuthentication = false;
    PermitEmptyPasswords = false;
    AuthenticationMethods = "publickey";
    MaxAuthTries = 3;
    MaxSessions = 5;
    LoginGraceTime = "30s";
    AuthorizedKeysFile = ".ssh/authorized_keys";

    # Cryptography (modern AEAD ciphers, ETM MACs, PQ hybrid KEX)
    Ciphers = [
      "chacha20-poly1305@openssh.com"
      "aes256-gcm@openssh.com"
      "aes128-gcm@openssh.com"
    ];
    MACs = [
      "hmac-sha2-512-etm@openssh.com"
      "hmac-sha2-256-etm@openssh.com"
      "umac-128-etm@openssh.com"
    ];
    KexAlgorithms = [
      "mlkem768x25519-sha256"
      "sntrup761x25519-sha512@openssh.com"
      "curve25519-sha256"
    ];
    HostKeyAlgorithms = [
      "ssh-ed25519"
      "rsa-sha2-512"
      "rsa-sha2-256"
    ];
    PubkeyAcceptedAlgorithms = [
      "ssh-ed25519"
      "sk-ssh-ed25519@openssh.com"
      "rsa-sha2-512"
      "rsa-sha2-256"
    ];
    RequiredRSASize = 3072;

    # Forwarding & session hygiene
    AllowAgentForwarding = false;
    AllowTcpForwarding = "no";
    X11Forwarding = false;
    PermitTunnel = "no";
    GatewayPorts = "no";
    ClientAliveInterval = "5m";
    ClientAliveCountMax = 2;
    ChannelTimeout = [
      "session=30m"
      "direct-tcpip=10m"
    ];
    UnusedConnectionTimeout = "15m";

    # Abuse protection (OpenSSH 9.8+)
    MaxStartups = "10:30:60";
    PerSourceMaxStartups = 5;
    PerSourceNetBlockSize = "32:128";
    PerSourcePenalties = "crash:90s authfail:10s noauth:2s max:10m min:15s";
    PerSourcePenaltyExemptList = [
      "127.0.0.1/32"
      "::1/128"
    ];

    # Logging & misc
    LogLevel = "VERBOSE";
    SyslogFacility = "AUTH";
    UseDNS = false;
    PrintMotd = false;
    VersionAddendum = "none";
    Subsystem.sftp = "internal-sftp";
  };

  matchBlocks = [
    {
      match = "Invalid-User";
      settings = {
        RefuseConnection = true;
      };
    }
  ];
}
