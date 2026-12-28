{
  sysctl = {
    "kernel.sysrq" = 0;
    "kernel.kptr_restrict" = 2;
    "kernel.dmesg_restrict" = 1;
    "kernel.perf_event_paranoid" = 3;
    "kernel.unprivileged_bpf_disabled" = 1;
    "kernel.yama.ptrace_scope" = 2;
    "net.core.bpf_jit_enable" = false;
    "net.core.bpf_jit_harden" = 2;
    "fs.protected_fifos" = 2;
    "fs.protected_regular" = 2;
    "fs.protected_hardlinks" = 1;
    "fs.protected_symlinks" = 1;
    "fs.suid_dumpable" = 0;
    "net.ipv4.conf.all.rp_filter" = 1;
    "net.ipv4.conf.default.rp_filter" = 1;
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.all.send_redirects" = 0;
    "net.ipv4.tcp_syncookies" = true;
    "net.ipv4.tcp_rfc1337" = 1;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.use_tempaddr" = 2;
  };
  kernelParams = [
    "randomize_kstack_offset=on"
    "vsyscall=none"
    "slab_nomerge"
    "page_poison=1"
    "page_alloc.shuffle=1"
    "init_on_alloc=1"
    "init_on_free=1"
    "sysrq_always_enabled=0"
    "lockdown=integrity"
    "lsm=landlock,lockdown,yama,integrity,apparmor,bpf"
  ];
}
