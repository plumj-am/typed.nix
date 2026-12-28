# sysctl.nix

Type-safe, kernel-version-aware eval-time validation and generation for Linux
`sysctl` (`boot.kernel.sysctl`) and kernel command-line parameters
(`boot.kernelParams`).

## Features

- **Versioned kernel schemas**: Ships schemas for Linux `6.6`, `6.12`, `6.18`,
  and `7.3`, with automatic schema selection via `forKernel` (e.g.
  `config.boot.kernelPackages.kernel`) and `introducedIn` / `removedAfter`
  diagnostics.
- **Wildcard interface matching**: Validates `net.ipv4.conf.<iface>.*`,
  `net.ipv4.neigh.<iface>.*`, `net.ipv6.conf.<iface>.*`, and
  `net.ipv6.neigh.<iface>.*` against `all`, `default`, or valid Linux interface
  names (`<= 15` chars).
- **Rich value validation**:
  - NixOS-compatible `bool` coercion (`true`/`false` -> `1`/`0`) for boolean
    sysctls (and opt-in `allowBool` integer sysctls such as
    `net.core.bpf_jit_enable`), rejecting booleans for ordinary integer keys.
  - Signed bounded integers (e.g. `kernel.perf_event_paranoid` `-1..4`),
    bitmasks (`kernel.sysrq` `0..511`), port ranges (`low <= high`), ordered
    integer tuples (`net.ipv4.tcp_rmem`), and enums (`tcp_congestion_control`,
    `default_qdisc`).
  - Strict core `kernelParams` validation (flags vs `key=value`, enums such as
    `vsyscall`, `lockdown`, `mitigations`, `preempt`, comma-separated `lsm`
    lists) alongside `<module>.<param>` support (`allowUnknownModuleParams`).
  - Levenshtein "did you mean?" suggestions for typos.
- **Whole-config semantic checks**:
  - Conflicting/duplicate `kernelParams` with the same non-multi key.
  - `kernel.sysrq = 0` vs `sysrq_always_enabled=1` contradiction warning.
  - `net.ipv4.ip_forward` vs `net.ipv4.conf.all.forwarding` consistency warning.
  - Security advisories (`mitigations=off`, `kernel.sysrq = 1`,
    `fs.suid_dumpable = 2`, `nokaslr`, `kernel.randomize_va_space = 0`).
- **NixOS module**: `nixosModules.default` exposes `sysctl-nix.{sysctl,kernelParams,allowUnknownModuleParams,assertions,warnings}` and wires validated values into `boot.kernel.sysctl` and `boot.kernelParams`.

## Quick Start

```nix
{
  inputs.sysctl-nix.url = "path:/home/jam/projects/sysctl.nix";

  outputs = { nixpkgs, sysctl-nix, ... }: {
    nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        sysctl-nix.nixosModules.default
        {
          sysctl-nix = {
            sysctl = {
              "kernel.sysrq" = 0;
              "net.core.bpf_jit_enable" = false;
              "net.ipv4.conf.eth0.rp_filter" = 1;
            };
            kernelParams = [
              "randomize_kstack_offset=on"
              "vsyscall=none"
              "slab_nomerge"
            ];
          };
        }
      ];
    };
  };
}
```

## Verification

```sh
nix flake check
nu schema/generate.nu --verify-live
nu tests/differential.nu
```
