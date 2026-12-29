#!/usr/bin/env nu
# Generate and verify versioned Linux kernel sysctl + kernelParams schemas
# for typed-sysctl.nix.
#
# Modes:
#   1. Default: generate schema/linux-{6.6,6.12,6.18,7.3}.json
#   2. --probe-live: probe /proc/sys on the running kernel and print JSON keys
#   3. --verify-live [--schema <path>]: verify non-optional sysctl keys in a
#      schema exist on the running kernel's /proc/sys

const VERSIONS = ["6.6" "6.12" "6.18" "7.3"]

const ENUMS = {
  lsm: [
    "capability"
    "landlock"
    "lockdown"
    "yama"
    "loadpin"
    "safesetid"
    "integrity"
    "selinux"
    "smack"
    "tomoyo"
    "apparmor"
    "bpf"
    "ipe"
  ]
  congestion_control: [
    "cubic"
    "reno"
    "bbr"
    "bic"
    "cdg"
    "dctcp"
    "highspeed"
    "htcp"
    "hybla"
    "illinois"
    "lp"
    "nv"
    "scalable"
    "vegas"
    "veno"
    "westwood"
    "yeah"
  ]
  qdisc: [
    "fq"
    "fq_codel"
    "cake"
    "pfifo_fast"
    "sfq"
    "codel"
    "pie"
    "fq_pie"
    "mq"
    "noqueue"
    "bfifo"
    "pfifo"
    "tbf"
    "htb"
    "hfsc"
    "prio"
    "drr"
    "qfq"
  ]
  zswap_compressor: [
    "deflate"
    "lzo"
    "842"
    "lz4"
    "lz4hc"
    "zstd"
  ]
  zswap_zpool: [
    "zbud"
    "z3fold"
    "zsmalloc"
  ]
}

