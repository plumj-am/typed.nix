# Module system for sysctl.nix: declares `sysctl`, `kernelParams`,
# `allowUnknownModuleParams`, `assertions`, and `warnings`, tracks file
# locations via `definitionsWithLocations`, and produces one consolidated
# error report.
{
  checkConfig',
  version,
  sysctlLib,
}:
{
  lib,
  config,
  options,
  ...
}:
let
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    filter
    foldl'
    isAttrs
    mkOption
    optional
    optionals
    types
    unique
    ;

  dischargeProperties =
    v:
    let
      t = v._type or null;
    in
    if !isAttrs v then
      [ v ]
    else if t == "merge" then
      concatMap dischargeProperties v.contents
    else if t == "if" then
      optionals v.condition (dischargeProperties v.content)
    else if t == "order" then
      dischargeProperties v.content
    else
      [ v ];

  # Collect the files that defined a value at `path` within `option`.
  filesFor =
    option: path:
    let
      discharge =
        defs:
        lib.filterOverrides (
          concatMap (
            d:
            map (value: {
              inherit (d) file;
              inherit value;
            }) (dischargeProperties d.value)
          ) defs
        );
      descend =
        defs: name:
        concatMap (
          d:
          optional (isAttrs d.value && d.value ? ${name}) {
            inherit (d) file;
            value = d.value.${name};
          }
        ) (discharge defs);
    in
    filter (f: f != (lib.modules.unknownModule or "<unknown-file>")) (
      unique (
        map (d: toString d.file) (discharge (foldl' descend option.definitionsWithLocations path))
      )
    );

  checked = checkConfig' {
    inherit (config) sysctl kernelParams allowUnknownModuleParams;
  };

  attachFiles =
    p:
    let
      files =
        if p.scope == "sysctl" then
          filesFor options.sysctl p.path
        else if p.scope == "kernelParams" then
          filesFor options.kernelParams [ ]
        else
          [ ];
    in
    p // { inherit files; };

  errors = map attachFiles checked.problems;
  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report =
    concatMapStrings (
      e:
      "  - ${e.message}\n"
      + lib.optionalString (e.files != [ ]) "    set in ${concatStringsSep ", " e.files}\n"
    ) errors
    + lib.optionalString (failedAssertions != [ ]) (
      "\nfailed assertions:\n" + concatMapStrings (m: "  - ${m}\n") failedAssertions
    );

  sysctlValueType = lib.mkOptionType {
    name = "sysctlValue";
    description = "sysctl value (bool, int, string, or null)";
    check =
      v:
      v == null || lib.isBool v || lib.isInt v || lib.isString v;
    merge = lib.mergeEqualOption;
  };
in
{
  options = {
    sysctl = mkOption {
      type = types.attrsOf sysctlValueType;
      default = { };
      example = {
        "kernel.sysrq" = 0;
        "net.core.bpf_jit_enable" = false;
        "vm.swappiness" = 10;
      };
      description = ''
        Linux `sysctl` settings (`boot.kernel.sysctl`), validated at eval time
        against the target Linux kernel schema.
      '';
    };

    kernelParams = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [
        "randomize_kstack_offset=on"
        "vsyscall=none"
        "slab_nomerge"
      ];
      description = ''
        Linux kernel command-line parameters (`boot.kernelParams`), validated
        at eval time against the target Linux kernel schema.
      '';
    };

    allowUnknownModuleParams = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether to accept unknown `<module>.<param>=<value>` kernel module
        parameters (e.g. `gpu_unlock.targets=all`) not explicitly listed in
        the schema.
      '';
    };

    assertions = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            assertion = mkOption { type = types.bool; };
            message = mkOption { type = types.str; };
          };
        }
      );
      default = [ ];
      description = "Conditions that must hold, each with the message to fail with if it doesn't.";
    };

    warnings = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Messages to emit during evaluation.";
    };

    problems = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "What `result` reports: { errors, assertions, warnings }.";
    };

    result = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "The validated kernel config: { sysctl, kernelParams, sysctlText, kernelParamsText, renderedSysctl }.";
    };
  };

  config = {
    _module.args.sysctl = sysctlLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "sysctl.nix: invalid kernel configuration (checked against Linux ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "sysctl.nix: ${w}") {
          inherit (config) sysctl kernelParams allowUnknownModuleParams;
          inherit (checked) sysctlText kernelParamsText;
          renderedSysctl = checked.sysctl;
          inherit warnings;
        } warnings;
  };
}
