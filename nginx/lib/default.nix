# Public library for typed-nginx.nix. See README.md for usage and examples.
{
  lib,
  # nginx schema version to validate against (e.g. "1.30"). Defaults to the
  # newest shipped schema; `buildConfig` derives it from the `nginx` package
  # when omitted.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ../../lib/strings.nix { inherit lib; };
  parsers = import ./parsers.nix { inherit lib; };
  checks = import ./checks.nix { inherit lib; };

  # Discover available versions via a lightweight readDir of ../schema.
  schemaFiles = builtins.filter (n: builtins.match "nginx-[0-9]+\\.[0-9]+\\.json" n != null) (
    builtins.attrNames (builtins.readDir ../schema)
  );
  supportedVersions = lib.sort lib.versionOlder (
    map (n: builtins.elemAt (builtins.match "nginx-([0-9]+\\.[0-9]+)\\.json" n) 0) schemaFiles
  );
  newestVersion = lib.last supportedVersions;
  version = if args.version or null == null then newestVersion else args.version;

  schema = loadSchema version;

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    isAttrs
    isBool
    isInt
    isList
    isPath
    isString
    match
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    imap0
    mapAttrsToList
    optional
    optionals
    optionalString
    sort
    ;

  # Extract "major.minor" from an nginx package version like "1.30.9" or "1.31.11".
  parseNginxVersion =
    pkgVersion:
    let
      m = match "([0-9]+\\.[0-9]+).*" (toString pkgVersion);
    in
    if m == null then
      throw "typed-nginx.nix: cannot parse nginx version from `${toString pkgVersion}`"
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
        throw "typed-nginx.nix: nginx ${v} is older than the earliest supported schema (${lib.head supportedVersions})";

  # --- Value encoding -------------------------------------------------------

  ok = value: {
    inherit value;
    error = null;
  };
  bad = error: {
    value = null;
    inherit error;
  };

  isNoargsOnly = spec: spec.arity == [ "noargs" ];

  # Directives where a Nix attrset `{ Key = "val"; }` naturally encodes as
  # repeated `<directive> <Key> <val>;` lines.
  kvDirectives = [
    "proxy_set_header"
    "fastcgi_param"
    "uwsgi_param"
    "scgi_param"
    "grpc_set_header"
  ];

  encodeScalar =
    v:
    if isString v then
      ok v
    else if isBool v then
      ok (if v then "on" else "off")
    else if isInt v then
      ok (toString v)
    else if isPath v || (isAttrs v && v ? outPath) then
      ok "${v}"
    else
      bad "cannot represent a Nix ${if isAttrs v then "attribute set" else typeOf v} here";

  encodeValue =
    name: spec: v:
    if isBool v && isNoargsOnly spec then
      if v then [ (ok "") ] else [ ]
    else if isAttrs v && !(v ? outPath) && elem name kvDirectives then
      mapAttrsToList (
        k: val:
        let
          e = encodeScalar val;
        in
        if e.error != null then bad "`${k}`: ${e.error}" else ok "${k} ${e.value}"
      ) (lib.filterAttrs (_: x: x != null) v)
    else if isList v then
      if v == [ ] then [ (bad "must not be an empty list") ] else map encodeScalar v
    else
      [ (encodeScalar v) ];

  # --- Single directive validation ------------------------------------------

  checkDirective =
    {
      context ? "http",
    }:
    name: v:
    if v == null then
      {
        inherit name;
        lines = [ ];
        errors = [ ];
        warnings = [ ];
      }
    else
      let
        spec = schema.specForContext name context;
      in
      if spec == null then
        {
          inherit name;
          lines = [ ];
          errors = [ "unknown directive${str.didYouMean schema.directiveNames name}" ];
          warnings = [ ];
        }
      else if !elem context spec.contexts then
        {
          inherit name;
          lines = [ ];
          errors = [
            "not allowed in `${context}` context (valid contexts: ${str.oneOf spec.contexts})"
          ];
          warnings = [ ];
        }
      else if spec.block then
        {
          inherit name;
          lines = [ ];
          errors = [ "is a block directive and cannot be set as a flat directive in `${context}`" ];
          warnings = [ ];
        }
      else
        let
          encoded = encodeValue name spec v;
          encodeErrors = concatMap (e: optional (e.error != null) e.error) encoded;
          rawLines = map (e: e.value) encoded;

          checkedLines =
            if encodeErrors != [ ] then
              [ ]
            else
              map (
                raw:
                let
                  tokRes = parsers.tokenizeArgs raw;
                in
                if tokRes.error != null then
                  {
                    error = "`${str.show raw}`: ${tokRes.error}";
                    warning = null;
                  }
                else
                  let
                    vr = parsers.validateValue name spec tokRes.tokens;
                  in
                  {
                    error =
                      if vr.error == null then
                        null
                      else if raw == "" then
                        vr.error
                      else
                        "`${str.show raw}`: ${vr.error}";
                    warning = vr.warning;
                  }
              ) rawLines;

          valErrors = concatMap (x: optional (x.error != null) x.error) checkedLines;
          valWarnings = concatMap (x: optional (x.warning != null) x.warning) checkedLines;
        in
        {
          inherit name;
          lines = if encodeErrors == [ ] && valErrors == [ ] then rawLines else [ ];
          errors = encodeErrors ++ valErrors;
          warnings = valWarnings;
        };

  # Check an attrset of flat directives in a single context.
  checkDirectiveSet =
    {
      context,
      scope ? context,
      pathPrefix ? [ ],
      labelPrefix ? "",
    }:
    attrs:
    if !isAttrs attrs then
      {
        entries = [ ];
        byName = { };
        problems = [
          {
            inherit scope;
            path = pathPrefix;
            message = "${labelPrefix}directives must be an attribute set";
          }
        ];
        warnings = [ ];
      }
    else
      let
        names = sort (a: b: a < b) (attrNames attrs);
        checked = map (n: checkDirective { inherit context; } n attrs.${n}) names;

        problems = concatMap (
          item:
          map (m: {
            inherit scope;
            path = pathPrefix ++ [ item.name ];
            message = "${labelPrefix}${item.name}: ${m}";
          }) item.errors
        ) checked;

        warnings = concatMap (item: map (m: "${labelPrefix}${item.name}: ${m}") item.warnings) checked;

        entries = filter (e: e.lines != [ ]) checked;
        byName = builtins.listToAttrs (
          map (e: {
            name = e.name;
            value = e.lines;
          }) entries
        );
      in
      {
        inherit
          entries
          byName
          problems
          warnings
          ;
      };

  renderEntries =
    indent: entries:
    concatMapStrings (
      e:
      concatMapStrings (
        l: if l == "" then "${indent}${e.name};\n" else "${indent}${e.name} ${l};\n"
      ) e.lines
    ) entries;

  # --- Upstream helpers -----------------------------------------------------

  formatUpstreamServerParams =
    addr: params:
    let
      paramStrs = mapAttrsToList (
        k: v:
        if v == true then
          k
        else if v == false || v == null then
          null
        else
          "${k}=${toString v}"
      ) params;
      kept = filter (x: x != null) paramStrs;
    in
    if kept == [ ] then addr else "${addr} ${concatStringsSep " " kept}";

  normalizeUpstream =
    ups:
    if !isAttrs ups then
      {
        directives = ups;
        serverLines = [ ];
      }
    else if ups ? servers || ups ? directives then
      let
        rawServers = ups.servers or [ ];
        serverLines =
          if isList rawServers then
            rawServers
          else if isAttrs rawServers then
            mapAttrsToList formatUpstreamServerParams rawServers
          else
            [ ];
        baseDirs = ups.directives or { };
        mergedDirs =
          if serverLines == [ ] then
            baseDirs
          else
            baseDirs
            // {
              server =
                (
                  if baseDirs ? server then
                    if isList baseDirs.server then baseDirs.server else [ baseDirs.server ]
                  else
                    [ ]
                )
                ++ serverLines;
            };
      in
      {
        directives = mergedDirs;
        inherit serverLines;
      }
    else
      {
        directives = ups;
        serverLines = [ ];
      };

  checkUpstreams =
    {
      context,
      scope,
      labelKind,
    }:
    upstreams:
    let
      names = sort (a: b: a < b) (attrNames upstreams);
    in
    map (
      name:
      let
        raw = upstreams.${name};
        norm = normalizeUpstream raw;
        nameCheck = parsers.tokenizeArgs name;
        nameProblems = optional (nameCheck.error != null || builtins.length nameCheck.tokens != 1) {
          inherit scope;
          path = [ name ];
          message = "${labelKind} `${name}`: invalid upstream name";
        };
        res = checkDirectiveSet {
          inherit context scope;
          pathPrefix = [ name ];
          labelPrefix = "${labelKind} `${name}`: ";
        } norm.directives;
        # Separate non-server directives for NixOS `services.nginx.upstreams.<name>.extraConfig`
        nonServerEntries = filter (e: e.name != "server") res.entries;
      in
      {
        inherit name;
        inherit (res) entries byName warnings;
        problems = nameProblems ++ res.problems;
        text = "upstream ${name} {\n" + renderEntries "  " res.entries + "}\n";
        extraConfig = renderEntries "" nonServerEntries;
        allDirectivesText = renderEntries "" res.entries;
      }
    ) names;

  # --- Server & location helpers --------------------------------------------

  checkServer =
    {
      idx,
      raw,
    }:
    let
      label = raw._label or "server #${toString (idx + 1)}";
      vhostName = raw._vhostName or null;
      scope = if vhostName != null then "virtualHosts" else "servers";
      pathPrefix = if vhostName != null then [ vhostName ] else [ ];
      rawLocs = raw.locations or { };
      serverDirs =
        if raw ? directives then
          raw.directives
        else
          builtins.removeAttrs raw [
            "locations"
            "_label"
            "_vhostName"
          ];

      srvRes = checkDirectiveSet {
        context = "server";
        inherit scope pathPrefix;
        labelPrefix = "${label}: ";
      } serverDirs;

      locNames = sort (a: b: a < b) (attrNames rawLocs);
      locResults = map (
        locPath:
        let
          pathCheck = str.singleLine locPath;
          braceBad = lib.hasInfix "{" locPath || lib.hasInfix "}" locPath || lib.hasInfix ";" locPath;
          pathProblems =
            optional (pathCheck.error != null) {
              inherit scope;
              path = pathPrefix ++ [
                "locations"
                locPath
              ];
              message = "${label} location `${str.show locPath}`: ${pathCheck.error}";
            }
            ++ optional braceBad {
              inherit scope;
              path = pathPrefix ++ [
                "locations"
                locPath
              ];
              message = "${label} location `${str.show locPath}`: location path must not contain `;`, `{`, or `}`";
            };
          lRes = checkDirectiveSet {
            context = "location";
            inherit scope;
            pathPrefix = pathPrefix ++ [
              "locations"
              locPath
            ];
            labelPrefix = "${label} location `${locPath}`: ";
          } rawLocs.${locPath};
        in
        {
          path = locPath;
          inherit (lRes) entries byName warnings;
          problems = pathProblems ++ lRes.problems;
          innerText = renderEntries "" lRes.entries;
        }
      ) locNames;

      locBlocks = concatMapStrings (
        l: "\n    location ${l.path} {\n" + renderEntries "      " l.entries + "    }\n"
      ) locResults;
    in
    {
      inherit label vhostName;
      inherit (srvRes) entries byName;
      locations = locResults;
      problems = srvRes.problems ++ concatMap (l: l.problems) locResults;
      warnings = srvRes.warnings ++ concatMap (l: l.warnings) locResults;
      extraConfig = renderEntries "" srvRes.entries;
      blockText = "  server {\n" + renderEntries "    " srvRes.entries + locBlocks + "  }\n";
    };

  # --- Fragment checking & rendering ----------------------------------------

  checkExtraConfig =
    {
      context ? "http",
      directives ? { },
    }:
    let
      res = checkDirectiveSet {
        inherit context;
        scope = context;
      } directives;
      errors = map (p: p.message) res.problems;
      text = renderEntries "" res.entries;
    in
    {
      inherit
        errors
        text
        ;
      inherit (res)
        problems
        warnings
        byName
        ;
    };

  mkExtraConfig =
    {
      context ? "http",
      directives ? { },
    }:
    let
      r = checkExtraConfig { inherit context directives; };
      warned = lib.foldr (w: lib.warn "typed-nginx.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (
        "typed-nginx.nix: invalid `${context}` directives (checked against nginx ${version}):\n"
        + concatMapStrings (e: "  - ${e}\n") r.errors
      )
    else
      warned r.text r.warnings;

  # --- Whole config checking & rendering ------------------------------------

  checkConfig' =
    cfg:
    let
      mainRes = checkDirectiveSet {
        context = "main";
        scope = "main";
      } (cfg.main or { });

      eventsRes = checkDirectiveSet {
        context = "events";
        scope = "events";
        labelPrefix = "events: ";
      } (cfg.events or { });

      httpRes = checkDirectiveSet {
        context = "http";
        scope = "http";
        labelPrefix = "http: ";
      } (cfg.http or { });

      httpUpstreams = checkUpstreams {
        context = "upstream";
        scope = "upstreams";
        labelKind = "upstream";
      } (cfg.upstreams or { });

      rawServers =
        let
          s = cfg.servers or [ ];
        in
        if isList s then
          s
        else if isAttrs s then
          mapAttrsToList (
            name: val:
            val
            // {
              _label = "server `${name}`";
              _vhostName = name;
            }
          ) s
        else
          [ ];

      serverResults = imap0 (idx: raw: checkServer { inherit idx raw; }) rawServers;

      # Stream section
      rawStream = cfg.stream or { };
      streamDirs =
        if rawStream ? directives then
          rawStream.directives
        else
          builtins.removeAttrs rawStream [
            "upstreams"
            "servers"
          ];
      streamRes = checkDirectiveSet {
        context = "stream";
        scope = "stream";
        labelPrefix = "stream: ";
      } streamDirs;

      streamUpstreams = checkUpstreams {
        context = "stream_upstream";
        scope = "stream";
        labelKind = "stream upstream";
      } (rawStream.upstreams or { });

      streamServerResults = imap0 (
        idx: raw:
        let
          dirs = if raw ? directives then raw.directives else raw;
          label = "stream server #${toString (idx + 1)}";
          sRes = checkDirectiveSet {
            context = "stream_server";
            scope = "stream";
            labelPrefix = "${label}: ";
          } dirs;
        in
        {
          inherit label;
          inherit (sRes)
            entries
            byName
            problems
            warnings
            ;
          blockText = "  server {\n" + renderEntries "    " sRes.entries + "  }\n";
        }
      ) (rawStream.servers or [ ]);

      directiveProblems =
        mainRes.problems
        ++ eventsRes.problems
        ++ httpRes.problems
        ++ concatMap (u: u.problems) httpUpstreams
        ++ concatMap (s: s.problems) serverResults
        ++ streamRes.problems
        ++ concatMap (u: u.problems) streamUpstreams
        ++ concatMap (s: s.problems) streamServerResults;

      directiveWarnings =
        mainRes.warnings
        ++ eventsRes.warnings
        ++ httpRes.warnings
        ++ concatMap (u: u.warnings) httpUpstreams
        ++ concatMap (s: s.warnings) serverResults
        ++ streamRes.warnings
        ++ concatMap (u: u.warnings) streamUpstreams
        ++ concatMap (s: s.warnings) streamServerResults;

      wholeRes = checks.checkWhole {
        http = httpRes.byName;
        upstreams = map (u: u.name) httpUpstreams;
        servers = serverResults;
        stream = streamRes.byName;
        streamUpstreams = map (u: u.name) streamUpstreams;
        streamServers = streamServerResults;
      };

      wholeProblems = map (m: {
        scope = "whole";
        path = [ ];
        message = m;
      }) wholeRes.errors;

      problems = directiveProblems ++ optionals (directiveProblems == [ ]) wholeProblems;
      errors = map (p: p.message) problems;
      warnings = directiveWarnings ++ optionals (directiveProblems == [ ]) wholeRes.warnings;

      # Render full nginx.conf
      mainText = renderEntries "" mainRes.entries;
      hasHttp = httpRes.entries != [ ] || httpUpstreams != [ ] || serverResults != [ ];
      hasStream = streamRes.entries != [ ] || streamUpstreams != [ ] || streamServerResults != [ ];

      eventsText =
        if eventsRes.entries != [ ] then
          "events {\n" + renderEntries "  " eventsRes.entries + "}\n"
        else if hasHttp || hasStream || mainText != "" then
          "events {\n}\n"
        else
          "";

      httpDirectivesText = renderEntries "" httpRes.entries;

      httpBody = concatStringsSep "\n" (
        filter (s: s != "") (
          optional (httpRes.entries != [ ]) (renderEntries "  " httpRes.entries)
          ++ map (u: "  upstream ${u.name} {\n" + renderEntries "    " u.entries + "  }\n") httpUpstreams
          ++ map (s: s.blockText) serverResults
        )
      );
      httpBlockText = optionalString hasHttp ("http {\n" + httpBody + "}\n");

      streamInnerText = concatStringsSep "\n" (
        filter (s: s != "") (
          optional (streamRes.entries != [ ]) (renderEntries "" streamRes.entries)
          ++ map (u: u.text) streamUpstreams
          ++ map (s: "server {\n" + renderEntries "  " s.entries + "}\n") streamServerResults
        )
      );

      streamBody = concatStringsSep "\n" (
        filter (s: s != "") (
          optional (streamRes.entries != [ ]) (renderEntries "  " streamRes.entries)
          ++ map (u: "  upstream ${u.name} {\n" + renderEntries "    " u.entries + "  }\n") streamUpstreams
          ++ map (s: s.blockText) streamServerResults
        )
      );
      streamBlockText = optionalString hasStream ("stream {\n" + streamBody + "}\n");

      text = concatStringsSep "\n" (
        filter (s: s != "") [
          mainText
          eventsText
          httpBlockText
          streamBlockText
        ]
      );

      upstreamFragments = builtins.listToAttrs (
        map (u: {
          name = u.name;
          value = {
            inherit (u) extraConfig allDirectivesText;
          };
        }) httpUpstreams
      );

      vhostFragments = builtins.listToAttrs (
        map (s: {
          name = s.vhostName;
          value = {
            inherit (s) extraConfig;
            locations = builtins.listToAttrs (
              map (l: {
                name = l.path;
                value = l.innerText;
              }) s.locations
            );
          };
        }) (filter (s: s.vhostName != null) serverResults)
      );
    in
    {
      inherit
        problems
        errors
        warnings
        text
        httpDirectivesText
        streamInnerText
        upstreamFragments
        vhostFragments
        ;
    };

  report =
    errors:
    "typed-nginx.nix: invalid nginx.conf (checked against nginx ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    cfg:
    let
      r = checkConfig' cfg;
      warned = lib.foldr (w: lib.warn "typed-nginx.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit (r)
          text
          httpDirectivesText
          streamInnerText
          upstreamFragments
          vhostFragments
          ;
      } r.warnings;

  configModule = import ./modules.nix {
    inherit checkConfig' version;
    nginxLib = public;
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
        text
        httpDirectivesText
        streamInnerText
        upstreamFragments
        vhostFragments
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      checkDirective
      checkExtraConfig
      mkExtraConfig
      mkConfig
      evalConfig
      ;

    # The same library, validating against another nginx schema version.
    forVersion =
      v:
      import ./. {
        inherit lib;
        version = v;
      };

    # The same library, deriving the schema version from an nginx package.
    forNginx =
      nginx:
      import ./. {
        inherit lib;
        version = resolveSchemaVersion (parseNginxVersion nginx.version);
      };

    # Validate a config without throwing: { errors, warnings, problems, text, ... }.
    checkConfig = checkConfig';

    # Schema metadata for introspection.
    schema = {
      inherit (schema)
        version
        directives
        directiveNames
        ;
    };

    # NixOS-style module declaring `main`, `events`, `http`, `upstreams`,
    # `virtualHosts`, `servers`, `stream`, `assertions`, `warnings`.
    module = configModule;

    # Build a derivation containing the validated `nginx.conf`, optionally
    # verified at build time with `nginx -t -c <file> -p <tmpdir>`.
    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        nginx ? pkgs.nginx,
        verify ? true,
        name ? "nginx.conf",
      }:
      let
        self = if args.version or null == null then public.forNginx nginx else public;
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
          nginx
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
        parsers
        checks
        report
        checkConfig'
        parseNginxVersion
        resolveSchemaVersion
        ;
      buildFile = import ./build.nix { inherit lib; };
    };
  };
in
public
