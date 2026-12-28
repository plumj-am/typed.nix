# Public library for sysctl.nix.
{
  lib,
  # Linux kernel version to validate against (e.g. "7.3"). Defaults to the
  # newest shipped schema; `forKernel` derives it from a kernel derivation.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ./strings.nix { inherit lib; };

  supportedVersions = (loadSchema "7.3").versions;
  newestVersion = lib.last supportedVersions;
  version = if args.version or null == null then newestVersion else args.version;

  schema = loadSchema version;
  checks = import ./checks.nix { inherit lib schema; };

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    isAttrs
    isBool
    isInt
    isList
    isString
    match
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    imap0
    optional
    optionals
    sort
    ;

  # Extract "major.minor" from a kernel version string like "7.3.10-zen1" or "6.12.8".
  parseKernelVersion =
    kver:
    let
      m = match "([0-9]+\\.[0-9]+).*" (toString kver);
    in
    if m == null then
      throw "sysctl.nix: cannot parse Linux kernel version from `${toString kver}`"
    else
      elemAt m 0;

  # Pick the exact matching schema version, or the newest schema <= target.
  resolveSchemaVersion =
    v:
    if elem v supportedVersions then
      v
    else
      let
        olderOrEq = filter (sv: !lib.versionOlder v sv) supportedVersions;
      in
      if olderOrEq != [ ] then
        lib.last olderOrEq
      else
        throw "sysctl.nix: Linux ${v} is older than the earliest supported schema (${lib.head supportedVersions})";

  # --- Sysctl validation ----------------------------------------------------

  unknownSysctlError =
    key:
    let
      intro = schema.sysctlIntroducedIn key;
      removedAfter = schema.sysctlRemovedAfter key;
      w = schema.parseWildcardKey key;
      candidates =
        if w != null then
          map (
            k:
            lib.replaceStrings [ "<iface>" ] [ w.iface ] k
          ) (attrNames schema.sysctl)
        else
          attrNames schema.sysctl;
    in
    if intro != null then
      "needs Linux ${intro} or later (validating against ${version})"
    else if removedAfter != null then
      "was removed after Linux ${removedAfter} (validating against ${version})"
    else
      "unknown sysctl key${str.didYouMean candidates key}";

  encodeSysctlValue =
    spec: v:
    let
      acceptsBool = spec.parser == "bool01" || (spec.allowBool or false);
    in
    if isBool v then
      if acceptsBool then
        {
          value = if v then "1" else "0";
          error = null;
        }
      else
        {
          value = null;
          error = "expected a ${spec.parser} value, not a Nix boolean";
        }
    else if isInt v then
      {
        value = toString v;
        error = null;
      }
    else if isString v then
      str.singleLine v
    else
      {
        value = null;
        error = "cannot represent a Nix ${if isAttrs v then "attribute set" else typeOf v} as a sysctl value";
      };

  checkSysctl =
    key: v:
    if v == null then
      {
        canonical = key;
        value = null;
        errors = [ ];
        warnings = [ ];
      }
    else
      let
        resolved = schema.resolveSysctl key;
      in
      if resolved == null then
        {
          canonical = key;
          value = null;
          errors = [ (unknownSysctlError key) ];
          warnings = [ ];
        }
      else if resolved.invalidInterface != null then
        {
          canonical = key;
          value = null;
          errors = [
            "invalid Linux interface name `${resolved.invalidInterface}` (must be 1-15 characters matching [A-Za-z0-9_-])"
          ];
          warnings = [ ];
        }
      else
        let
          enc = encodeSysctlValue resolved v;
          parser = schema.parsers.sysctl.${resolved.parser};
          valErr =
            if enc.error != null then
              null
            else
              parser resolved enc.value;
          fmtErr =
            if enc.error != null then
              enc.error
            else if valErr != null then
              "`${str.show enc.value}`: ${valErr}"
            else
              null;
        in
        {
          canonical = resolved.canonical;
          value = if fmtErr == null then enc.value else null;
          errors = optional (fmtErr != null) fmtErr;
          warnings = [ ];
        };

  # --- kernelParams validation ----------------------------------------------

  parseKernelParamToken =
    raw:
    let
      line = str.singleLine raw;
    in
    if line.error != null then
      {
        error = line.error;
        parsed = null;
      }
    else if raw == "" then
      {
        error = "kernel parameter must not be empty";
        parsed = null;
      }
    else if str.matches ".*[ \t].*" raw then
      {
        error = "kernel parameter contains whitespace (pass each parameter as a separate list element)";
        parsed = null;
      }
    else
      let
        eqMatch = match "([^=]+)=(.*)" raw;
      in
      if eqMatch != null then
        {
          error = null;
          parsed = {
            inherit raw;
            key = elemAt eqMatch 0;
            hasValue = true;
            value = elemAt eqMatch 1;
          };
        }
      else
        {
          error = null;
          parsed = {
            inherit raw;
            key = raw;
            hasValue = false;
            value = "";
          };
        };

  checkKernelParam =
    {
      allowUnknownModuleParams ? true,
    }:
    raw:
    if !isString raw then
      {
        parsed = null;
        errors = [ "expected a string, got ${typeOf raw}" ];
        warnings = [ ];
      }
    else
      let
        tok = parseKernelParamToken raw;
      in
      if tok.error != null then
        {
          parsed = null;
          errors = [ "`${str.show raw}`: ${tok.error}" ];
          warnings = [ ];
        }
      else
        let
          p = tok.parsed;
          resolved = schema.resolveKernelParam p.key;
        in
        if resolved != null then
          let
            parser = schema.parsers.kernelParams.${resolved.parser};
            valErr = parser resolved {
              inherit (p) hasValue value;
            };
          in
          {
            parsed = p // { multi = resolved.multi or false; };
            errors = optional (valErr != null) "`${str.show raw}`: ${valErr}";
            warnings = [ ];
          }
        else
          let
            intro = schema.kernelParamIntroducedIn p.key;
          in
          if intro != null then
            {
              parsed = null;
              errors = [
                "`${p.key}`: needs Linux ${intro} or later (validating against ${version})"
              ];
              warnings = [ ];
            }
          else if allowUnknownModuleParams && str.isValidModuleParam p.key then
            if p.hasValue && p.value == "" then
              {
                parsed = null;
                errors = [ "`${str.show raw}`: module parameter value after `=` must not be empty" ];
                warnings = [ ];
              }
            else
              {
                parsed = p // { multi = false; };
                errors = [ ];
                warnings = [ ];
              }
          else
            {
              parsed = null;
              errors = [
                "`${p.key}`: unknown kernel parameter${str.didYouMean (attrNames schema.kernelParams) p.key}"
              ];
              warnings = [ ];
            };

  # --- Whole config check & rendering ---------------------------------------

  normalizeInput =
    cfg:
    if isAttrs cfg then
      {
        sysctl = cfg.sysctl or { };
        kernelParams = cfg.kernelParams or [ ];
        allowUnknownModuleParams = cfg.allowUnknownModuleParams or true;
      }
    else
      throw "sysctl.nix: configuration must be an attribute set with `sysctl` and/or `kernelParams`";

  checkConfig' =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;

      sysctlRes =
        if !isAttrs cfg.sysctl then
          {
            entries = [ ];
            byKey = { };
            problems = [
              {
                scope = "sysctl";
                path = [ ];
                message = "sysctl must be an attribute set";
              }
            ];
            warnings = [ ];
          }
        else
          let
            keys = sort (a: b: a < b) (attrNames cfg.sysctl);
            checked = map (k: (checkSysctl k cfg.sysctl.${k}) // { rawKey = k; }) keys;
            validEntries = filter (e: e.value != null && e.errors == [ ]) checked;
            problems = concatMap (
              e:
              map (m: {
                scope = "sysctl";
                path = [ e.rawKey ];
                message = "${e.canonical}: ${m}";
              }) e.errors
            ) checked;
            warnings = concatMap (
              e: map (m: "${e.canonical}: ${m}") e.warnings
            ) checked;
            byKey = builtins.listToAttrs (
              map (e: {
                name = e.canonical;
                value = e.value;
              }) validEntries
            );
          in
          {
            entries = validEntries;
            inherit byKey problems warnings;
          };

      kpRes =
        if !isList cfg.kernelParams then
          {
            parsed = [ ];
            problems = [
              {
                scope = "kernelParams";
                path = [ ];
                message = "kernelParams must be a list of strings";
              }
            ];
            warnings = [ ];
          }
        else
          let
            checked = imap0 (
              idx: raw:
              (checkKernelParam {
                inherit (cfg) allowUnknownModuleParams;
              } raw)
              // {
                inherit idx raw;
              }
            ) cfg.kernelParams;
            parsed = concatMap (e: optional (e.parsed != null && e.errors == [ ]) e.parsed) checked;
            problems = concatMap (
              e:
              map (m: {
                scope = "kernelParams";
                path = [ ];
                message = "kernelParams[${toString e.idx}]: ${m}";
              }) e.errors
            ) checked;
            warnings = concatMap (
              e: map (m: "kernelParams[${toString e.idx}]: ${m}") e.warnings
            ) checked;
          in
          {
            inherit parsed problems warnings;
          };

      itemProblems = sysctlRes.problems ++ kpRes.problems;
      itemWarnings = sysctlRes.warnings ++ kpRes.warnings;

      wholeRes = checks.checkWhole {
        sysctlByKey = sysctlRes.byKey;
        parsedKernelParams = kpRes.parsed;
      };

      wholeProblems = map (m: {
        scope = "whole";
        path = [ ];
        message = m;
      }) wholeRes.errors;

      problems = itemProblems ++ optionals (itemProblems == [ ]) wholeProblems;
      errors = map (p: p.message) problems;
      warnings = itemWarnings ++ optionals (itemProblems == [ ]) wholeRes.warnings;

      sysctlText = concatMapStrings (e: "${e.canonical} = ${e.value}\n") sysctlRes.entries;
      kernelParamsText =
        if kpRes.parsed == [ ] then
          ""
        else
          "${concatStringsSep " " (map (p: p.raw) kpRes.parsed)}\n";
    in
    {
      inherit
        problems
        errors
        warnings
        sysctlText
        kernelParamsText
        ;
      sysctl = sysctlRes.byKey;
      kernelParams = map (p: p.raw) kpRes.parsed;
    };

  report =
    errors:
    "sysctl.nix: invalid kernel configuration (checked against Linux ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;
      r = checkConfig' cfg;
      warned = lib.foldr (w: lib.warn "sysctl.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit (cfg) sysctl kernelParams allowUnknownModuleParams;
        inherit (r) sysctlText kernelParamsText;
        renderedSysctl = r.sysctl;
      } r.warnings;

  configModule = import ./modules.nix {
    inherit checkConfig' version;
    sysctlLib = public;
  };

  evalConfig =
    {
      modules,
      specialArgs ? { },
    }:
    let
      eval = lib.evalModules {
        inherit specialArgs;
        modules = [ configModule ] ++ modules;
      };
    in
    {
      inherit (eval) config options;
      inherit (eval.config.result)
        sysctl
        kernelParams
        sysctlText
        kernelParamsText
        renderedSysctl
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      checkSysctl
      checkKernelParam
      mkConfig
      evalConfig
      ;

    # The same library, validating against another Linux kernel version.
    forVersion =
      v:
      import ./. {
        inherit lib;
        version = v;
      };

    # The same library, deriving the schema version from a kernel derivation
    # (e.g. `config.boot.kernelPackages.kernel`).
    forKernel =
      kernel:
      let
        kver =
          if isString kernel then
            kernel
          else if isAttrs kernel && kernel ? version then
            kernel.version
          else
            throw "sysctl.nix: forKernel expects a kernel derivation with `.version` or a version string";
      in
      import ./. {
        inherit lib;
        version = resolveSchemaVersion (parseKernelVersion kver);
      };

    # Validate a config without throwing:
    #   { errors, warnings, problems, sysctlText, kernelParamsText, sysctl, kernelParams }
    checkConfig = checkConfig';

    # Schema metadata for introspection.
    schema = {
      inherit (schema)
        version
        sysctl
        kernelParams
        missing
        ;
      inherit (schema.raw) enums;
    };

    # NixOS-style module declaring `sysctl`, `kernelParams`,
    # `allowUnknownModuleParams`, `assertions`, `warnings`.
    module = configModule;

    # Build a derivation containing `etc/sysctl.d/99-sysctl-nix.conf` and
    # `kernel-params.txt`, optionally verifying syntax at build time.
    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        kernel ? null,
        verify ? true,
        name ? "sysctl-nix-config",
      }:
      let
        self =
          if args.version or null == null && kernel != null then
            public.forKernel kernel
          else
            public;
        evaluated =
          if config != null then
            self.mkConfig config
          else
            self.evalConfig {
              inherit specialArgs;
              modules = [ { _module.args.pkgs = lib.mkDefault pkgs; } ] ++ modules;
            };
      in
      import ./build.nix { inherit lib; } {
        inherit
          pkgs
          verify
          name
          ;
        inherit (evaluated) sysctlText kernelParamsText;
        passthru = evaluated;
      };

    # For tests.
    internal = {
      inherit
        schema
        report
        checkConfig'
        parseKernelVersion
        resolveSchemaVersion
        ;
      buildFile = import ./build.nix { inherit lib; };
    };
  };
in
public
