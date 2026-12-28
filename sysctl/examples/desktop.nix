{
  sysctl = {
    "vm.swappiness" = 10;
    "vm.vfs_cache_pressure" = 50;
    "fs.inotify.max_user_watches" = 524288;
    "fs.inotify.max_user_instances" = 524288;
    "fs.inotify.max_queued_events" = 524288;
    "net.core.default_qdisc" = "cake";
    "net.ipv4.tcp_congestion_control" = "bbr";
    "net.bridge.bridge-nf-call-iptables" = 1;
    "net.bridge.bridge-nf-call-ip6tables" = 1;
  };
  kernelParams = [
    "quiet"
    "splash"
    "rootflags=noatime"
    "fbcon=nodefer"
    "zswap.enabled=1"
    "zswap.compressor=lz4"
    "zswap.max_pool_percent=10"
    "zswap.shrinker_enabled=1"
    "gpu_unlock.targets=all"
  ];
}
