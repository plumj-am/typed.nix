# Whole-config semantic checks for typed-sysctl.nix.
{
  lib,
  schema,
}:
let
  inherit (builtins)
    foldl'
    ;
  inherit (lib)
    optional
    ;

  # Check whole-config consistency and security advisories.
  # Input:
  #   {
  #     sysctlByKey: { <key> = "<rendered-value>"; ... }
  #     parsedKernelParams: [ { raw, key, hasValue, value, multi } ... ]
  #   }
  # Output: { errors, warnings }
  checkWhole =
    {
      sysctlByKey,
      parsedKernelParams,
    }:
    let
      # 1. Duplicate / conflicting kernelParams with the same non-multi key.
      dupCheck =
        foldl'
          (
            st: p:
            if p.multi then
              st
            else if st.seen ? ${p.key} then
              let
                prev = st.seen.${p.key};
              in
              if prev.raw == p.raw then
                st
                // {
                  warnings = st.warnings ++ [
                    "kernelParams: duplicate parameter `${p.raw}`"
                  ];
                }
              else
                st
                // {
                  errors = st.errors ++ [
                    "kernelParams: conflicting values for `${p.key}` (`${prev.raw}` vs `${p.raw}`; kernel honours the last one)"
                  ];
                }
            else
              st
              // {
                seen = st.seen // {
                  ${p.key} = p;
                };
              }
          )
          {
            seen = { };
            errors = [ ];
            warnings = [ ];
          }
          parsedKernelParams;

      kpByKey = foldl' (acc: p: acc // { ${p.key} = p; }) { } parsedKernelParams;

      # 2. Contradiction: kernel.sysrq = 0 vs sysrq_always_enabled=1 (or bare flag).
      sysrqDisabled = (sysctlByKey."kernel.sysrq" or null) == "0";
      sysrqAlwaysEnabled =
        kpByKey ? sysrq_always_enabled
        && (!kpByKey.sysrq_always_enabled.hasValue || kpByKey.sysrq_always_enabled.value == "1");
      sysrqConflictWarning =
        optional (sysrqDisabled && sysrqAlwaysEnabled)
          "`kernel.sysrq = 0` contradicts `sysrq_always_enabled` in kernelParams (Magic SysRq will remain enabled)";

      # 3. Consistency: net.ipv4.conf.all.forwarding vs net.ipv4.ip_forward.
      hasIpForward = sysctlByKey ? "net.ipv4.ip_forward";
      hasAllForward = sysctlByKey ? "net.ipv4.conf.all.forwarding";
      forwardMismatchWarning =
        optional
          (
            hasIpForward
            && hasAllForward
            && sysctlByKey."net.ipv4.ip_forward" != sysctlByKey."net.ipv4.conf.all.forwarding"
          )
          "`net.ipv4.ip_forward = ${
            sysctlByKey."net.ipv4.ip_forward"
          }` conflicts with `net.ipv4.conf.all.forwarding = ${
            sysctlByKey."net.ipv4.conf.all.forwarding"
          }` (both control the same IPv4 forwarding flag)";

      # 4. Security advisories.
      mitigationsOffWarning = optional (
        kpByKey ? mitigations && kpByKey.mitigations.hasValue && kpByKey.mitigations.value == "off"
      ) "kernelParams: `mitigations=off` disables all CPU vulnerability mitigations";

      fullSysrqWarning =
        optional ((sysctlByKey."kernel.sysrq" or null) == "1")
          "sysctl: `kernel.sysrq = 1` enables all Magic SysRq functions; consider a restricted bitmask or 0";

      suidDumpableWarning =
        optional ((sysctlByKey."fs.suid_dumpable" or null) == "2")
          "sysctl: `fs.suid_dumpable = 2` allows core dumps of SUID binaries (ensure core_pattern is restricted)";

      nokaslrWarning = optional (
        kpByKey ? nokaslr
      ) "kernelParams: `nokaslr` disables Kernel Address Space Layout Randomization (KASLR)";

      noAslrWarning = optional (
        (sysctlByKey."kernel.randomize_va_space" or null) == "0"
      ) "sysctl: `kernel.randomize_va_space = 0` disables userspace ASLR";
    in
    {
      errors = dupCheck.errors;
      warnings =
        dupCheck.warnings
        ++ sysrqConflictWarning
        ++ forwardMismatchWarning
        ++ mitigationsOffWarning
        ++ fullSysrqWarning
        ++ suidDumpableWarning
        ++ nokaslrWarning
        ++ noAslrWarning;
    };
in
{
  inherit checkWhole;
}