const BASE_SYSCTL = {
  # --- kernel.* ---
  "kernel.sysrq": { parser: "bitmask", min: 0, max: 511 }
  "kernel.kptr_restrict": { parser: "int", min: 0, max: 2 }
  "kernel.dmesg_restrict": { parser: "bool01" }
  "kernel.perf_event_paranoid": { parser: "int", min: -1, max: 4 }
  "kernel.unprivileged_bpf_disabled": { parser: "int", min: 0, max: 2 }
  "kernel.unprivileged_userns_clone": { parser: "bool01", optional: true }
  "kernel.yama.ptrace_scope": { parser: "int", min: 0, max: 3, optional: true }
  "kernel.kexec_load_disabled": { parser: "bool01", optional: true }
  "kernel.modules_disabled": { parser: "bool01", optional: true }
  "kernel.panic": { parser: "int", min: -1, max: 2147483647 }
  "kernel.panic_on_oops": { parser: "bool01" }
  "kernel.panic_on_warn": { parser: "bool01" }
  "kernel.randomize_va_space": { parser: "int", min: 0, max: 2 }
  "kernel.pid_max": { parser: "int", min: 301, max: 4194304 }
  "kernel.threads-max": { parser: "int", min: 20, max: 1073741823 }
  "kernel.core_pattern": { parser: "string" }
  "kernel.core_uses_pid": { parser: "bool01" }
  "kernel.core_pipe_limit": { parser: "int", min: 0, max: 2147483647 }
  "kernel.core_modes": { parser: "int", min: 0, max: 7, since: "6.18", optional: true }
  "kernel.ctrl-alt-del": { parser: "bool01" }
  "kernel.domainname": { parser: "string" }
  "kernel.hostname": { parser: "string" }
  "kernel.hung_task_panic": { parser: "bool01", optional: true }
  "kernel.hung_task_timeout_secs": { parser: "int", min: 0, max: 2147483647, optional: true }
  "kernel.hung_task_check_interval_secs": { parser: "int", min: 0, max: 2147483647, optional: true }
  "kernel.hung_task_warnings": { parser: "int", min: -1, max: 2147483647, optional: true }
  "kernel.io_uring_disabled": { parser: "int", min: 0, max: 2, optional: true }
  "kernel.io_uring_group": { parser: "int", min: -1, max: 2147483647, optional: true }
  "kernel.nmi_watchdog": { parser: "bool01", optional: true }
  "kernel.poweroff_cmd": { parser: "string" }
  "kernel.printk": { parser: "int_tuple", minCount: 1, count: 4, min: 0, max: 15 }
  "kernel.printk_ratelimit": { parser: "int", min: 0, max: 2147483647 }
  "kernel.printk_ratelimit_burst": { parser: "int", min: 0, max: 2147483647 }
  "kernel.sched_autogroup_enabled": { parser: "bool01", optional: true }
  "kernel.sched_child_runs_first": { parser: "bool01", until: "6.6" }
  "kernel.sched_rr_timeslice_ms": { parser: "int", min: 1, max: 2147483647 }
  "kernel.sched_rt_period_us": { parser: "int", min: 1, max: 2147483647 }
  "kernel.sched_rt_runtime_us": { parser: "int", min: -1, max: 2147483647 }
  "kernel.sem": { parser: "int_tuple", count: 4, min: 1 }
  "kernel.shmall": { parser: "int", min: 0, max: 9223372036854775807 }
  "kernel.shmmax": { parser: "int", min: 0, max: 9223372036854775807 }
  "kernel.shmmni": { parser: "int", min: 0, max: 32768 }
  "kernel.msgmax": { parser: "int", min: 0, max: 2147483647 }
  "kernel.msgmnb": { parser: "int", min: 0, max: 2147483647 }
  "kernel.msgmni": { parser: "int", min: 0, max: 32768 }
  "kernel.softlockup_panic": { parser: "bool01", optional: true }
  "kernel.hardlockup_panic": { parser: "bool01", optional: true }
  "kernel.hardlockup_sys_info": { parser: "string", since: "7.3", optional: true }
  "kernel.oops_all_cpu_backtrace": { parser: "bool01", since: "6.12", optional: true }
  "kernel.bpf_stats_enabled": { parser: "bool01", optional: true }
  "kernel.ftrace_enabled": { parser: "bool01", optional: true }
  "kernel.ftrace_dump_on_oops": { parser: "int", min: 0, max: 2, optional: true }
  "kernel.watchdog": { parser: "bool01", optional: true }
  "kernel.watchdog_thresh": { parser: "int", min: 0, max: 60, optional: true }
  "kernel.split_lock_mitigate": { parser: "bool01", optional: true }
  "kernel.seccomp.actions_logged": { parser: "string", optional: true }
  "kernel.random.write_wakeup_threshold": { parser: "int", min: 0, max: 4096, optional: true }
  "kernel.keys.maxkeys": { parser: "int", min: 0, max: 2147483647, optional: true }
  "kernel.keys.maxbytes": { parser: "int", min: 0, max: 2147483647, optional: true }
  "kernel.keys.root_maxkeys": { parser: "int", min: 0, max: 2147483647, optional: true }
  "kernel.keys.root_maxbytes": { parser: "int", min: 0, max: 2147483647, optional: true }

  # --- fs.* ---
  "fs.protected_fifos": { parser: "int", min: 0, max: 2 }
  "fs.protected_hardlinks": { parser: "bool01" }
  "fs.protected_regular": { parser: "int", min: 0, max: 2 }
  "fs.protected_symlinks": { parser: "bool01" }
  "fs.suid_dumpable": { parser: "int", min: 0, max: 2 }
  "fs.file-max": { parser: "int", min: 1, max: 9223372036854775807 }
  "fs.nr_open": { parser: "int", min: 8, max: 2147483647 }
  "fs.aio-max-nr": { parser: "int", min: 0, max: 2147483647 }
  "fs.mount-max": { parser: "int", min: 1, max: 2147483647 }
  "fs.pipe-max-size": { parser: "int", min: 4096, max: 2147483647 }
  "fs.pipe-user-pages-hard": { parser: "int", min: 0, max: 2147483647 }
  "fs.pipe-user-pages-soft": { parser: "int", min: 0, max: 2147483647 }
  "fs.leases-enable": { parser: "bool01" }
  "fs.lease-break-time": { parser: "int", min: 0, max: 2147483647 }
  "fs.dir-notify-enable": { parser: "bool01" }
  "fs.overflowuid": { parser: "int", min: 0, max: 65535 }
  "fs.overflowgid": { parser: "int", min: 0, max: 65535 }
  "fs.inotify.max_user_watches": { parser: "int", min: 0, max: 2147483647 }
  "fs.inotify.max_user_instances": { parser: "int", min: 0, max: 2147483647 }
  "fs.inotify.max_queued_events": { parser: "int", min: 0, max: 2147483647 }
  "fs.epoll.max_user_watches": { parser: "int", min: 0, max: 2147483647 }
  "fs.mqueue.msg_max": { parser: "int", min: 1, max: 65536, optional: true }
  "fs.mqueue.msgsize_max": { parser: "int", min: 128, max: 16777216, optional: true }
  "fs.mqueue.queues_max": { parser: "int", min: 1, max: 65536, optional: true }

  # --- vm.* ---
  "vm.swappiness": { parser: "int", min: 0, max: 200 }
  "vm.vfs_cache_pressure": { parser: "int", min: 0, max: 2147483647 }
  "vm.dirty_ratio": { parser: "int", min: 0, max: 100 }
  "vm.dirty_background_ratio": { parser: "int", min: 0, max: 100 }
  "vm.dirty_bytes": { parser: "int", min: 0, max: 9223372036854775807 }
  "vm.dirty_background_bytes": { parser: "int", min: 0, max: 9223372036854775807 }
  "vm.dirty_expire_centisecs": { parser: "int", min: 0, max: 2147483647 }
  "vm.dirty_writeback_centisecs": { parser: "int", min: 0, max: 2147483647 }
  "vm.dirtytime_expire_seconds": { parser: "int", min: 0, max: 2147483647 }
  "vm.overcommit_memory": { parser: "int", min: 0, max: 2 }
  "vm.overcommit_ratio": { parser: "int", min: 0, max: 100 }
  "vm.overcommit_kbytes": { parser: "int", min: 0, max: 9223372036854775807 }
  "vm.max_map_count": { parser: "int", min: 0, max: 2147483647 }
  "vm.mmap_min_addr": { parser: "int", min: 0, max: 2147483647 }
  "vm.mmap_rnd_bits": { parser: "int", min: 8, max: 32, optional: true }
  "vm.mmap_rnd_compat_bits": { parser: "int", min: 8, max: 16, optional: true }
  "vm.min_free_kbytes": { parser: "int", min: 128, max: 2147483647 }
  "vm.admin_reserve_kbytes": { parser: "int", min: 0, max: 2147483647 }
  "vm.user_reserve_kbytes": { parser: "int", min: 0, max: 2147483647 }
  "vm.oom_kill_allocating_task": { parser: "bool01" }
  "vm.oom_dump_tasks": { parser: "bool01" }
  "vm.panic_on_oom": { parser: "int", min: 0, max: 2 }
  "vm.laptop_mode": { parser: "int", min: 0, max: 2147483647 }
  "vm.page-cluster": { parser: "int", min: 0, max: 31 }
  "vm.drop_caches": { parser: "int", min: 0, max: 4 }
  "vm.compact_memory": { parser: "bool01", optional: true }
  "vm.compaction_proactiveness": { parser: "int", min: 0, max: 100, optional: true }
  "vm.extfrag_threshold": { parser: "int", min: 0, max: 1000, optional: true }
  "vm.hugetlb_optimize_vmemmap": { parser: "bool01", optional: true }
  "vm.nr_hugepages": { parser: "int", min: 0, max: 2147483647, optional: true }
  "vm.nr_overcommit_hugepages": { parser: "int", min: 0, max: 2147483647, optional: true }
  "vm.watermark_boost_factor": { parser: "int", min: 0, max: 2147483647 }
  "vm.watermark_scale_factor": { parser: "int", min: 1, max: 3000 }
  "vm.zone_reclaim_mode": { parser: "bitmask", min: 0, max: 7, optional: true }
  "vm.stat_interval": { parser: "int", min: 1, max: 2147483647 }
  "vm.memfd_noexec": { parser: "int", min: 0, max: 2, optional: true }
  "vm.unprivileged_userfaultfd": { parser: "bool01", optional: true }

  # --- net.core.* ---
  "net.core.bpf_jit_enable": { parser: "int", min: 0, max: 2, allowBool: true }
  "net.core.bpf_jit_harden": { parser: "int", min: 0, max: 2, allowBool: true }
  "net.core.bpf_jit_kallsyms": { parser: "bool01" }
  "net.core.bpf_jit_limit": { parser: "int", min: 1, max: 9223372036854775807 }
  "net.core.default_qdisc": { parser: "qdisc" }
  "net.core.rmem_default": { parser: "int", min: 256, max: 2147483647 }
  "net.core.rmem_max": { parser: "int", min: 256, max: 2147483647 }
  "net.core.wmem_default": { parser: "int", min: 256, max: 2147483647 }
  "net.core.wmem_max": { parser: "int", min: 256, max: 2147483647 }
  "net.core.optmem_max": { parser: "int", min: 0, max: 2147483647 }
  "net.core.somaxconn": { parser: "int", min: 1, max: 2147483647 }
  "net.core.netdev_max_backlog": { parser: "int", min: 1, max: 2147483647 }
  "net.core.netdev_budget": { parser: "int", min: 1, max: 2147483647 }
  "net.core.netdev_budget_usecs": { parser: "int", min: 1, max: 2147483647 }
  "net.core.busy_poll": { parser: "int", min: 0, max: 2147483647 }
  "net.core.busy_read": { parser: "int", min: 0, max: 2147483647 }
  "net.core.rps_sock_flow_entries": { parser: "int", min: 0, max: 2147483647 }
  "net.core.rps_default_mask": { parser: "string", optional: true }
  "net.core.dev_weight": { parser: "int", min: 1, max: 2147483647 }
  "net.core.gro_normal_batch": { parser: "int", min: 1, max: 2147483647 }
  "net.core.skb_defer_max": { parser: "int", min: 0, max: 2147483647 }
  "net.core.warnings": { parser: "int", min: 0, max: 2147483647 }
  "net.core.message_burst": { parser: "int", min: 0, max: 2147483647 }
  "net.core.message_cost": { parser: "int", min: 0, max: 2147483647 }
  "net.core.xfrm_acq_expires": { parser: "int", min: 0, max: 2147483647, optional: true }

  # --- net.ipv4.* ---
  "net.ipv4.ip_forward": { parser: "bool01" }
  "net.ipv4.ip_local_port_range": { parser: "port_range" }
  "net.ipv4.ip_local_reserved_ports": { parser: "string" }
  "net.ipv4.ip_unprivileged_port_start": { parser: "int", min: 0, max: 65535 }
  "net.ipv4.ip_default_ttl": { parser: "int", min: 1, max: 255 }
  "net.ipv4.ip_no_pmtu_disc": { parser: "int", min: 0, max: 3 }
  "net.ipv4.ip_nonlocal_bind": { parser: "bool01" }
  "net.ipv4.icmp_echo_ignore_all": { parser: "bool01" }
  "net.ipv4.icmp_echo_ignore_broadcasts": { parser: "bool01" }
  "net.ipv4.icmp_ignore_bogus_error_responses": { parser: "bool01" }
  "net.ipv4.icmp_ratelimit": { parser: "int", min: 0, max: 2147483647 }
  "net.ipv4.icmp_ratemask": { parser: "int", min: 0, max: 2147483647 }
  "net.ipv4.tcp_syncookies": { parser: "int", min: 0, max: 2, allowBool: true }
  "net.ipv4.tcp_rfc1337": { parser: "bool01" }
  "net.ipv4.tcp_timestamps": { parser: "int", min: 0, max: 2, allowBool: true }
  "net.ipv4.tcp_sack": { parser: "bool01" }
  "net.ipv4.tcp_dsack": { parser: "bool01" }
  "net.ipv4.tcp_window_scaling": { parser: "bool01" }
  "net.ipv4.tcp_rmem": { parser: "int_tuple", count: 3, ordered: true, min: 4096 }
  "net.ipv4.tcp_wmem": { parser: "int_tuple", count: 3, ordered: true, min: 4096 }
  "net.ipv4.tcp_mem": { parser: "int_tuple", count: 3, ordered: true, min: 1 }
  "net.ipv4.tcp_congestion_control": { parser: "congestion_control" }
  "net.ipv4.tcp_fastopen": { parser: "bitmask", min: 0, max: 3071 }
  "net.ipv4.tcp_fin_timeout": { parser: "int", min: 1, max: 2147483647 }
  "net.ipv4.tcp_keepalive_time": { parser: "int", min: 1, max: 2147483647 }
  "net.ipv4.tcp_keepalive_intvl": { parser: "int", min: 1, max: 2147483647 }
  "net.ipv4.tcp_keepalive_probes": { parser: "int", min: 1, max: 127 }
  "net.ipv4.tcp_max_syn_backlog": { parser: "int", min: 1, max: 2147483647 }
  "net.ipv4.tcp_max_tw_buckets": { parser: "int", min: 0, max: 2147483647 }
  "net.ipv4.tcp_max_orphans": { parser: "int", min: 0, max: 2147483647 }
  "net.ipv4.tcp_tw_reuse": { parser: "int", min: 0, max: 2, allowBool: true }
  "net.ipv4.tcp_slow_start_after_idle": { parser: "bool01" }
  "net.ipv4.tcp_mtu_probing": { parser: "int", min: 0, max: 2 }
  "net.ipv4.tcp_ecn": { parser: "int", min: 0, max: 2 }
  "net.ipv4.tcp_no_metrics_save": { parser: "bool01" }
  "net.ipv4.tcp_retries1": { parser: "int", min: 1, max: 255 }
  "net.ipv4.tcp_retries2": { parser: "int", min: 1, max: 255 }
  "net.ipv4.tcp_syn_retries": { parser: "int", min: 1, max: 127 }
  "net.ipv4.tcp_synack_retries": { parser: "int", min: 0, max: 255 }
  "net.ipv4.tcp_orphan_retries": { parser: "int", min: 0, max: 255 }
  "net.ipv4.tcp_abort_on_overflow": { parser: "bool01" }
  "net.ipv4.tcp_autocorking": { parser: "bool01" }
  "net.ipv4.tcp_notsent_lowat": { parser: "int", min: 0, max: 4294967295 }
  "net.ipv4.tcp_rto_min_us": { parser: "int", min: 1, max: 1000000, since: "6.12", optional: true }
  "net.ipv4.udp_rmem_min": { parser: "int", min: 0, max: 2147483647 }
  "net.ipv4.udp_wmem_min": { parser: "int", min: 0, max: 2147483647 }
  "net.ipv4.udp_mem": { parser: "int_tuple", count: 3, ordered: true, min: 1 }
  "net.ipv4.ping_group_range": { parser: "int_tuple", count: 2, ordered: true, min: 0, max: 4294967294 }
  "net.ipv4.route.gc_timeout": { parser: "int", min: 0, max: 2147483647 }

  # --- net.ipv4.conf.<iface>.* (wildcard) ---
  "net.ipv4.conf.<iface>.forwarding": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.rp_filter": { parser: "int", min: 0, max: 2, wildcard: true }
  "net.ipv4.conf.<iface>.accept_redirects": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.secure_redirects": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.send_redirects": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.accept_source_route": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.log_martians": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.arp_announce": { parser: "int", min: 0, max: 2, wildcard: true }
  "net.ipv4.conf.<iface>.arp_ignore": { parser: "int", min: 0, max: 8, wildcard: true }
  "net.ipv4.conf.<iface>.arp_filter": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.arp_accept": { parser: "int", min: 0, max: 2, wildcard: true }
  "net.ipv4.conf.<iface>.arp_notify": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.accept_local": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.bootp_relay": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.mc_forwarding": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.proxy_arp": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.route_localnet": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.shared_media": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.src_valid_mark": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.drop_gratuitous_arp": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.ignore_routes_with_linkdown": { parser: "bool01", wildcard: true }
  "net.ipv4.conf.<iface>.promote_secondaries": { parser: "bool01", wildcard: true }

  # --- net.ipv4.neigh.<iface>.* (wildcard) ---
  "net.ipv4.neigh.<iface>.gc_stale_time": { parser: "int", min: 0, max: 2147483647, wildcard: true }
  "net.ipv4.neigh.<iface>.base_reachable_time_ms": { parser: "int", min: 1, max: 2147483647, wildcard: true }
  "net.ipv4.neigh.<iface>.retrans_time_ms": { parser: "int", min: 1, max: 2147483647, wildcard: true }
  "net.ipv4.neigh.<iface>.unres_qlen": { parser: "int", min: 0, max: 2147483647, wildcard: true }

  # --- net.ipv6.* ---
  "net.ipv6.ip_nonlocal_bind": { parser: "bool01" }
  "net.ipv6.bindv6only": { parser: "bool01" }
  "net.ipv6.anycast_src_echo_reply": { parser: "bool01" }
  "net.ipv6.auto_flowlabels": { parser: "int", min: 0, max: 3 }
  "net.ipv6.flowlabel_consistency": { parser: "bool01" }
  "net.ipv6.icmp.ratelimit": { parser: "int", min: 0, max: 2147483647 }
  "net.ipv6.route.max_size": { parser: "int", min: 0, max: 2147483647 }

  # --- net.ipv6.conf.<iface>.* (wildcard) ---
  "net.ipv6.conf.<iface>.forwarding": { parser: "int", min: 0, max: 2, allowBool: true, wildcard: true }
  "net.ipv6.conf.<iface>.disable_ipv6": { parser: "bool01", wildcard: true }
  "net.ipv6.conf.<iface>.accept_ra": { parser: "int", min: 0, max: 2, wildcard: true }
  "net.ipv6.conf.<iface>.accept_ra_defrtr": { parser: "bool01", wildcard: true }
  "net.ipv6.conf.<iface>.accept_ra_pinfo": { parser: "bool01", wildcard: true }
  "net.ipv6.conf.<iface>.accept_ra_rtr_pref": { parser: "bool01", wildcard: true }
  "net.ipv6.conf.<iface>.accept_redirects": { parser: "bool01", wildcard: true }
  "net.ipv6.conf.<iface>.accept_source_route": { parser: "int", min: -1, max: 2, wildcard: true }
  "net.ipv6.conf.<iface>.autoconf": { parser: "bool01", wildcard: true }
  "net.ipv6.conf.<iface>.use_tempaddr": { parser: "int", min: -1, max: 2, wildcard: true }
  "net.ipv6.conf.<iface>.temp_prefered_lft": { parser: "int", min: 0, max: 2147483647, wildcard: true }
  "net.ipv6.conf.<iface>.temp_valid_lft": { parser: "int", min: 0, max: 2147483647, wildcard: true }
  "net.ipv6.conf.<iface>.dad_transmits": { parser: "int", min: 0, max: 2147483647, wildcard: true }
  "net.ipv6.conf.<iface>.accept_dad": { parser: "int", min: 0, max: 2, wildcard: true }
  "net.ipv6.conf.<iface>.addr_gen_mode": { parser: "int", min: 0, max: 3, wildcard: true }
  "net.ipv6.conf.<iface>.hop_limit": { parser: "int", min: 1, max: 255, wildcard: true }
  "net.ipv6.conf.<iface>.mtu": { parser: "int", min: 1280, max: 65535, wildcard: true }
  "net.ipv6.conf.<iface>.router_solicitations": { parser: "int", min: -1, max: 2147483647, wildcard: true }
  "net.ipv6.conf.<iface>.keep_addr_on_down": { parser: "int", min: -1, max: 1, wildcard: true }
  "net.ipv6.conf.<iface>.ignore_routes_with_linkdown": { parser: "bool01", wildcard: true }

  # --- net.ipv6.neigh.<iface>.* (wildcard) ---
  "net.ipv6.neigh.<iface>.gc_stale_time": { parser: "int", min: 0, max: 2147483647, wildcard: true }
  "net.ipv6.neigh.<iface>.base_reachable_time_ms": { parser: "int", min: 1, max: 2147483647, wildcard: true }
  "net.ipv6.neigh.<iface>.retrans_time_ms": { parser: "int", min: 1, max: 2147483647, wildcard: true }
  "net.ipv6.neigh.<iface>.unres_qlen": { parser: "int", min: 0, max: 2147483647, wildcard: true }

  # --- net.bridge.* (br_netfilter module) ---
  "net.bridge.bridge-nf-call-iptables": { parser: "bool01", optional: true }
  "net.bridge.bridge-nf-call-ip6tables": { parser: "bool01", optional: true }
  "net.bridge.bridge-nf-call-arptables": { parser: "bool01", optional: true }
  "net.bridge.bridge-nf-filter-vlan-tagged": { parser: "bool01", optional: true }
  "net.bridge.bridge-nf-filter-pppoe-tagged": { parser: "bool01", optional: true }
  "net.bridge.bridge-nf-pass-vlan-input-dev": { parser: "bool01", optional: true }

  # --- net.netfilter.* (nf_conntrack module) ---
  "net.netfilter.nf_conntrack_max": { parser: "int", min: 1, max: 2147483647, optional: true }
  "net.netfilter.nf_conntrack_buckets": { parser: "int", min: 1, max: 2147483647, optional: true }
  "net.netfilter.nf_conntrack_tcp_timeout_established": { parser: "int", min: 1, max: 2147483647, optional: true }
  "net.netfilter.nf_conntrack_tcp_timeout_time_wait": { parser: "int", min: 1, max: 2147483647, optional: true }
  "net.netfilter.nf_conntrack_tcp_timeout_close_wait": { parser: "int", min: 1, max: 2147483647, optional: true }
  "net.netfilter.nf_conntrack_udp_timeout": { parser: "int", min: 1, max: 2147483647, optional: true }
  "net.netfilter.nf_conntrack_udp_timeout_stream": { parser: "int", min: 1, max: 2147483647, optional: true }
  "net.netfilter.nf_conntrack_generic_timeout": { parser: "int", min: 1, max: 2147483647, optional: true }
  "net.netfilter.nf_conntrack_checksum": { parser: "bool01", optional: true }
  "net.netfilter.nf_conntrack_log_invalid": { parser: "int", min: 0, max: 255, optional: true }

  # --- user.* ---
  "user.max_user_namespaces": { parser: "int", min: 0, max: 2147483647 }
  "user.max_mnt_namespaces": { parser: "int", min: 0, max: 2147483647 }
  "user.max_net_namespaces": { parser: "int", min: 0, max: 2147483647 }
  "user.max_pid_namespaces": { parser: "int", min: 0, max: 2147483647 }
  "user.max_ipc_namespaces": { parser: "int", min: 0, max: 2147483647 }
  "user.max_uts_namespaces": { parser: "int", min: 0, max: 2147483647 }
  "user.max_cgroup_namespaces": { parser: "int", min: 0, max: 2147483647 }
  "user.max_time_namespaces": { parser: "int", min: 0, max: 2147483647 }
  "user.max_inotify_watches": { parser: "int", min: 0, max: 2147483647 }
  "user.max_inotify_instances": { parser: "int", min: 0, max: 2147483647 }
  "user.max_fanotify_groups": { parser: "int", min: 0, max: 2147483647 }
  "user.max_fanotify_marks": { parser: "int", min: 0, max: 2147483647 }

  # --- dev.*, crypto.*, abi.*, debug.* ---
  "dev.tty.ldisc_autoload": { parser: "bool01" }
  "dev.hpet.max-user-freq": { parser: "int", min: 1, max: 65536, optional: true }
  "dev.raid.speed_limit_min": { parser: "int", min: 0, max: 2147483647, optional: true }
  "dev.raid.speed_limit_max": { parser: "int", min: 0, max: 2147483647, optional: true }
  "crypto.fips_enabled": { parser: "bool01", optional: true }
  "crypto.af_alg_restrict": { parser: "int", min: 0, max: 2, since: "6.18", optional: true }
  "abi.vsyscall32": { parser: "int", min: 0, max: 2, optional: true }
  "debug.exception-trace": { parser: "bool01" }
  "debug.kprobes-optimization": { parser: "bool01", optional: true }
}

