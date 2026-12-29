# Public library for typed-openssh.nix. See README.md for usage and examples.
{
  lib,
  # OpenSSH version to validate against (e.g. "10.6"). Defaults to the newest
  # shipped schema; `buildConfig` derives it from the `openssh` package when
  # omitted.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  loadClientSchema = import ./schema.nix {
    inherit lib;
    prefix = "client";
  };
  str = import ./strings.nix { inherit lib; };

  supportedVersions = (loadSchema "10.6").versions;
  newestVersion = lib.last supportedVersions;
  version = if args.version or null == null then newestVersion else args.version;

  schema = loadSchema version;
  clientSchema = loadClientSchema version;
  checks = import ./checks.nix { inherit lib schema; };
  client = import ./client.nix {
    inherit lib;
    schema = clientSchema;
  };

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    foldl'
    isAttrs
    isBool
    isInt
    isList
    isPath
    isString
    length
    match
    typeOf
    ;
  inherit (lib)
    concatLists
    concatMap
    concatMapStrings
    concatStringsSep
    imap0
    mapAttrsToList
    optional
    optionals
    sort
    toLower
    ;

  # Extract "major.minor" from an OpenSSH package version like "10.6p2" or "9.9p1".
  parseOpenSSHVersion =
    pkgVersion:
    let
      m = match "([0-9]+\\.[0-9]+).*" (toString pkgVersion);
    in
    if m == null then
      throw "typed-openssh.nix: cannot parse OpenSSH version from `${toString pkgVersion}`"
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
        throw "typed-openssh.nix: OpenSSH ${v} is older than the earliest supported schema (${lib.head supportedVersions})";

  # --- Value encoding -------------------------------------------------------

  ok = value: {
    inherit value;
    error = null;
  };
  bad = error: {
    value = null;
    inherit error;
  };

  encodeScalar =
    v:
    if isString v then
      ok v
    else if isBool v then
      ok (lib.boolToYesNo v)
    else if isInt v then
      ok (toString v)
    else if isPath v || (isAttrs v && v ? outPath) then
      ok "${v}"
    else
      bad "cannot represent a Nix ${if isAttrs v then "attribute set" else typeOf v} here";

  # Parsers where a Nix list naturally joins with "," (algorithm lists & CIDR lists).
  commaListParsers = [
    "alg_cipher"
    "alg_mac"
    "alg_kex"
    "alg_key_sig"
    "alg_sig"
    "cidr_list_or_none"
  ];

  # Parsers where a Nix list naturally joins with " " into one directive line.
  spaceListParsers = [
    "auth_methods"
    "authorized_keys_file"
    "channel_timeout"
    "ip_qos"
    "per_source_penalties"
    "pubkey_auth_options"
  ];

  # Parsers whose single argument is a filesystem path that must be quoted if
  # it contains whitespace or `#`.
  singlePathParsers = [
    "path"
    "path_or_none"
  ];

  # Quote a value if it contains whitespace/# and is not already double-quoted.
  # Leave strings containing newlines/CR untouched so singleLine reports the raw value.
  quoteArg =
    s:
    if lib.hasInfix "\n" s || lib.hasInfix "\r" s then
      s
    else if lib.hasPrefix "\"" s && lib.hasSuffix "\"" s && builtins.stringLength s >= 2 then
      s
    else
      str.quoteIfNeeded s;

  encodeValue =
    spec: v:
    if isAttrs v && !(v ? outPath) && spec.parser == "subsystem" then
      mapAttrsToList (
        subName: cmd:
        let
          e = encodeScalar cmd;
        in
        if e.error != null then bad "`${subName}`: ${e.error}" else ok "${subName} ${e.value}"
      ) (lib.filterAttrs (_: x: x != null) v)
    else if isAttrs v && !(v ? outPath) && spec.parser == "set_env" then
      mapAttrsToList (
        envName: envVal:
        let
          e = encodeScalar envVal;
        in
        if e.error != null then bad "`${envName}`: ${e.error}" else ok (quoteArg "${envName}=${e.value}")
      ) (lib.filterAttrs (_: x: x != null) v)
    else if isList v then
      if v == [ ] then
        [ (bad "must not be an empty list") ]
      else if elem spec.parser commaListParsers then
        let
          es = map encodeScalar v;
          errs = filter (e: e.error != null) es;
        in
        if errs != [ ] then errs else [ (ok (concatStringsSep "," (map (e: e.value) es))) ]
      else if !spec.multi && elem spec.parser spaceListParsers then
        let
          es = map encodeScalar v;
          errs = filter (e: e.error != null) es;
          fmt = if spec.parser == "authorized_keys_file" then quoteArg else lib.id;
        in
        if errs != [ ] then errs else [ (ok (concatStringsSep " " (map (e: fmt e.value) es))) ]
      else
        map (
          x:
          let
            e = encodeScalar x;
          in
          if e.error != null then
            e
          else if elem spec.parser singlePathParsers || spec.parser == "set_env" then
            ok (quoteArg e.value)
          else
            e
        ) v
    else
      let
        e = encodeScalar v;
      in
      if e.error != null then
        [ e ]
      else if elem spec.parser singlePathParsers then
        [ (ok (quoteArg e.value)) ]
      else
        [ e ];

  # --- Directive validation -------------------------------------------------

  unknownDirectiveError =
    name:
    let
      intro = schema.introducedIn name;
    in
    if intro != null then
      "needs OpenSSH ${intro} or later (validating against ${version})"
    else
      "unknown directive${str.didYouMean (attrNames schema.directives) name}";

  checkDirective =
    {
      inMatch ? false,
    }:
    name: v:
    if v == null then
      {
        canonical =
          let
            r = schema.resolveDirective name;
          in
          if r == null then name else r.canonical;
        lines = [ ];
        errors = [ ];
        warnings = [ ];
      }
    else
      let
        resolved = schema.resolveDirective name;
      in
      if resolved == null then
        {
          canonical = name;
          lines = [ ];
          errors = [ (unknownDirectiveError name) ];
          warnings = [ ];
        }
      else
        let
          p = schema.parsers.${resolved.parser};
          encoded = map (
            e:
            if e.error != null then
              e
            else
              let
                l = str.singleLine e.value;
              in
              if l.error == null then ok l.value else bad "`${str.show e.value}`: ${l.error}"
          ) (encodeValue resolved v);
          encodeErrors = concatMap (e: optional (e.error != null) e.error) encoded;
          lines = map (e: e.value) encoded;
          prefix = s: m: if s == "" then m else "`${str.show s}`: ${m}";

          matchErrors = optional (inMatch && !resolved.match) "not allowed within a Match block";
          multiErrors = optional (
            !resolved.multi && encodeErrors == [ ] && length lines > 1
          ) "takes a single value, but got a list of ${toString (length lines)} (OpenSSH uses first-wins)";
          valueErrors =
            if encodeErrors != [ ] then
              [ ]
            else
              concatMap (
                s:
                let
                  e = p.check s;
                in
                optional (e != null) (prefix s e)
              ) lines;
          valueWarnings =
            optional (resolved.deprecated or false) "directive is deprecated in OpenSSH ${version}"
            ++ optionals (encodeErrors == [ ]) (
              concatMap (
                s:
                let
                  w = p.warn s;
                in
                optional (w != null) (prefix s w)
              ) lines
            );
        in
        {
          canonical = resolved.canonical;
          lines = if encodeErrors == [ ] && matchErrors == [ ] then lines else [ ];
          errors = matchErrors ++ encodeErrors ++ multiErrors ++ valueErrors;
          warnings = valueWarnings;
        };

  # Check an attrset of directives (global or inside a Match block).
  checkDirectiveSet =
    {
      inMatch ? false,
      scope,
      labelPrefix ? "",
    }:
    attrs:
    if !isAttrs attrs then
      {
        entries = [ ];
        byCanonical = { };
        problems = [
          {
            inherit scope;
            path = [ ];
            message = "${labelPrefix}settings must be an attribute set";
          }
        ];
        warnings = [ ];
      }
    else
      let
        rawNames = attrNames attrs;
        checked = map (
          rawName:
          let
            r = checkDirective { inherit inMatch; } rawName attrs.${rawName};
          in
          r // { inherit rawName; }
        ) rawNames;

        # Detect case-insensitive collisions (e.g. `Port` and `port` in the same block).
        collisionCheck =
          foldl'
            (
              st: item:
              let
                k = toLower item.canonical;
              in
              if st.seen ? ${k} then
                st
                // {
                  problems = st.problems ++ [
                    {
                      inherit scope;
                      path = [ item.rawName ];
                      message = "${labelPrefix}${item.rawName}: duplicates `${st.seen.${k}}` (OpenSSH directives are case-insensitive)";
                    }
                  ];
                }
              else
                st
                // {
                  seen = st.seen // {
                    ${k} = item.rawName;
                  };
                }
            )
            {
              seen = { };
              problems = [ ];
            }
            checked;

        dirProblems = concatMap (
          item:
          map (m: {
            inherit scope;
            path = [ item.rawName ];
            message = "${labelPrefix}${item.canonical}: ${m}";
          }) item.errors
        ) checked;

        dirWarnings = concatMap (
          item: map (m: "${labelPrefix}${item.canonical}: ${m}") item.warnings
        ) checked;

        sortedEntries = sort (a: b: a.canonical < b.canonical) (filter (e: e.lines != [ ]) checked);

        byCanonical = builtins.listToAttrs (
          map (e: {
            name = e.canonical;
            value = e.lines;
          }) sortedEntries
        );
      in
      {
        entries = sortedEntries;
        inherit byCanonical;
        problems = collisionCheck.problems ++ dirProblems;
        warnings = dirWarnings;
      };

  # --- Whole config check & rendering ---------------------------------------

  normalizeInput =
    cfg:
    if isAttrs cfg && (cfg ? settings || cfg ? matchBlocks) then
      {
        settings = cfg.settings or { };
        matchBlocks = cfg.matchBlocks or [ ];
      }
    else
      {
        settings = cfg;
        matchBlocks = [ ];
      };

  checkConfig' =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;
      globalRes = checkDirectiveSet {
        inMatch = false;
        scope = "settings";
      } cfg.settings;

      blockResults =
        if !isList cfg.matchBlocks then
          [
            {
              cond = "";
              isAll = false;
              entries = [ ];
              byCanonical = { };
              problems = [
                {
                  scope = "matchBlocks";
                  path = [ ];
                  message = "matchBlocks must be a list";
                }
              ];
              warnings = [ ];
            }
          ]
        else
          imap0 (
            idx: blk:
            let
              prefix = "Match #${toString (idx + 1)}: ";
            in
            if !isAttrs blk then
              {
                cond = "";
                isAll = false;
                entries = [ ];
                byCanonical = { };
                problems = [
                  {
                    scope = "matchBlocks";
                    path = [ ];
                    message = "${prefix}block must be an attribute set with `match` and `settings`";
                  }
                ];
                warnings = [ ];
              }
            else if !(blk ? match) then
              {
                cond = "";
                isAll = false;
                entries = [ ];
                byCanonical = { };
                problems = [
                  {
                    scope = "matchBlocks";
                    path = [ ];
                    message = "${prefix}missing required `match` condition";
                  }
                ];
                warnings = [ ];
              }
            else
              let
                condRes = checks.checkMatchCondition blk.match;
                blkLabel = if condRes.rendered != "" then "Match ${condRes.rendered}: " else prefix;
                setRes = checkDirectiveSet {
                  inMatch = true;
                  scope = "matchBlocks";
                  labelPrefix = blkLabel;
                } (blk.settings or { });
                condProblems = map (m: {
                  scope = "matchBlocks";
                  path = [ ];
                  message = "${prefix}${m}";
                }) condRes.errors;
              in
              {
                cond = condRes.rendered;
                isAll = condRes.isAll;
                inherit (setRes) entries byCanonical;
                problems = condProblems ++ setRes.problems;
                warnings = setRes.warnings;
              }
          ) cfg.matchBlocks;

      directiveProblems = globalRes.problems ++ concatMap (b: b.problems) blockResults;
      directiveWarnings = globalRes.warnings ++ concatMap (b: b.warnings) blockResults;

      wholeRes = checks.checkWhole {
        global = globalRes.byCanonical;
        blocks = map (b: {
          inherit (b) cond isAll;
          settings = b.byCanonical;
        }) blockResults;
      };

      wholeProblems = map (m: {
        scope = "whole";
        path = [ ];
        message = m;
      }) wholeRes.errors;

      problems = directiveProblems ++ optionals (directiveProblems == [ ]) wholeProblems;
      errors = map (p: p.message) problems;
      warnings = directiveWarnings ++ optionals (directiveProblems == [ ]) wholeRes.warnings;

      renderEntries =
        indent: entries:
        concatMapStrings (e: concatMapStrings (l: "${indent}${e.canonical} ${l}\n") e.lines) entries;

      globalText = renderEntries "" globalRes.entries;
      blocksText = concatStringsSep "\n" (
        map (b: "Match ${b.cond}\n" + renderEntries "  " b.entries) blockResults
      );

      text =
        if globalText != "" && blocksText != "" then
          "${globalText}\n${blocksText}"
        else if globalText != "" then
          globalText
        else
          blocksText;
    in
    {
      inherit
        problems
        errors
        warnings
        text
        globalText
        blocksText
        ;
    };

  report =
    errors:
    "typed-openssh.nix: invalid sshd_config (checked against OpenSSH ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;
      r = checkConfig' cfg;
      warned = lib.foldr (w: lib.warn "typed-openssh.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit (cfg) settings matchBlocks;
        inherit (r) text;
      } r.warnings;

  configModule = import ./modules.nix {
    inherit checkConfig' version;
    opensshLib = public;
  };

  clientModule = import ./client-modules.nix {
    opensshLib = public;
    defaultVersion = version;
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
      inherit (eval.config.result) text settings matchBlocks;
    };

  evalClientConfig =
    {
      modules,
      specialArgs ? { },
    }:
    let
      eval = lib.evalModules {
        inherit specialArgs;
        modules = [ clientModule ] ++ modules;
      };
    in
    {
      inherit (eval) config options;
      inherit (eval.config.result)
        text
        globalText
        blocksText
        settings
        hosts
        matches
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      checkDirective
      mkConfig
      evalConfig
      evalClientConfig
      clientModule
      ;
    inherit (client) mkClientConfig validateClient;

    # The same library, validating against another OpenSSH version.
    forVersion =
      v:
      import ./. {
        inherit lib;
        version = v;
      };

    # The same library, deriving the schema version from an OpenSSH package.
    forOpenSSH =
      openssh:
      import ./. {
        inherit lib;
        version = resolveSchemaVersion (parseOpenSSHVersion openssh.version);
      };

    # Validate a config without throwing: { errors, warnings, problems, text }.
    checkConfig = checkConfig';

    # Schema metadata for introspection.
    schema = {
      inherit (schema)
        version
        directives
        matchCriteria
        missing
        ;
      inherit (schema.raw) algorithms enums;
    };

    clientSchema = {
      inherit (clientSchema)
        version
        directives
        matchCriteria
        missing
        ;
      inherit (clientSchema.raw) algorithms enums;
    };

    # NixOS-style module declaring `settings`, `matchBlocks`, `assertions`, `warnings`.
    module = configModule;

    # Build a derivation containing the validated `sshd_config`, optionally
    # verified at build time with `sshd -t -f $out`.
    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        openssh ? pkgs.openssh,
        verify ? true,
        name ? "sshd_config",
      }:
      let
        self = if args.version or null == null then public.forOpenSSH openssh else public;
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
          openssh
          verify
          name
          ;
        inherit (evaluated) text;
        passthru = evaluated;
      };

    # Build a derivation containing the validated `ssh_config`, optionally
    # verified at build time with `ssh -G -F $out testhost`.
    buildClientConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        openssh ? pkgs.openssh,
        verify ? true,
        name ? "ssh_config",
      }:
      let
        self = if args.version or null == null then public.forOpenSSH openssh else public;
        evaluated =
          if config != null then
            self.mkClientConfig config
          else
            self.evalClientConfig {
              inherit specialArgs;
              modules = [ { _module.args.pkgs = lib.mkDefault pkgs; } ] ++ modules;
            };
      in
      import ./build-client.nix { inherit lib; } {
        inherit
          pkgs
          openssh
          verify
          name
          ;
        inherit (evaluated) text;
        passthru = evaluated;
      };

    # For tests.
    internal = {
      inherit
        schema
        clientSchema
        client
        report
        checkConfig'
        parseOpenSSHVersion
        resolveSchemaVersion
        ;
      buildFile = import ./build.nix { inherit lib; };
      buildClientFile = import ./build-client.nix { inherit lib; };
    };
  };
in
public
