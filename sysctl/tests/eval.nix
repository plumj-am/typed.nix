# Pure Nix evaluation tests for typed-sysctl.nix.
# Returns `[]` on success, or a list of `{ name, expected, actual }` failures.
{
  lib,
  pkgs ? null,
}:
let
  sysctlLib = import ../lib { inherit lib; };
  lib66 = sysctlLib.forVersion "6.6";
  lib612 = sysctlLib.forVersion "6.12";
  lib618 = sysctlLib.forVersion "6.18";
  lib73 = sysctlLib.forVersion "7.3";

  hasSubstr = sub: xs: lib.any (lib.hasInfix sub) xs;

  run =
    tests:
    lib.concatMap (
      t:
      if t.ok then
        [ ]
      else
        [
          {
            inherit (t) name;
            detail = t.detail or "assertion failed";
          }
        ]
    ) tests;

  check = name: ok: detail: {
    inherit name ok detail;
  };

  # Test cases
  allTests = [
    # 1. Schema completeness across all supported versions
    (check "schema-versions-nonempty" (
      sysctlLib.supportedVersions == [
        "6.6"
        "6.12"
        "6.18"
        "7.3"
      ]
    ) "got ${builtins.toJSON sysctlLib.supportedVersions}")
    (check "schema-missing-parsers-empty" (lib.all (
      v: (sysctlLib.forVersion v).schema.missing == [ ]
    ) sysctlLib.supportedVersions) "missing parsers in one or more schemas")

    # 2. forKernel version resolution
    (check "forKernel-7.3.10-zen1" (
      (sysctlLib.forKernel { version = "7.3.10-zen1"; }).version == "7.3"
    ) "expected 7.3")
    (check "forKernel-6.15.2-falls-back-to-6.12" (
      (sysctlLib.forKernel { version = "6.15.2"; }).version == "6.12"
    ) "expected 6.12")
    (check "forKernel-6.6.99-exact" ((sysctlLib.forKernel "6.6.99").version == "6.6") "expected 6.6")

    # 3. Version-specific keys (introducedIn / removedAfter)
    (
      let
        r = lib66.checkConfig {
          sysctl = {
            "kernel.hardlockup_sys_info" = "all";
          };
          kernelParams = [ "zswap.shrinker_enabled=1" ];
        };
      in
      check "version-introducedIn" (
        hasSubstr "needs Linux 7.3" r.errors && hasSubstr "needs Linux 6.12" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        r66 = lib66.checkConfig {
          sysctl."kernel.sched_child_runs_first" = 0;
        };
        r73 = lib73.checkConfig {
          sysctl."kernel.sched_child_runs_first" = 0;
        };
      in
      check "version-removedAfter" (
        r66.errors == [ ] && hasSubstr "was removed after Linux 6.6" r73.errors
      ) (builtins.toJSON { inherit r66 r73; })
    )
    (
      let
        r66 = lib66.checkConfig { kernelParams = [ "preempt=lazy" ]; };
        r612 = lib612.checkConfig { kernelParams = [ "preempt=lazy" ]; };
      in
      check "version-preempt-lazy" (r66.errors != [ ] && r612.errors == [ ]) (
        builtins.toJSON { inherit r66 r612; }
      )
    )
    (
      let
        r66 = lib66.checkConfig { kernelParams = [ "lsm=landlock,ipe" ]; };
        r612 = lib612.checkConfig { kernelParams = [ "lsm=landlock,ipe" ]; };
      in
      check "version-lsm-ipe" (r66.errors != [ ] && r612.errors == [ ]) (
        builtins.toJSON { inherit r66 r612; }
      )
    )

    # 4. Wildcard interface matching
    (
      let
        r = lib73.checkConfig {
          sysctl = {
            "net.ipv4.conf.all.rp_filter" = 1;
            "net.ipv4.conf.default.rp_filter" = 1;
            "net.ipv4.conf.eth0.rp_filter" = 2;
            "net.ipv4.conf.tailscale0.rp_filter" = 2;
            "net.ipv6.conf.wg0.disable_ipv6" = true;
            "net.ipv4.neigh.br-lan.gc_stale_time" = 120;
          };
        };
      in
      check "wildcard-interfaces-valid" (r.errors == [ ]) (builtins.toJSON r.errors)
    )
    (
      let
        r = lib73.checkConfig {
          sysctl = {
            "net.ipv4.conf.this_interface_name_is_too_long.rp_filter" = 1;
          };
        };
      in
      check "wildcard-interface-too-long" (hasSubstr "invalid Linux interface name" r.errors) (
        builtins.toJSON r.errors
      )
    )

    # 5. NixOS bool coercion
    (
      let
        r = lib73.checkConfig {
          sysctl = {
            "net.core.bpf_jit_enable" = false;
            "kernel.dmesg_restrict" = true;
            "net.ipv4.tcp_syncookies" = true;
          };
        };
      in
      check "bool-coercion-valid" (
        r.errors == [ ]
        && r.sysctl."net.core.bpf_jit_enable" == "0"
        && r.sysctl."kernel.dmesg_restrict" == "1"
        && r.sysctl."net.ipv4.tcp_syncookies" == "1"
      ) (builtins.toJSON r)
    )
    (
      let
        r = lib73.checkConfig {
          sysctl = {
            "vm.swappiness" = true;
          };
        };
      in
      check "bool-rejected-for-nonbool-int" (hasSubstr "not a Nix boolean" r.errors) (
        builtins.toJSON r.errors
      )
    )

    # 6. Bounds, negative ints, bitmasks, tuples, port ranges, enums
    (
      let
        r = lib73.checkConfig {
          sysctl = {
            "kernel.perf_event_paranoid" = -1;
            "kernel.poweroff_cmd" = "/sbin/poweroff";
            "kernel.printk" = "4";
            "kernel.sysrq" = 176;
            "net.ipv4.ip_local_port_range" = "32768 60999";
            "net.ipv4.tcp_rmem" = "4096 131072 6291456";
            "net.ipv4.tcp_congestion_control" = "bbr";
            "net.core.default_qdisc" = "cake";
          };
        };
      in
      check "valid-complex-sysctls" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = lib73.checkConfig {
          sysctl = {
            "kernel.perf_event_paranoid" = -2;
            "kernel.sysrq" = 512;
            "net.ipv4.ip_local_port_range" = "50000 40000";
            "net.ipv4.tcp_rmem" = "4096 6291456 131072";
            "net.ipv4.tcp_congestion_control" = "cubik";
            "net.core.default_qdisc" = "fq_codl";
          };
        };
      in
      check "invalid-complex-sysctls" (
        builtins.length r.errors == 6
        && hasSubstr "low port (50000) must be <= high port (40000)" r.errors
        && hasSubstr "non-decreasing" r.errors
        && hasSubstr "did you mean `cubic`" r.errors
        && hasSubstr "did you mean `fq_codel`" r.errors
      ) (builtins.toJSON r.errors)
    )

    # 7. kernelParams validation + typos + module params
    (
      let
        r = lib73.checkConfig {
          kernelParams = [
            "randomize_kstack_offset=on"
            "vsyscall=none"
            "slab_nomerge"
            "page_poison=1"
            "page_alloc.shuffle=1"
            "sysrq_always_enabled=0"
            "rootflags=noatime"
            "lsm=landlock,lockdown,yama,integrity,apparmor,bpf,tomoyo,selinux"
            "fbcon=nodefer"
            "gpu_unlock.targets=all"
          ];
        };
      in
      check "kernelParams-real-nixos-valid" (r.errors == [ ] && r.warnings == [ ]) (builtins.toJSON r)
    )
    (
      let
        r = lib73.checkConfig {
          kernelParams = [
            "vsyscall=invalid"
            "lockdown=strict"
            "slab_nomerge=1"
            "lsm=landlock,badlsm"
            "vsyscal=none"
          ];
        };
      in
      check "kernelParams-invalid-values-and-typo" (
        builtins.length r.errors == 5
        && hasSubstr "does not take a value" r.errors
        && hasSubstr "unknown LSM `badlsm`" r.errors
        && hasSubstr "did you mean `vsyscall`" r.errors
      ) (builtins.toJSON r.errors)
    )
    (
      let
        rAllow = lib73.checkConfig {
          allowUnknownModuleParams = true;
          kernelParams = [ "gpu_unlock.targets=all" ];
        };
        rDeny = lib73.checkConfig {
          allowUnknownModuleParams = false;
          kernelParams = [ "gpu_unlock.targets=all" ];
        };
      in
      check "kernelParams-allowUnknownModuleParams" (rAllow.errors == [ ] && rDeny.errors != [ ]) (
        builtins.toJSON { inherit rAllow rDeny; }
      )
    )

    # 8. Sysctl typo didYouMean
    (
      let
        r = lib73.checkConfig {
          sysctl = {
            "vm.swapiness" = 10;
            "net.ipv4.conf.eth0.rp_flter" = 1;
          };
        };
      in
      check "sysctl-didYouMean" (
        hasSubstr "did you mean `vm.swappiness`" r.errors
        && hasSubstr "did you mean `net.ipv4.conf.eth0.rp_filter`" r.errors
      ) (builtins.toJSON r.errors)
    )

    # 9. Whole-config semantic checks
    (
      let
        rConflict = lib73.checkConfig {
          kernelParams = [
            "mitigations=auto"
            "mitigations=off"
          ];
        };
        rDup = lib73.checkConfig {
          kernelParams = [
            "slab_nomerge"
            "slab_nomerge"
          ];
        };
        rMulti = lib73.checkConfig {
          kernelParams = [
            "console=tty0"
            "console=ttyS0,115200n8"
          ];
        };
      in
      check "whole-duplicate-and-conflicting-kernelParams" (
        hasSubstr "conflicting values for `mitigations`" rConflict.errors
        && rDup.errors == [ ]
        && hasSubstr "duplicate parameter `slab_nomerge`" rDup.warnings
        && rMulti.errors == [ ]
        && rMulti.warnings == [ ]
      ) (builtins.toJSON { inherit rConflict rDup rMulti; })
    )
    (
      let
        r = lib73.checkConfig {
          sysctl = {
            "kernel.sysrq" = 0;
            "net.ipv4.ip_forward" = 1;
            "net.ipv4.conf.all.forwarding" = 0;
            "fs.suid_dumpable" = 2;
          };
          kernelParams = [
            "sysrq_always_enabled=1"
            "mitigations=off"
          ];
        };
      in
      check "whole-contradictions-and-security-warnings" (
        r.errors == [ ]
        && hasSubstr "contradicts `sysrq_always_enabled`" r.warnings
        && hasSubstr "conflicts with `net.ipv4.conf.all.forwarding" r.warnings
        && hasSubstr "mitigations=off" r.warnings
        && hasSubstr "fs.suid_dumpable = 2" r.warnings
      ) (builtins.toJSON r.warnings)
    )

    # 10. Module system evalConfig + file-location tracking + examples
    (
      let
        ev = lib73.evalConfig {
          modules = [
            (import ../examples/hardened.nix)
          ];
        };
      in
      check "evalConfig-hardened-example" (
        ev.sysctl."kernel.kptr_restrict" == 2
        && lib.hasInfix "net.core.bpf_jit_enable = 0" ev.sysctlText
        && lib.hasInfix "vsyscall=none" ev.kernelParamsText
      ) "hardened example failed"
    )
    (
      let
        ev = lib.evalModules {
          modules = [
            lib73.module
            {
              _file = "/fake/bad-sysctl.nix";
              sysctl."vm.swappiness" = 999;
            }
          ];
        };
      in
      check "module-file-location-tracking" (
        builtins.length ev.config.problems.errors == 1
        && (builtins.head ev.config.problems.errors).files == [ "/fake/bad-sysctl.nix" ]
      ) (builtins.toJSON ev.config.problems.errors)
    )

    # 11. NixOS module namespace (`typed.sysctl`)
    (
      let
        ev = lib.evalModules {
          specialArgs = { inherit pkgs; };
          modules = [
            ../nixos/module.nix
            (
              { lib, ... }:
              {
                options.boot = {
                  kernelPackages = lib.mkOption { type = lib.types.raw; };
                  kernel.sysctl = lib.mkOption {
                    type = lib.types.attrsOf lib.types.anything;
                    default = { };
                  };
                  kernelParams = lib.mkOption {
                    type = lib.types.listOf lib.types.str;
                    default = [ ];
                  };
                };
              }
            )
            {
              boot.kernelPackages.kernel.version = "7.3.5";
              typed.sysctl = {
                sysctl."kernel.sysrq" = 0;
                kernelParams = [ "slab_nomerge" ];
              };
            }
          ];
        };
      in
      check "nixos-module-typed-sysctl-namespace" (
        ev.config.boot.kernel.sysctl."kernel.sysrq" == 0
        && ev.config.boot.kernelParams == [ "slab_nomerge" ]
      ) "typed.sysctl did not wire into boot.kernel.sysctl and boot.kernelParams"
    )
  ];
in
run allTests
