# Public library for typed-podman.nix.
{
  lib,
  # Podman major.minor version to validate against (e.g. "6.2"). Defaults to
  # the newest shipped schema; `buildConfig` derives it from `podman` when
  # omitted.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ../../lib/strings.nix { inherit lib; };
  parsers = import ./parsers.nix { inherit lib; };
  checks = import ./checks.nix { inherit lib; };
  toml = import ./toml.nix { inherit lib; };

  supportedVersions = (loadSchema "6.2").versions;
  newestVersion = lib.last supportedVersions;
  version = if args.version or null == null then newestVersion else toString args.version;

  schema = loadSchema version;

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    isAttrs
    isList
    match
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    imap0
    optionals
    ;

  # Extract major.minor (e.g. "6.2") from a Podman package version like "6.2.1".
  parsePodmanVersion =
    pkgVersion:
    let
      m = match "([0-9]+\\.[0-9]+).*" (toString pkgVersion);
    in
    if m == null then
      throw "typed-podman.nix: cannot parse Podman version from `${toString pkgVersion}`"
    else
      elemAt m 0;

  # Pick the exact matching schema version, or the newest schema <= target.
  resolveSchemaVersion =
    v:
    let
      vs = toString v;
    in
    if elem vs supportedVersions then
      vs
    else
      let
        olderOrEq = filter (sv: !lib.versionOlder vs sv) supportedVersions;
      in
      if olderOrEq != [ ] then
        lib.last olderOrEq
      else
        throw "typed-podman.nix: Podman ${vs} is older than the earliest supported schema (${lib.head supportedVersions})";

  # --- Normalization --------------------------------------------------------

  # Accept either `{ driver = ...; options = ...; }` or `{ storage = { ... }; }`.
  normalizeStorage =
    raw:
    if isAttrs raw && raw ? storage && isAttrs raw.storage && attrNames raw == [ "storage" ] then
      raw.storage
    else
      raw;

  # --- Per-file validation --------------------------------------------------

  checkContainers =
    cfg:
    if !isAttrs cfg then
      {
        problems = [
          {
            scope = "containers";
            path = [ ];
            message = "containers: must be an attribute set (got ${typeOf cfg})";
          }
        ];
        warnings = [ ];
      }
    else
      let
        sectionsSpec = schema.containers.sections;
        subtables = schema.containers.subtables;
        knownSections = attrNames sectionsSpec;

        results = map (
          sec:
          let
            v = cfg.${sec};
          in
          if v == null then
            {
              problems = [ ];
              warnings = [ ];
            }
          else if !(sectionsSpec ? ${sec}) then
            {
              problems = [
                {
                  scope = "containers";
                  path = [ sec ];
                  message = "containers.${sec}: unknown section${str.didYouMean knownSections sec}";
                }
              ];
              warnings = [ ];
            }
          else
            let
              res = parsers.checkTable {
                context = "containers.${sec}";
                fieldsSpec = sectionsSpec.${sec};
                inherit subtables;
                value = v;
              };
            in
            {
              problems = map (m: {
                scope = "containers";
                path = [ sec ];
                message = m;
              }) res.errors;
              warnings = res.warnings;
            }
        ) (attrNames cfg);
      in
      {
        problems = concatMap (r: r.problems) results;
        warnings = concatMap (r: r.warnings) results;
      };

  checkStorage =
    rawCfg:
    if !isAttrs rawCfg then
      {
        problems = [
          {
            scope = "storage";
            path = [ ];
            message = "storage: must be an attribute set (got ${typeOf rawCfg})";
          }
        ];
        warnings = [ ];
      }
    else
      let
        cfg = normalizeStorage rawCfg;
        topSpec = schema.storage.storage;
        optSpec = schema.storage.options;
        driverSpecs = schema.storage.drivers;
        knownTop = attrNames topSpec ++ [ "options" ];
        knownOpt = attrNames optSpec ++ attrNames driverSpecs;

        topRes = map (
          k:
          let
            v = cfg.${k};
          in
          if v == null then
            {
              problems = [ ];
              warnings = [ ];
            }
          else if k == "options" then
            if !isAttrs v then
              {
                problems = [
                  {
                    scope = "storage";
                    path = [ "options" ];
                    message = "storage.options: must be an attribute set (got ${typeOf v})";
                  }
                ];
                warnings = [ ];
              }
            else
              let
                optRes = map (
                  okKey:
                  let
                    ov = v.${okKey};
                  in
                  if ov == null then
                    {
                      problems = [ ];
                      warnings = [ ];
                    }
                  else if driverSpecs ? ${okKey} then
                    let
                      dr = parsers.checkTable {
                        context = "storage.options.${okKey}";
                        fieldsSpec = driverSpecs.${okKey};
                        value = ov;
                      };
                    in
                    {
                      problems = map (m: {
                        scope = "storage";
                        path = [
                          "options"
                          okKey
                        ];
                        message = m;
                      }) dr.errors;
                      warnings = dr.warnings;
                    }
                  else if optSpec ? ${okKey} then
                    let
                      vr = parsers.checkValue {
                        path = "storage.options.${okKey}";
                        spec = optSpec.${okKey};
                        value = ov;
                      };
                    in
                    {
                      problems = map (m: {
                        scope = "storage";
                        path = [
                          "options"
                          okKey
                        ];
                        message = m;
                      }) vr.errors;
                      warnings = vr.warnings;
                    }
                  else
                    {
                      problems = [
                        {
                          scope = "storage";
                          path = [
                            "options"
                            okKey
                          ];
                          message = "storage.options.${okKey}: unknown key${str.didYouMean knownOpt okKey}";
                        }
                      ];
                      warnings = [ ];
                    }
                ) (attrNames v);
              in
              {
                problems = concatMap (r: r.problems) optRes;
                warnings = concatMap (r: r.warnings) optRes;
              }
          else if topSpec ? ${k} then
            let
              vr = parsers.checkValue {
                path = "storage.${k}";
                spec = topSpec.${k};
                value = v;
              };
              depWarn = lib.optional (topSpec.${k}.deprecated or false
              ) "storage.${k}: option is deprecated in Podman";
            in
            {
              problems = map (m: {
                scope = "storage";
                path = [ k ];
                message = m;
              }) vr.errors;
              warnings = vr.warnings ++ depWarn;
            }
          else
            {
              problems = [
                {
                  scope = "storage";
                  path = [ k ];
                  message = "storage.${k}: unknown key${str.didYouMean knownTop k}";
                }
              ];
              warnings = [ ];
            }
        ) (attrNames cfg);
      in
      {
        problems = concatMap (r: r.problems) topRes;
        warnings = concatMap (r: r.warnings) topRes;
      };

  checkRegistries =
    cfg:
    if !isAttrs cfg then
      {
        problems = [
          {
            scope = "registries";
            path = [ ];
            message = "registries: must be an attribute set (got ${typeOf cfg})";
          }
        ];
        warnings = [ ];
      }
    else
      let
        topSpec = schema.registries.topLevel;
        regSpec = schema.registries.registry;
        mirrorSpec = schema.registries.mirror;
        knownTop = attrNames topSpec;
        knownReg = attrNames regSpec;

        checkMirrorList =
          ctx: mirrors:
          if !isList mirrors then
            {
              problems = [
                {
                  scope = "registries";
                  path = [ "registry" ];
                  message = "${ctx}.mirror: expected a list of mirror attribute sets (got ${typeOf mirrors})";
                }
              ];
              warnings = [ ];
            }
          else
            let
              res = imap0 (
                midx: m:
                let
                  mr = parsers.checkTable {
                    context = "${ctx}.mirror[${toString midx}]";
                    fieldsSpec = mirrorSpec;
                    value = m;
                  };
                in
                {
                  problems = map (msg: {
                    scope = "registries";
                    path = [ "registry" ];
                    message = msg;
                  }) mr.errors;
                  warnings = mr.warnings;
                }
              ) mirrors;
            in
            {
              problems = concatMap (r: r.problems) res;
              warnings = concatMap (r: r.warnings) res;
            };

        checkRegistryItem =
          idx: reg:
          let
            ctx = "registries.registry[${toString idx}]";
          in
          if !isAttrs reg then
            {
              problems = [
                {
                  scope = "registries";
                  path = [ "registry" ];
                  message = "${ctx}: must be an attribute set (got ${typeOf reg})";
                }
              ];
              warnings = [ ];
            }
          else
            let
              res = map (
                k:
                let
                  v = reg.${k};
                in
                if v == null then
                  {
                    problems = [ ];
                    warnings = [ ];
                  }
                else if k == "mirror" then
                  checkMirrorList ctx v
                else if regSpec ? ${k} then
                  let
                    vr = parsers.checkValue {
                      path = "${ctx}.${k}";
                      spec = regSpec.${k};
                      value = v;
                    };
                  in
                  {
                    problems = map (msg: {
                      scope = "registries";
                      path = [ "registry" ];
                      message = msg;
                    }) vr.errors;
                    warnings = vr.warnings;
                  }
                else
                  {
                    problems = [
                      {
                        scope = "registries";
                        path = [ "registry" ];
                        message = "${ctx}.${k}: unknown key${str.didYouMean knownReg k}";
                      }
                    ];
                    warnings = [ ];
                  }
              ) (attrNames reg);
            in
            {
              problems = concatMap (r: r.problems) res;
              warnings = concatMap (r: r.warnings) res;
            };

        topRes = map (
          k:
          let
            v = cfg.${k};
          in
          if v == null then
            {
              problems = [ ];
              warnings = [ ];
            }
          else if k == "registry" then
            if !isList v then
              {
                problems = [
                  {
                    scope = "registries";
                    path = [ "registry" ];
                    message = "registries.registry: expected a list of registry attribute sets (got ${typeOf v})";
                  }
                ];
                warnings = [ ];
              }
            else
              let
                rr = imap0 checkRegistryItem v;
              in
              {
                problems = concatMap (r: r.problems) rr;
                warnings = concatMap (r: r.warnings) rr;
              }
          else if topSpec ? ${k} then
            let
              vr = parsers.checkValue {
                path = "registries.${k}";
                spec = topSpec.${k};
                value = v;
              };
            in
            {
              problems = map (msg: {
                scope = "registries";
                path = [ k ];
                message = msg;
              }) vr.errors;
              warnings = vr.warnings;
            }
          else
            {
              problems = [
                {
                  scope = "registries";
                  path = [ k ];
                  message = "registries.${k}: unknown key${str.didYouMean knownTop k}";
                }
              ];
              warnings = [ ];
            }
        ) (attrNames cfg);
      in
      {
        problems = concatMap (r: r.problems) topRes;
        warnings = concatMap (r: r.warnings) topRes;
      };

  # --- Whole config check & rendering ---------------------------------------

  checkConfig' =
    rawCfg:
    let
      containersCfg = rawCfg.containers or { };
      storageRaw = rawCfg.storage or { };
      registriesCfg = rawCfg.registries or { };

      storageNorm = normalizeStorage storageRaw;

      cRes = checkContainers containersCfg;
      sRes = checkStorage storageRaw;
      rRes = checkRegistries registriesCfg;

      itemProblems = cRes.problems ++ sRes.problems ++ rRes.problems;
      itemWarnings = cRes.warnings ++ sRes.warnings ++ rRes.warnings;

      wholeRes = checks.checkWhole {
        containers = if isAttrs containersCfg then containersCfg else { };
        storage = if isAttrs storageNorm then storageNorm else { };
        registries = if isAttrs registriesCfg then registriesCfg else { };
      };

      wholeProblems = map (m: {
        scope = "whole";
        path = [ ];
        message = m;
      }) wholeRes.errors;

      problems = itemProblems ++ optionals (itemProblems == [ ]) wholeProblems;
      errors = map (p: p.message) problems;
      warnings = itemWarnings ++ optionals (itemProblems == [ ]) wholeRes.warnings;

      cleanContainers = if isAttrs containersCfg then toml.stripNulls containersCfg else { };
      cleanStorage = if isAttrs storageNorm then toml.stripNulls storageNorm else { };
      cleanRegistries = if isAttrs registriesCfg then toml.stripNulls registriesCfg else { };

      storageWrapped = if cleanStorage == { } then { } else { storage = cleanStorage; };

      containersText = toml.renderToml cleanContainers;
      storageText = toml.renderToml storageWrapped;
      registriesText = toml.renderToml cleanRegistries;
    in
    {
      inherit
        problems
        errors
        warnings
        containersText
        storageText
        registriesText
        ;
      nixosContainers = cleanContainers;
      nixosStorage = storageWrapped;
      nixosRegistries = cleanRegistries;
    };

  report =
    errors:
    "typed-podman.nix: invalid Podman configuration (checked against Podman ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawCfg:
    let
      r = checkConfig' rawCfg;
      warned = lib.foldr (w: lib.warn "typed-podman.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        containers = rawCfg.containers or { };
        storage = rawCfg.storage or { };
        registries = rawCfg.registries or { };
        inherit (r)
          containersText
          storageText
          registriesText
          nixosContainers
          nixosStorage
          nixosRegistries
          ;
      } r.warnings;

  configModule = import ./modules.nix {
    inherit checkConfig' version;
    podmanLib = public;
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
        containers
        storage
        registries
        containersText
        storageText
        registriesText
        nixosContainers
        nixosStorage
        nixosRegistries
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      mkConfig
      evalConfig
      ;

    forVersion =
      v:
      import ./. {
        inherit lib;
        version = toString v;
      };

    forPodman =
      podman:
      import ./. {
        inherit lib;
        version = resolveSchemaVersion (parsePodmanVersion podman.version);
      };

    checkConfig = checkConfig';

    schema = {
      inherit (schema)
        version
        sourceVersion
        containers
        storage
        registries
        ;
    };

    module = configModule;

    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        podman ? pkgs.podman,
        verify ? true,
        name ? "podman-config",
      }:
      let
        self = if args.version or null == null then public.forPodman podman else public;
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
          podman
          verify
          name
          ;
        inherit (evaluated)
          containersText
          storageText
          registriesText
          ;
        passthru = evaluated;
      };

    internal = {
      inherit
        schema
        report
        checkConfig'
        parsePodmanVersion
        resolveSchemaVersion
        normalizeStorage
        ;
      inherit (toml) renderToml;
    };
  };
in
public