const BASE_KERNEL_PARAMS = {
  # --- Security & hardening ---
  randomize_kstack_offset: { parser: "on_off" }
  vsyscall: { parser: "enum", values: ["emulate" "xonly" "none"] }
  slab_nomerge: { parser: "flag" }
  slub_debug: { parser: "nonempty" }
  page_poison: { parser: "bool01_or_on_off" }
  "page_alloc.shuffle": { parser: "bool01" }
  init_on_alloc: { parser: "bool01" }
  init_on_free: { parser: "bool01" }
  pti: { parser: "enum", values: ["on" "off" "auto"] }
  mitigations: { parser: "enum", values: ["auto" "auto,nosmt" "off"] }
  lockdown: { parser: "enum", values: ["none" "integrity" "confidentiality"] }
  lsm: { parser: "lsm_list" }
  security: { parser: "nonempty" }
  selinux: { parser: "bool01" }
  enforcing: { parser: "bool01" }
  apparmor: { parser: "bool01" }
  "module.sig_enforce": { parser: "bool01_or_flag" }
  sysrq_always_enabled: { parser: "bool01_or_flag" }
  debugfs: { parser: "enum", values: ["on" "no-mount" "off"] }
  oops: { parser: "enum", values: ["panic"] }
  nokaslr: { parser: "flag" }
  kaslr: { parser: "flag" }
  nosmt: { parser: "flag_or_enum", values: ["force"] }
  spectre_v2: { parser: "enum", values: ["on" "off" "auto" "retpoline" "retpoline,generic" "retpoline,lfence" "retpoline,amd" "eibrs" "eibrs,retpoline" "eibrs,lfence" "ibrs"] }
  spec_store_bypass_disable: { parser: "enum", values: ["on" "off" "auto" "prctl" "seccomp"] }
  l1tf: { parser: "enum", values: ["full" "full,force" "flush" "flush,nosmt" "flush,nowarn" "off"] }
  mds: { parser: "enum", values: ["full" "full,nosmt" "off"] }
  tsx: { parser: "enum", values: ["on" "off" "auto"] }
  tsx_async_abort: { parser: "enum", values: ["full" "full,nosmt" "off"] }
  srbds: { parser: "enum", values: ["off"] }
  mmio_stale_data: { parser: "enum", values: ["full" "full,nosmt" "off"] }
  retbleed: { parser: "enum", values: ["off" "auto" "auto,nosmt" "ibpb" "unret" "unret,nosmt" "stuff"] }
  gather_data_sampling: { parser: "enum", values: ["force" "off"] }
  reg_file_data_sampling: { parser: "enum", values: ["on" "off"] }
  audit: { parser: "bool01" }
  audit_backlog_limit: { parser: "int", min: 0, max: 2147483647 }
  ima_policy: { parser: "nonempty" }
  ima_appraise: { parser: "enum", values: ["off" "enforce" "log" "fix"] }

  # --- Boot, root, console, display ---
  root: { parser: "nonempty" }
  rootflags: { parser: "nonempty" }
  rootfstype: { parser: "nonempty" }
  rootdelay: { parser: "int", min: 0, max: 3600 }
  rootwait: { parser: "flag" }
  ro: { parser: "flag" }
  rw: { parser: "flag" }
  init: { parser: "nonempty" }
  initrd: { parser: "nonempty" }
  resume: { parser: "nonempty" }
  resume_offset: { parser: "int", min: 0, max: 9223372036854775807 }
  quiet: { parser: "flag" }
  splash: { parser: "flag" }
  debug: { parser: "flag" }
  loglevel: { parser: "int", min: 0, max: 8 }
  console: { parser: "nonempty", multi: true }
  earlycon: { parser: "flag_or_nonempty" }
  earlyprintk: { parser: "flag_or_nonempty" }
  fbcon: { parser: "nonempty" }
  video: { parser: "nonempty", multi: true }
  nomodeset: { parser: "flag" }
  "vt.global_cursor_default": { parser: "int", min: -1, max: 1 }
  "boot.shell_on_fail": { parser: "flag" }
  copytoram: { parser: "flag" }

  # --- Scheduling, memory, cgroups, power ---
  panic: { parser: "int", min: -1, max: 2147483647 }
  preempt: { parser: "enum", values: ["none" "voluntary" "full" "lazy"] }
  transparent_hugepage: { parser: "enum", values: ["always" "madvise" "never"] }
  hugepages: { parser: "int", min: 0, max: 2147483647 }
  hugepagesz: { parser: "nonempty" }
  default_hugepagesz: { parser: "nonempty" }
  psi: { parser: "bool01" }
  cgroup_no_v1: { parser: "nonempty" }
  cgroup_disable: { parser: "nonempty" }
  nohz: { parser: "on_off" }
  nohz_full: { parser: "nonempty" }
  isolcpus: { parser: "nonempty" }
  rcu_nocbs: { parser: "nonempty" }
  nr_cpus: { parser: "int", min: 1, max: 65535 }
  maxcpus: { parser: "int", min: 0, max: 65535 }
  mem: { parser: "nonempty" }
  memmap: { parser: "nonempty", multi: true }
  crashkernel: { parser: "nonempty" }
  nowatchdog: { parser: "flag" }
  nmi_watchdog: { parser: "enum", values: ["0" "1" "panic" "nopanic"] }
  watchdog_thresh: { parser: "int", min: 0, max: 60 }
  reboot: { parser: "nonempty" }
  efi: { parser: "nonempty" }
  noefi: { parser: "flag" }
  pcie_aspm: { parser: "enum", values: ["off" "force"] }
  intel_pstate: { parser: "enum", values: ["disable" "active" "passive" "force" "no_hwp" "hwp_only" "support_acpi_ppc" "per_cpu_perf_limits"] }
  amd_pstate: { parser: "enum", values: ["disable" "passive" "active" "guided"] }
  mem_sleep_default: { parser: "enum", values: ["s2idle" "shallow" "deep"] }
  acpi_osi: { parser: "nonempty", multi: true }
  acpi_backlight: { parser: "enum", values: ["video" "vendor" "native" "none"] }

  # --- IOMMU / virtualization ---
  iommu: { parser: "nonempty" }
  intel_iommu: { parser: "nonempty" }
  amd_iommu: { parser: "nonempty" }
  "iommu.passthrough": { parser: "bool01" }
  "iommu.strict": { parser: "bool01" }
  "vfio-pci.ids": { parser: "nonempty" }

  # --- Networking & udev ---
  "net.ifnames": { parser: "bool01" }
  biosdevname: { parser: "bool01" }
  "ipv6.disable": { parser: "bool01" }

  # --- zswap.* ---
  "zswap.enabled": { parser: "bool01" }
  "zswap.compressor": { parser: "zswap_compressor" }
  "zswap.zpool": { parser: "zswap_zpool" }
  "zswap.max_pool_percent": { parser: "int", min: 0, max: 100 }
  "zswap.accept_threshold_percent": { parser: "int", min: 0, max: 100 }
  "zswap.shrinker_enabled": { parser: "bool01", since: "6.12" }
  "zswap.exclusive_loads": { parser: "bool01" }

  # --- systemd.* / initrd ---
  "systemd.unified_cgroup_hierarchy": { parser: "bool01" }
  "systemd.show_status": { parser: "enum", values: ["true" "false" "yes" "no" "1" "0" "auto" "error"] }
  "systemd.log_level": { parser: "enum", values: ["emerg" "alert" "crit" "err" "warning" "notice" "info" "debug"] }
  "systemd.unit": { parser: "nonempty" }
  "systemd.mask": { parser: "nonempty", multi: true }
  "systemd.wants": { parser: "nonempty", multi: true }
  "systemd.gpt_auto": { parser: "bool01" }
  "systemd.zram": { parser: "bool01" }
  "rd.systemd.show_status": { parser: "enum", values: ["true" "false" "yes" "no" "1" "0" "auto" "error"] }
  "rd.udev.log_level": { parser: "enum", values: ["emerg" "alert" "crit" "err" "warning" "notice" "info" "debug" "0" "1" "2" "3" "4" "5" "6" "7"] }
  "rd.udev.log_priority": { parser: "enum", values: ["emerg" "alert" "crit" "err" "warning" "notice" "info" "debug" "0" "1" "2" "3" "4" "5" "6" "7"] }
  "udev.log_level": { parser: "enum", values: ["emerg" "alert" "crit" "err" "warning" "notice" "info" "debug" "0" "1" "2" "3" "4" "5" "6" "7"] }
  "udev.log_priority": { parser: "enum", values: ["emerg" "alert" "crit" "err" "warning" "notice" "info" "debug" "0" "1" "2" "3" "4" "5" "6" "7"] }

  # --- Common GPU drivers ---
  "nvidia-drm.modeset": { parser: "bool01" }
  "nvidia-drm.fbdev": { parser: "bool01" }
  "nvidia_drm.modeset": { parser: "bool01" }
  "nvidia_drm.fbdev": { parser: "bool01" }
  "amdgpu.ppfeaturemask": { parser: "nonempty" }
  "amdgpu.dc": { parser: "int", min: -1, max: 1 }
  "amdgpu.dpm": { parser: "int", min: -1, max: 1 }
  "amdgpu.gpu_recovery": { parser: "int", min: -1, max: 1 }
  "i915.enable_guc": { parser: "int", min: -1, max: 7 }
  "i915.enable_fbc": { parser: "int", min: -1, max: 1 }
  "i915.force_probe": { parser: "nonempty" }
}

