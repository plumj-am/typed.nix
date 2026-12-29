# Example NixOS configuration using `typed-openssh.nixosModules.default`.
#
# In your flake.nix:
#   nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
#     system = "x86_64-linux";
#     modules = [
#       typed-openssh.nixosModules.default
#       ./examples/nixos.nix
#     ];
#   };
{ pkgs, ... }:
{
  services.openssh = {
    enable = true;
    package = pkgs.openssh;
  };

  # Validated at eval time against `config.services.openssh.package`!
  typed.openssh = {
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      Ciphers = [
        "chacha20-poly1305@openssh.com"
        "aes256-gcm@openssh.com"
      ];
      KexAlgorithms = [
        "mlkem768x25519-sha256"
        "curve25519-sha256"
      ];
      ChannelTimeout = "session=30m";
      UnusedConnectionTimeout = "10m";
      PerSourcePenalties = "crash:90s authfail:5s max:10m min:15s";
    };

    matchBlocks = [
      {
        match = {
          Group = "sftp-only";
        };
        settings = {
          ChrootDirectory = "/srv/sftp/%u";
          ForceCommand = "internal-sftp";
          AllowTcpForwarding = "no";
        };
      }
      {
        match = "Invalid-User";
        settings = {
          RefuseConnection = true;
        };
      }
    ];

    assertions = [
      {
        assertion = true;
        message = "Custom policy assertion passed";
      }
    ];
  };
}
