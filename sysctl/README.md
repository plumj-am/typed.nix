# typed.sysctl

Eval-time validator and generator for Linux `sysctl` (`boot.kernel.sysctl`) and kernel command-line
parameters (`boot.kernelParams`), covering Linux 6.6 through 7.3.

The Linux kernel silently ignores unknown boot parameters, and `boot.kernel.sysctl` only fails at
boot when a key is misspelled or out of range. `typed.sysctl` validates sysctl keys, interface
wildcards, value ranges, and kernel parameters at evaluation time.

## Usage

### NixOS

Import `nixosModules.sysctl` (or `nixosModules.default`) and configure `typed.sysctl`. The module
selects the schema matching `config.boot.kernelPackages.kernel` via `forKernel` and forwards
validated values to `boot.kernel.sysctl` and `boot.kernelParams`.

```nix
{
  imports = [ inputs.typed.nixosModules.sysctl ];

  typed.sysctl = {
    sysctl = {
      "kernel.sysrq" = 0;
      "net.core.bpf_jit_enable" = false;
      "net.ipv4.conf.eth0.rp_filter" = 1;
      "fs.inotify.max_user_watches" = 524288;
    };
    kernelParams = [
      "randomize_kstack_offset=on"
      "vsyscall=none"
      "slab_nomerge"
    ];
  };
}
```

### Standalone

```nix
let
  sc = inputs.typed.lib.sysctl.forVersion "7.3";
in
sc.buildConfig {
  inherit pkgs;
  config = import ./sysctl/examples/hardened.nix;
}
```

## What it checks

- Versioned schemas (`6.6`, `6.12`, `6.18`, `7.3`) with `introducedIn` / `removedAfter` diagnostics
  and spelling suggestions.
- Interface wildcard matching for `net.ipv{4,6}.{conf,neigh}.<iface>.*` (`all`, `default`, or valid
  Linux interface names up to 15 chars).
- Sysctl value parsers: NixOS `bool` coercion (`true`/`false` -> `1`/`0`) on boolean and `allowBool`
  keys, signed bounded integers (`kernel.perf_event_paranoid`), bitmasks (`kernel.sysrq`), port
  ranges (`low <= high`), ordered integer tuples (`net.ipv4.tcp_rmem`, `kernel.printk`), and enums
  (`tcp_congestion_control`, `default_qdisc`).
- Core `kernelParams` (flags vs `key=value`, enums like `vsyscall`, `lockdown`, `mitigations`,
  `preempt`, comma-separated `lsm` lists) plus `<module>.<param>` support (controlled by
  `allowUnknownModuleParams`).
- Whole-config checks: duplicate/conflicting non-multi `kernelParams`, `kernel.sysrq = 0` vs
  `sysrq_always_enabled=1`, `net.ipv4.ip_forward` vs `net.ipv4.conf.all.forwarding`, and security
  warnings (`mitigations=off`, `kernel.sysrq = 1`, `fs.suid_dumpable = 2`, `nokaslr`,
  `kernel.randomize_va_space = 0`).

## API

| Export                                                               | Purpose                                                                                           |
| -------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| `lib.sysctl.mkConfig cfg`                                            | Validate and render `{ sysctl, kernelParams }`; throws on error.                                  |
| `lib.sysctl.checkConfig cfg`                                         | Non-throwing check returning `{ errors, warnings, problems, sysctlText, kernelParamsText }`.      |
| `lib.sysctl.evalConfig { modules, specialArgs ? {} }`                | Evaluate modules with file-location tracking.                                                     |
| `lib.sysctl.buildConfig { pkgs, modules?, config?, verify?, name? }` | Build `etc/sysctl.d/99-typed-sysctl.conf` and `kernel-params.txt`.                                |
| `lib.sysctl.forVersion v`                                            | Bind library to Linux schema version `v`.                                                         |
| `lib.sysctl.forKernel pkg`                                           | Bind library to the schema matching `pkg.version`.                                                |
| `lib.sysctl.module`                                                  | Reusable module (`sysctl`, `kernelParams`, `allowUnknownModuleParams`, `assertions`, `warnings`). |
| `lib.sysctl.schema`                                                  | Active schema metadata (`version`, `sysctl`, `kernelParams`, `missing`).                          |
| `nixosModules.sysctl`                                                | NixOS module exposing `typed.sysctl`.                                                             |

## Schemas & testing

```sh
nix flake check
nu sysctl/schema/generate.nu --verify-live
nu sysctl/tests/differential.nu
nu sysctl/schema/update.nu --dry-run
```