def version-ge [a: string, b: string]: nothing -> bool {
  let pa = ($a | split row "." | each { into int })
  let pb = ($b | split row "." | each { into int })
  if ($pa.0 != $pb.0) {
    $pa.0 > $pb.0
  } else {
    $pa.1 >= $pb.1
  }
}

def filter-for-version [entries: record, ver: string]: nothing -> record {
  $entries
  | transpose key spec
  | where {|row|
    let since = ($row.spec | get --optional since)
    let until = ($row.spec | get --optional until)
    let ok_since = if $since == null { true } else { version-ge $ver $since }
    let ok_until = if $until == null { true } else { version-ge $until $ver }
    $ok_since and $ok_until
  }
  | each {|row|
    let cleaned = ($row.spec | reject --optional since | reject --optional until)
    # Version-specific enum adjustments
    let adjusted = if $row.key == "preempt" and (not (version-ge $ver "6.12")) {
      $cleaned | update values ["none" "voluntary" "full"]
    } else {
      $cleaned
    }
    { key: $row.key, spec: $adjusted }
  }
  | sort-by key
  | reduce --fold {} {|row, acc| $acc | insert $row.key $row.spec }
}

def enums-for-version [ver: string]: nothing -> record {
  let lsm = if (version-ge $ver "6.12") {
    $ENUMS.lsm
  } else {
    $ENUMS.lsm | where {|x| $x != "ipe" }
  }
  $ENUMS | update lsm $lsm
}

