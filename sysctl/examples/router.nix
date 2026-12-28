{
  sysctl = {
    "net.ipv4.ip_forward" = 1;
    "net.ipv4.conf.all.forwarding" = 1;
    "net.ipv4.conf.eth0.rp_filter" = 2;
    "net.ipv4.conf.tailscale0.rp_filter" = 2;
    "net.ipv6.conf.all.forwarding" = 1;
    "net.ipv4.ip_local_port_range" = "1024 65535";
    "net.ipv4.tcp_rmem" = "4096 87380 16777216";
    "net.ipv4.tcp_wmem" = "4096 65536 16777216";
    "net.core.rmem_max" = 16777216;
    "net.core.wmem_max" = 16777216;
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";
    "net.netfilter.nf_conntrack_max" = 262144;
  };
  kernelParams = [
    "console=tty0"
    "console=ttyS0,115200n8"
    "mitigations=auto"
    "net.ifnames=0"
  ];
}
