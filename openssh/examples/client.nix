# Realistic OpenSSH client (`ssh_config`) example.
#
# Build and verify against `ssh -G -F` with:
#   openssh.buildClientConfig { inherit pkgs; config = import ./client.nix; }
{
  settings = {
    AddKeysToAgent = "confirm 1h";
    IdentitiesOnly = true;
    StrictHostKeyChecking = "accept-new";
    UpdateHostKeys = "yes";
  };

  hosts = [
    {
      host = "git.example.com";
      settings = {
        User = "git";
        IdentityFile = "~/.ssh/id_ed25519";
      };
    }
    {
      host = [
        "builder1"
        "builder2"
      ];
      settings = {
        ConnectTimeout = 10;
        ServerAliveInterval = 15;
        ServerAliveCountMax = 3;
        BatchMode = true;
      };
    }
    {
      host = "*.internal.example.com";
      settings = {
        ProxyJump = "bastion.example.com";
        ForwardAgent = true;
      };
    }
    {
      host = "*";
      settings = {
        ControlMaster = "auto";
        ControlPath = "~/.ssh/cm-%r@%h:%p";
        ControlPersist = "10m";
        ServerAliveInterval = 60;
        ServerAliveCountMax = 3;
        SetEnv = {
          COLORTERM = "truecolor";
          TERM = "xterm-256color";
        };
      };
    }
  ];

  matches = [
    {
      match = "localnetwork 10.0.0.0/8 host *.corp.example.com";
      settings = {
        Compression = false;
      };
    }
    {
      match = "final all";
      settings = {
        HashKnownHosts = true;
      };
    }
  ];
}
