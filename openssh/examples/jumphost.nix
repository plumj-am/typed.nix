# Bastion / jump host with role-based Match blocks.
{
  settings = {
    Port = [
      22
      2222
    ];
    PermitRootLogin = "no";
    PasswordAuthentication = false;
    KbdInteractiveAuthentication = false;
    AllowTcpForwarding = "no";
    AllowAgentForwarding = false;
    X11Forwarding = false;
    LogLevel = "VERBOSE";
    Subsystem.sftp = "internal-sftp";
  };

  matchBlocks = [
    {
      # Jump users may only forward TCP to internal networks (no shell/TTY).
      match = {
        Group = "bastion-jump";
        Address = [
          "10.0.0.0/8"
          "192.168.0.0/16"
        ];
      };
      settings = {
        AllowTcpForwarding = "local";
        PermitTTY = false;
        PermitOpen = [
          "10.10.0.10:22"
          "10.10.0.11:5432"
        ];
        ForceCommand = "/sbin/nologin";
        ChannelTimeout = "direct-tcpip=1h";
      };
    }
    {
      # Chrooted SFTP dropbox group.
      match = "Group sftp-users";
      settings = {
        ChrootDirectory = "/srv/sftp/%u";
        ForceCommand = "internal-sftp";
        AllowTcpForwarding = "no";
        PermitTTY = false;
      };
    }
    {
      # Admins connecting from management subnet.
      match = {
        Group = "wheel";
        Address = "10.99.0.0/24";
      };
      settings = {
        AllowAgentForwarding = true;
        AllowTcpForwarding = "yes";
        PermitTTY = true;
      };
    }
  ];
}