def normalize-proc-key [raw: string]: nothing -> string {
  $raw
  | str replace --regex '^net\.ipv4\.conf\.[^.]+\.' 'net.ipv4.conf.<iface>.'
  | str replace --regex '^net\.ipv4\.neigh\.[^.]+\.' 'net.ipv4.neigh.<iface>.'
  | str replace --regex '^net\.ipv6\.conf\.[^.]+\.' 'net.ipv6.conf.<iface>.'
  | str replace --regex '^net\.ipv6\.neigh\.[^.]+\.' 'net.ipv6.neigh.<iface>.'
}

def probe-live-sysctl []: nothing -> list<string> {
  if not ("/proc/sys" | path exists) {
    error make { msg: "/proc/sys does not exist on this system" }
  }
  let proc = (^find /proc/sys -type f | complete)
  # Some /proc/sys entries may be unreadable without root, so ignore stderr noise
  $proc.stdout
  | lines
  | where {|l| ($l | str starts-with "/proc/sys/") }
  | each {|p|
    $p
    | str replace "/proc/sys/" ""
    | str replace --all "/" "."
    | normalize-proc-key $in
  }
  | uniq
  | sort
}

def main [
  --out-dir: path         # Output directory for generated schema JSON files
  --probe-live            # Probe /proc/sys on the running kernel and print JSON keys
  --verify-live           # Verify non-optional schema sysctl keys against live /proc/sys
  --schema: path          # Schema JSON file to verify (used with --verify-live)
]: nothing -> nothing {
  let script_dir = ($env.CURRENT_FILE | path dirname)
  let target_dir = if $out_dir != null { $out_dir } else { $script_dir }

  if $probe_live {
    probe-live-sysctl | to json --indent 2 | print
    return
  }

  if $verify_live {
    let schema_path = if $schema != null {
      $schema
    } else {
      $target_dir | path join "linux-7.3.json"
    }
    let data = (open $schema_path)
    let live_keys = (probe-live-sysctl)
    let live_set = ($live_keys | reduce --fold {} {|k, acc| $acc | insert $k true })

    mut present = 0
    mut optional_missing = 0
    mut required_missing = []

    for row in ($data.sysctl | transpose key spec) {
      let exists = (($live_set | get --optional $row.key) == true)
      if $exists {
        $present += 1
      } else if (($row.spec | get --optional optional) == true) {
        $optional_missing += 1
      } else {
        $required_missing ++= [$row.key]
      }
    }

    let kernel_rel = (^uname -r | str trim)
    print $"Verified ($schema_path) against live kernel ($kernel_rel):"
    print $"  present in /proc/sys: ($present)"
    print $"  optional not present: ($optional_missing)"
    print $"  required missing:     ($required_missing | length)"
    if ($required_missing | is-not-empty) {
      for k in $required_missing {
        print --stderr $"  MISSING: ($k)"
      }
      exit 1
    }
    return
  }

  mkdir $target_dir
  for ver in $VERSIONS {
    let doc = {
      version: $ver
      sysctl: (filter-for-version $BASE_SYSCTL $ver)
      kernelParams: (filter-for-version $BASE_KERNEL_PARAMS $ver)
      enums: (enums-for-version $ver)
    }
    let dest = ($target_dir | path join $"linux-($ver).json")
    ($doc | to json --indent 2) + "\n" | save --force $dest
    let sc = ($doc.sysctl | columns | length)
    let kp = ($doc.kernelParams | columns | length)
    print $"Wrote ($dest) \(($sc) sysctl keys, ($kp) kernelParams\)"
  }
}
