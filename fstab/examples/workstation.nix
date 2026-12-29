# Workstation fstab example: btrfs subvolumes, ESP vfat, tmpfs /tmp, and
# systemd automounted data volume.
{
  fileSystems = {
    "/" = {
      device = "/dev/disk/by-label/nixos";
      fsType = "btrfs";
      options = [
        "subvol=@"
        "compress=zstd:3"
        "noatime"
        "discard=async"
      ];
    };
    "/home" = {
      device = "/dev/disk/by-label/nixos";
      fsType = "btrfs";
      options = [
        "subvol=@home"
        "compress=zstd:3"
        "noatime"
        "discard=async"
      ];
    };
    "/nix" = {
      device = "/dev/disk/by-label/nixos";
      fsType = "btrfs";
      options = [
        "subvol=@nix"
        "compress=zstd:1"
        "noatime"
      ];
    };
    "/boot" = {
      device = "/dev/disk/by-label/ESP";
      fsType = "vfat";
      options = [
        "umask=0077"
        "fmask=0077"
        "dmask=0077"
        "utf8"
      ];
      pass = 2;
    };
    "/tmp" = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [
        "size=4G"
        "mode=1777"
        "nosuid"
        "nodev"
      ];
    };
    "/mnt/media" = {
      device = "UUID=11111111-2222-3333-4444-555555555555";
      fsType = "ext4";
      options = [
        "noatime"
        "nofail"
        "x-systemd.automount"
        "x-systemd.idle-timeout=5min"
        "x-systemd.device-timeout=15s"
      ];
    };
  };
}
