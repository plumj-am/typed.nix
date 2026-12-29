# Public library for typed-fstab.nix.
{
  lib,
  # Schema version (e.g. "7.4"). Defaults to the newest shipped schema.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ../../lib/strings.nix { inherit lib; };

  supportedVersions = (loadSchema "7.4").versions;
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
    isInt
    isList
    isString
    length
    match
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    hasInfix
    hasPrefix
    imap0
    optional
    optionals
    sort
    ;

  # Escape whitespace in fstab fields per fstab(5) (\040 for space, \011 for tab).
  escapeFstabField = s: lib.replaceStrings [ " " "\t" ] [ "\\040" "\\011" ] s;

  # --- Mount option parsing & validation ------------------------------------

  parseOptionToken =
    raw:
    if !isString raw then
      {
        error = "expected a string mount option, got ${typeOf raw}";
        parsed = null;
      }
    else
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
          error = "mount option must not be empty";
          parsed = null;
        }
      else if str.matches ".*[ \t].*" raw then
        {
          error = "mount option contains whitespace";
          parsed = null;
        }
      else if hasInfix "," raw then
        {
          error = "mount option contains `,` (pass each option as a separate list element)";
          parsed = null;
        }
      else if hasPrefix "=" raw then
        {
          error = "mount option name before `=` must not be empty";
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

  checkSingleOption =
    fsType: raw:
    let
      tok = parseOptionToken raw;
    in
    if tok.error != null then
      {
        parsed = null;
        errors = [ "`${if isString raw then str.show raw else typeOf raw}`: ${tok.error}" ];
        warnings = [ ];
      }
    else
      let
        p = tok.parsed;
        spec = schema.resolveOption fsType p.key;
        isSystemdPrefixed = hasPrefix "x-systemd." p.key;
        isGenericXOpt = (hasPrefix "x-" p.key || hasPrefix "X-" p.key) && !isSystemdPrefixed;
        isStrict = schema.hasStrictFsOptions fsType;
      in
      if spec != null then
        let
          valMode = spec.value;
          parser = schema.parsers.${spec.parser};
          valErr =
            if valMode == "none" && p.hasValue then
              "option `${p.key}` does not take a value"
            else if valMode == "required" && !p.hasValue then
              "option `${p.key}` requires a value"
            else if p.hasValue then
              parser spec p.value
            else
              null;
        in
        {
          parsed = p // {
            inherit spec;
          };
          errors = optional (valErr != null) "`${str.show raw}`: ${valErr}";
          warnings = [ ];
        }
      else if isSystemdPrefixed then
        {
          parsed = null;
          errors = [
            "`${p.key}`: unknown systemd mount option${str.didYouMean (attrNames schema.systemd) p.key}"
          ];
          warnings = [ ];
        }
      else if isGenericXOpt then
        {
          parsed = p // {
            spec = null;
          };
          errors = [ ];
          warnings = [ ];
        }
      else if isStrict then
        {
          parsed = null;
          errors = [
            "`${p.key}`: unknown mount option for `${fsType}`${str.didYouMean (schema.candidateOptionsFor fsType) p.key}"
          ];
          warnings = [ ];
        }
      else
        # Non-strict fsType (e.g. `auto`, `fuse.sshfs`, `virtiofs`): VFS and x-systemd.*
        # were already validated above; accept fs-specific helper options.
        {
          parsed = p // {
            spec = null;
          };
          errors = [ ];
          warnings = [ ];
        };

  # Standalone mount options validator:
  #   validateMountOptions { fsType = "btrfs"; options = [ "subvol=@" "compress=zstd:3" ]; }
  validateMountOptions =
    {
      fsType ? "auto",
      options,
    }:
    if !isString fsType || fsType == "" then
      {
        errors = [ "fsType must be a non-empty string" ];
        warnings = [ ];
        options = [ ];
        parsed = [ ];
      }
    else if !isList options then
      {
        errors = [ "options must be a list of strings" ];
        warnings = [ ];
        options = [ ];
        parsed = [ ];
      }
    else
      let
        fsTypeErrors = optional (!schema.isKnownFsType fsType) (
          "unknown filesystem type `${fsType}`${str.didYouMean schema.allKnownFsTypes fsType}"
        );
        checked = map (checkSingleOption fsType) options;
        itemErrors = concatMap (c: c.errors) checked;
        itemWarnings = concatMap (c: c.warnings) checked;
        parsed = concatMap (c: optional (c.parsed != null && c.errors == [ ]) c.parsed) checked;
        cross = checks.checkOptionList fsType parsed;
      in
      {
        errors = fsTypeErrors ++ itemErrors ++ cross.errors;
        warnings = itemWarnings ++ cross.warnings;
        options = map (p: p.raw) parsed;
        inherit parsed;
      };

  # --- Mount entry validation & fstab rendering -----------------------------

  checkFieldStr =
    fieldName: allowEmpty: v:
    if !isString v then
      [ "${fieldName} must be a string, got ${typeOf v}" ]
    else
      let
        line = str.singleLine v;
      in
      if line.error != null then
        [ "${fieldName}: ${line.error}" ]
      else if !allowEmpty && v == "" then
        [ "${fieldName} must not be empty" ]
      else
        [ ];

  pseudoFsTypes = [
    "tmpfs"
    "proc"
    "sysfs"
    "devtmpfs"
    "devpts"
    "ramfs"
    "efivarfs"
    "cgroup2"
    "debugfs"
    "tracefs"
    "securityfs"
    "hugetlbfs"
    "mqueue"
    "pstore"
    "bpf"
    "binfmt_misc"
    "overlay"
  ];

  normalizeEntry =
    mountKey: raw:
    let
      mountPoint = raw.mountPoint or mountKey;
      fsType = raw.fsType or "auto";
      device =
        if raw.device or null != null then
          raw.device
        else if raw.label or null != null then
          "/dev/disk/by-label/${raw.label}"
        else if elem fsType pseudoFsTypes then
          fsType
        else
          null;
      options = raw.options or [ "defaults" ];
      dump = raw.dump or 0;
      pass = raw.pass or 0;
    in
    {
      inherit
        mountPoint
        device
        fsType
        options
        dump
        pass
        ;
    };

  validateEntry =
    raw:
    let
      entry = normalizeEntry (raw.mountPoint or "") raw;
      mpErrors =
        checkFieldStr "mountPoint" false entry.mountPoint
        ++ optional (
          isString entry.mountPoint
          && entry.mountPoint != ""
          && entry.mountPoint != "none"
          && entry.mountPoint != "swap"
          && !hasPrefix "/" entry.mountPoint
        ) "mountPoint `${entry.mountPoint}` must be an absolute path (or `none`/`swap`)";

      devErrors =
        if entry.device == null then
          [ "device (or label) must be set" ]
        else
          checkFieldStr "device" false entry.device;

      fsErrors = checkFieldStr "fsType" false entry.fsType;

      dumpErrors =
        if !isInt entry.dump then
          [ "dump must be an integer (0 or 1), got ${typeOf entry.dump}" ]
        else if entry.dump != 0 && entry.dump != 1 then
          [ "dump must be 0 or 1, got ${toString entry.dump}" ]
        else
          [ ];

      passErrors =
        if !isInt entry.pass then
          [ "pass must be an integer (0, 1, or 2), got ${typeOf entry.pass}" ]
        else if entry.pass < 0 || entry.pass > 2 then
          [ "pass must be 0, 1, or 2, got ${toString entry.pass}" ]
        else
          [ ];

      optRes =
        if fsErrors == [ ] then
          validateMountOptions {
            inherit (entry) fsType options;
          }
        else
          {
            errors = [ ];
            warnings = [ ];
            options = [ ];
            parsed = [ ];
          };

      entryCross =
        if mpErrors == [ ] && fsErrors == [ ] && dumpErrors == [ ] && passErrors == [ ] then
          checks.checkEntry entry optRes.parsed
        else
          {
            errors = [ ];
            warnings = [ ];
          };

      errors =
        mpErrors ++ devErrors ++ fsErrors ++ dumpErrors ++ passErrors ++ optRes.errors ++ entryCross.errors;
      warnings = optRes.warnings ++ entryCross.warnings;

      renderedOpts = if optRes.options == [ ] then "defaults" else concatStringsSep "," optRes.options;
      line =
        if errors == [ ] then
          "${escapeFstabField entry.device} ${escapeFstabField entry.mountPoint} ${entry.fsType} ${renderedOpts} ${toString entry.dump} ${toString entry.pass}"
        else
          null;
    in
    {
      inherit
        entry
        errors
        warnings
        line
        ;
    };

  # --- Whole config check & rendering ---------------------------------------

  normalizeInput =
    cfg:
    if isAttrs cfg then
      if cfg ? fileSystems then { inherit (cfg) fileSystems; } else { fileSystems = cfg; }
    else
      throw "typed-fstab.nix: configuration must be an attribute set of mount points or `{ fileSystems = ...; }`";

  checkConfig' =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;
    in
    if !isAttrs cfg.fileSystems then
      {
        problems = [
          {
            scope = "fileSystems";
            path = [ ];
            message = "fileSystems must be an attribute set";
          }
        ];
        errors = [ "fileSystems must be an attribute set" ];
        warnings = [ ];
        text = "";
        entryCount = 0;
        fileSystems = { };
      }
    else
      let
        keys = sort (a: b: a < b) (attrNames cfg.fileSystems);
        checked = map (
          k:
          let
            rawEntry = cfg.fileSystems.${k};
          in
          if !isAttrs rawEntry then
            {
              rawKey = k;
              entry = null;
              errors = [ "entry must be an attribute set, got ${typeOf rawEntry}" ];
              warnings = [ ];
              line = null;
            }
          else
            (validateEntry (rawEntry // { mountPoint = rawEntry.mountPoint or k; })) // { rawKey = k; }
        ) keys;

        itemProblems = concatMap (
          c:
          map (m: {
            scope = "fileSystems";
            path = [ c.rawKey ];
            message = "fileSystems.\"${c.rawKey}\": ${m}";
          }) c.errors
        ) checked;

        itemWarnings = concatMap (c: map (m: "fileSystems.\"${c.rawKey}\": ${m}") c.warnings) checked;

        validEntries = map (c: c.entry) (filter (c: c.entry != null && c.errors == [ ]) checked);
        wholeRes = checks.checkWhole validEntries;

        wholeProblems = map (m: {
          scope = "whole";
          path = [ ];
          message = m;
        }) wholeRes.errors;

        problems = itemProblems ++ optionals (itemProblems == [ ]) wholeProblems;
        errors = map (p: p.message) problems;
        warnings = itemWarnings ++ optionals (itemProblems == [ ]) wholeRes.warnings;

        lines = concatMap (c: optional (c.line != null) c.line) checked;
        text = if lines == [ ] then "" else "${concatStringsSep "\n" lines}\n";
      in
      {
        inherit
          problems
          errors
          warnings
          text
          ;
        entryCount = length lines;
        fileSystems = cfg.fileSystems;
      };

  report =
    errors:
    "typed-fstab.nix: invalid fstab configuration (schema ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;
      r = checkConfig' cfg;
      warned = lib.foldr (w: lib.warn "typed-fstab.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit (cfg) fileSystems;
        inherit (r) text entryCount warnings;
      } r.warnings;

  configModule = import ./modules.nix {
    inherit checkConfig' version;
    fstabLib = public;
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
        fileSystems
        text
        entryCount
        warnings
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      validateMountOptions
      validateEntry
      mkConfig
      evalConfig
      ;

    forVersion =
      v:
      import ./. {
        inherit lib;
        version = v;
      };

    checkConfig = checkConfig';

    schema = {
      inherit (schema)
        version
        vfs
        systemd
        filesystems
        fsAliases
        contradictions
        allKnownFsTypes
        missing
        ;
    };

    module = configModule;

    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        verify ? true,
        name ? "typed-fstab-config",
      }:
      let
        evaluated =
          if config != null then
            public.mkConfig config
          else
            public.evalConfig {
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
        inherit (evaluated) text entryCount;
        passthru = evaluated;
      };

    internal = {
      inherit
        schema
        report
        checkConfig'
        parseOptionToken
        escapeFstabField
        ;
      buildFile = import ./build.nix { inherit lib; };
    };
  };
in
public
