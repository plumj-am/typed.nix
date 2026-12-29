# Server fstab example: ext4 root, XFS database volume, NFSv4.2 backup share,
# and a bind mount.
{
  fileSystems = {
    "/" = {
      device = "/dev/disk/by-label/root";
      fsType = "ext4";
      options = [
        "defaults"
        "noatime"
        "errors=remount-ro"
        "data=ordered"
        "commit=60"
      ];
      pass = 1;
    };
    "/var/lib/postgresql" = {
      device = "/dev/disk/by-label/pgdata";
      fsType = "xfs";
      options = [
        "noatime"
        "logbufs=8"
        "logbsize=256k"
        "allocsize=64m"
      ];
      pass = 2;
    };
    "/mnt/backups" = {
      device = "10.0.0.10:/exports/backups";
      fsType = "nfs4";
      options = [
        "vers=4.2"
        "proto=tcp"
        "rsize=1048576"
        "wsize=1048576"
        "hard"
        "noatime"
        "_netdev"
        "nofail"
        "x-systemd.automount"
        "x-systemd.mount-timeout=30s"
      ];
    };
    "/srv/www" = {
      device = "/var/lib/www";
      fsType = "none";
      options = [
        "bind"
        "ro"
      ];
    };
  };
}
