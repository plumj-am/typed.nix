# Hardened Docker daemon configuration: no-new-privileges, ICC disabled,
# private cgroup/IPC namespaces, systemd cgroup driver, and userland proxy off.
{
  storage-driver = "overlay2";
  icc = false;
  no-new-privileges = true;
  userland-proxy = false;
  default-ipc-mode = "private";
  default-cgroupns-mode = "private";
  seccomp-profile = "builtin";
  exec-opts = [ "native.cgroupdriver=systemd" ];
  log-driver = "journald";
  log-level = "warn";
  log-format = "json";
  ipv6 = true;
  fixed-cidr-v6 = "fd00:dead:beef::/64";
  ip6tables = true;
  default-shm-size = "64M";
  default-stop-timeout = 15;
  shutdown-timeout = 30;
}
