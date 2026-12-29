# Public library for typed-docker.nix: eval-time validation and generation of
# Docker `daemon.json`.
{
  lib,
  # Docker major version to validate against (e.g. "29"). Defaults to the newest
  # shipped schema; `buildConfig` derives it from the `docker` package when omitted.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ../../lib/strings.nix { inherit lib; };

  supportedVersions = (loadSchema "29").versions;
  newestVersion = lib.last supportedVersions;
  version = if args.version or null == null then newestVersion else toString args.version;

  schema = loadSchema version;
  checks = import ./checks.nix { inherit lib schema; };

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    isAttrs
    listToAttrs
    match
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    optional
    optionals
    ;

  # Extract major version (e.g. "29") from a Docker package version like "29.10.2".
  parseDockerVersion =
    pkgVersion:
    let
      m = match "([0-9]+).*" (toString pkgVersion);
    in
    if m == null then
      throw "typed-docker.nix: cannot parse Docker version from `${toString pkgVersion}`"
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
        olderOrEq = filter (sv: builtins.fromJSON sv <= builtins.fromJSON vs) supportedVersions;
      in
      if olderOrEq != [ ] then
        lib.last olderOrEq
      else
        throw "typed-docker.nix: Docker ${vs} is older than the earliest supported schema (${lib.head supportedVersions})";

  unknownOptionError =
    name:
    let
      intro = schema.introducedIn name;
      rem = schema.removedIn name;
    in
    if intro != null then
      "needs Docker ${intro} or later (validating against Docker ${version})"
    else if rem != null then
      "was removed in Docker ${rem} (validating against Docker ${version})"
    else
      "unknown option${str.didYouMean (attrNames schema.options) name}";

  checkOption =
    name: v:
    if v == null then
      {
        inherit name;
        value = null;
        errors = [ ];
        warnings = [ ];
      }
    else if !(schema.options ? ${name}) then
      {
        inherit name;
        value = null;
        errors = [ (unknownOptionError name) ];
        warnings = [ ];
      }
    else
      let
        spec = schema.options.${name};
        parser = schema.parsers.byType.${spec.type};
        res = parser spec v;
        depWarn = optional (spec.deprecated or false) "option `${name}` is deprecated in Docker ${version}";
      in
      {
        inherit name;
        inherit (res) value errors;
        warnings = depWarn ++ res.warnings;
      };

  checkConfig' =
    rawSettings:
    if !isAttrs rawSettings then
      {
        problems = [
          {
            scope = "settings";
            path = [ ];
            message = "settings must be an attribute set";
          }
        ];
        errors = [ "settings must be an attribute set" ];
        warnings = [ ];
        normalized = { };
        json = null;
        text = null;
      }
    else
      let
        names = attrNames rawSettings;
        checked = map (n: checkOption n rawSettings.${n}) names;

        optProblems = concatMap (
          r:
          map (m: {
            scope = "settings";
            path = [ r.name ];
            message = "`${r.name}`: ${m}";
          }) r.errors
        ) checked;

        optWarnings = concatMap (r: map (m: "`${r.name}`: ${m}") r.warnings) checked;

        normalized = listToAttrs (
          concatMap (
            r:
            optional (r.value != null && r.errors == [ ]) {
              inherit (r) name value;
            }
          ) checked
        );

        wholeRes =
          if optProblems == [ ] then
            checks.checkWhole normalized
          else
            {
              errors = [ ];
              warnings = [ ];
            };

        wholeProblems = map (m: {
          scope = "whole";
          path = [ ];
          message = m;
        }) wholeRes.errors;

        problems = optProblems ++ wholeProblems;
        errors = map (p: p.message) problems;
        warnings = optWarnings ++ wholeRes.warnings;
        json = if errors == [ ] then builtins.toJSON normalized else null;
      in
      {
        inherit
          problems
          errors
          warnings
          normalized
          json
          ;
        text = json;
      };

  report =
    errors:
    "typed-docker.nix: invalid Docker daemon configuration (checked against Docker ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    settings:
    let
      r = checkConfig' settings;
      warned = lib.foldr (w: lib.warn "typed-docker.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        settings = r.normalized;
        inherit (r)
          normalized
          json
          text
          ;
      } r.warnings;

  configModule = import ./modules.nix {
    inherit checkConfig' version;
    dockerLib = public;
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
        settings
        normalized
        json
        text
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      checkOption
      mkConfig
      evalConfig
      ;

    forVersion =
      v:
      import ./. {
        inherit lib;
        version = toString v;
      };

    forDocker =
      dockerPkg:
      import ./. {
        inherit lib;
        version = resolveSchemaVersion (parseDockerVersion dockerPkg.version);
      };

    checkConfig = checkConfig';

    schema = {
      inherit (schema)
        version
        dockerVersion
        options
        missing
        ;
    };

    module = configModule;

    buildConfig =
      {
        pkgs,
        modules ? null,
        config ? null,
        settings ? null,
        specialArgs ? { },
        docker ? pkgs.docker,
        verify ? true,
        name ? "daemon.json",
      }:
      let
        self = if (args.version or null) == null then public.forDocker docker else public;
        rawSettings = if config != null then config else settings;
        evaluated =
          if modules != null then
            self.evalConfig {
              inherit specialArgs;
              modules = [ { _module.args.pkgs = lib.mkDefault pkgs; } ] ++ modules;
            }
          else if rawSettings != null then
            self.mkConfig rawSettings
          else
            throw "typed-docker.nix: buildConfig requires `config`, `settings`, or `modules`";
      in
      import ./build.nix { inherit lib; } {
        inherit
          pkgs
          docker
          verify
          name
          ;
        inherit (evaluated) text;
        passthru = evaluated;
      };

    internal = {
      inherit
        schema
        report
        checkConfig'
        parseDockerVersion
        resolveSchemaVersion
        ;
    };
  };
in
public
