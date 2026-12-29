# Production Docker daemon configuration with overlay2, log rotation,
# non-overlapping address pools, BuildKit GC, and live-restore.
{
  storage-driver = "overlay2";
  live-restore = true;
  log-driver = "json-file";
  log-opts = {
    max-size = "10m";
    max-file = "3";
  };
  default-address-pools = [
    {
      base = "10.200.0.0/16";
      size = 24;
    }
  ];
  dns = [
    "1.1.1.1"
    "9.9.9.9"
  ];
  default-ulimits = {
    nofile = {
      Name = "nofile";
      Hard = 65536;
      Soft = 65536;
    };
  };
  features = {
    buildkit = true;
  };
  builder = {
    gc = {
      enabled = true;
      defaultKeepStorage = "20GB";
    };
  };
  metrics-addr = "127.0.0.1:9323";
}
