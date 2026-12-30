# Public library for typed-tmux.nix. See README.md for usage and examples.
{
  lib,
  # tmux version to validate against (e.g. "3.8"). Defaults to the newest
  # shipped schema; `buildConfig` derives it from the `tmux` package when
  # omitted.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ../../lib/strings.nix { inherit lib; };

  supportedVersions = (loadSchema "3.8").versions;
  newestVersion = lib.last supportedVersions;
  version = if args.version or null == null then newestVersion else args.version;

  schema = loadSchema version;
  checks = import ./checks.nix { inherit lib; };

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
    replaceStrings
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    hasInfix
    imap0
    optional
    optionals
    optionalString
    sort
    ;

  # Extract version like "3.8" or "3.5a" from a tmux package version string.
  parseTmuxVersion =
    pkgVersion:
    let
      m = match "([0-9]+\\.[0-9]+[a-z]?).*" (toString pkgVersion);
    in
    if m == null then
      throw "typed-tmux.nix: cannot parse tmux version from `${toString pkgVersion}`"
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
        throw "typed-tmux.nix: tmux ${v} is older than the earliest supported schema (${lib.head supportedVersions})";

  # --- Value encoding & quoting ---------------------------------------------

  ok = value: {
    inherit value;
    error = null;
  };
  bad = error: {
    value = null;
    inherit error;
  };

  encodeScalar =
    spec: v:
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

  # Quote a tmux argument when it is empty or contains characters that tmux's
  # config parser treats specially.
  quoteValue =
    s:
    if s == "" then
      "\"\""
    else if str.matches "[A-Za-z0-9_./:@%+=-]+" s then
      s
    else
      "\"${
        replaceStrings
          [
            "\\"
            "\""
          ]
          [
            "\\\\"
            "\\\""
          ]
          s
      }\"";

  # Quote a key name for `bind-key` / `unbind-key`.
  quoteKey =
    k:
    if str.matches "[A-Za-z0-9_./:@%+=^-]+" k then
      k
    else if !hasInfix "'" k then
      "'${k}'"
    else
      "\"${
        replaceStrings
          [
            "\\"
            "\""
          ]
          [
            "\\\\"
            "\\\""
          ]
          k
      }\"";

  # Scope -> set-option flags.
  # Note: in tmux.conf at server startup, global defaults for `window|pane`
  # options live in the global window options table (`-wg`).
  scopeFlag =
    scope:
    if scope == "server" then
      "-s"
    else if scope == "session" then
      "-g"
    else
      "-wg";

  # Canonical scope for auto-dispatched flat `options`.
  primaryScope =
    spec:
    if spec.isUserOption or false then
      "session"
    else if elem "server" spec.scopes then
      "server"
    else if elem "session" spec.scopes then
      "session"
    else
      "window";

  # --- Option validation ----------------------------------------------------

  allKnownOptionNames = sort (a: b: a < b) (attrNames schema.options ++ attrNames schema.aliases);

  unknownOptionError =
    name:
    let
      intro = schema.introducedIn name;
    in
    if intro != null then
      "needs tmux ${intro} or later (validating against ${version})"
    else
      "unknown option${str.didYouMean allKnownOptionNames name}";

  checkOption =
    {
      # Expected scope ("server", "session", "window", "pane") or null to
      # auto-dispatch from the option's schema scope.
      scope ? null,
    }:
    name: v:
    if v == null then
      {
        canonical =
          let
            r = schema.resolveOption name;
          in
          if r == null then name else r.canonical;
        resolvedScope = if scope != null then scope else "session";
        isArray = false;
        isListInput = false;
        values = [ ];
        lines = [ ];
        errors = [ ];
        warnings = [ ];
      }
    else
      let
        resolved = schema.resolveOption name;
      in
      if resolved == null then
        {
          canonical = name;
          resolvedScope = if scope != null then scope else "session";
          isArray = false;
          isListInput = false;
          values = [ ];
          lines = [ ];
          errors = [ (unknownOptionError name) ];
          warnings = [ ];
        }
      else
        let
          targetScope = if scope != null then scope else primaryScope resolved;
          scopeErrors = optional (
            scope != null && !(elem scope resolved.scopes)
          ) "cannot be set in `${scope}` scope (valid scope: ${str.oneOf resolved.scopes})";

          isListInput = isList v;
          listErrors =
            if isListInput && !resolved.isArray then
              [ "takes a single value, not a list (option is not an array)" ]
            else if isListInput && v == [ ] then
              [ "must not be an empty list" ]
            else
              [ ];

          rawItems = if isListInput then v else [ v ];
          encoded = map (
            item:
            let
              e = encodeScalar resolved item;
            in
            if e.error != null then
              e
            else
              let
                l = str.singleLine e.value;
              in
              if l.error == null then ok l.value else bad "`${str.show e.value}`: ${l.error}"
          ) rawItems;

          encodeErrors = concatMap (e: optional (e.error != null) e.error) encoded;
          values = map (e: e.value) encoded;

          p = schema.parsers.${resolved.type};
          prefix = s: m: if s == "" then m else "`${str.show s}`: ${m}";

          valueErrors =
            if encodeErrors != [ ] || listErrors != [ ] then
              [ ]
            else
              concatMap (
                s:
                let
                  e = p.check resolved s;
                in
                optional (e != null) (prefix s e)
              ) values;

          valueWarnings = optionals (encodeErrors == [ ] && listErrors == [ ]) (
            concatMap (
              s:
              let
                w = p.warn resolved s;
              in
              optional (w != null) (prefix s w)
            ) values
          );

          flag = scopeFlag targetScope;
          lines =
            if scopeErrors == [ ] && listErrors == [ ] && encodeErrors == [ ] then
              if isListInput then
                map (val: "set-option ${flag}a ${resolved.canonical} ${quoteValue val}") values
              else
                map (val: "set-option ${flag} ${resolved.canonical} ${quoteValue val}") values
            else
              [ ];
        in
        {
          canonical = resolved.canonical;
          resolvedScope = targetScope;
          inherit (resolved) isArray;
          inherit
            isListInput
            values
            lines
            ;
          errors = scopeErrors ++ listErrors ++ encodeErrors ++ valueErrors;
          warnings = valueWarnings;
        };

  checkOptionSet =
    {
      scope,
      problemScope ? (if scope == null then "options" else scope),
      labelPrefix ? "",
    }:
    attrs:
    if !isAttrs attrs then
      {
        entries = [ ];
        problems = [
          {
            scope = problemScope;
            path = [ ];
            message = "${labelPrefix}must be an attribute set";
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
            r = checkOption { inherit scope; } rawName attrs.${rawName};
          in
          r // { inherit rawName; }
        ) rawNames;

        # Detect alias collisions in the same block (e.g. `clock-mode-color` and `clock-mode-colour`).
        collisionCheck =
          foldl'
            (
              st: item:
              if st.seen ? ${item.canonical} then
                st
                // {
                  problems = st.problems ++ [
                    {
                      scope = problemScope;
                      path = [ item.rawName ];
                      message = "${labelPrefix}${item.rawName}: duplicates `${st.seen.${item.canonical}}` (alias of `${item.canonical}`)";
                    }
                  ];
                }
              else
                st
                // {
                  seen = st.seen // {
                    ${item.canonical} = item.rawName;
                  };
                }
            )
            {
              seen = { };
              problems = [ ];
            }
            checked;

        optProblems = concatMap (
          item:
          map (m: {
            scope = problemScope;
            path = [ item.rawName ];
            message = "${labelPrefix}${item.canonical}: ${m}";
          }) item.errors
        ) checked;

        optWarnings = concatMap (
          item: map (m: "${labelPrefix}${item.canonical}: ${m}") item.warnings
        ) checked;

        sortedEntries = map (e: e // { section = problemScope; }) (
          sort (a: b: a.canonical < b.canonical) (filter (e: e.lines != [ ]) checked)
        );
      in
      {
        entries = sortedEntries;
        problems = collisionCheck.problems ++ optProblems;
        warnings = optWarnings;
      };

  # --- Binding validation ---------------------------------------------------

  checkBinding =
    idx: b:
    let
      label = "binding #${toString (idx + 1)}: ";
    in
    if !isAttrs b then
      {
        entry = null;
        line = null;
        problems = [
          {
            scope = "bindings";
            path = [ ];
            message = "${label}must be an attribute set";
          }
        ];
        warnings = [ ];
      }
    else
      let
        table = b.table or "prefix";
        key = b.key or null;
        command = b.command or null;
        repeat = b.repeat or false;
        note = b.note or null;
        unbind = b.unbind or false;
        all = b.all or false;

        tableLine = if isString table then str.singleLine table else bad "table must be a string";
        tableErrors =
          if !isString table then
            [ "table must be a string" ]
          else if table == "" then
            [ "table must not be empty" ]
          else if tableLine.error != null then
            [ "table `${str.show table}`: ${tableLine.error}" ]
          else if !str.matches "[A-Za-z0-9_.-]+" table then
            [ "table `${str.show table}`: contains invalid characters" ]
          else
            [ ];

        tableWarnings = optional (
          tableErrors == [ ] && !(elem table schema.keyTables)
        ) "table `${table}` is not a standard key table (${str.oneOf schema.keyTables})";

        allErrors = optional (all && !unbind) "`all = true` is only valid with `unbind = true`";

        keyErrors =
          if unbind && all then
            optional (key != null) "`key` must not be set when `all = true`"
          else if key == null then
            [ "missing required `key`" ]
          else if !isString key then
            [ "`key` must be a string" ]
          else
            let
              l = str.singleLine key;
            in
            if l.error != null then
              [ "key `${str.show key}`: ${l.error}" ]
            else
              let
                ke = schema.parsers.checkKey key;
              in
              optional (ke != null) ke;

        cmdErrors =
          if unbind then
            optional (command != null) "`command` must not be set when `unbind = true`"
          else if command == null then
            [ "missing required `command`" ]
          else if !isString command then
            [ "`command` must be a string" ]
          else if command == "" then
            [ "`command` must not be empty" ]
          else
            let
              l = str.singleLine command;
            in
            optional (l.error != null) "command `${str.show command}`: ${l.error}";

        noteErrors =
          if note == null then
            [ ]
          else if unbind then
            [ "`note` is not valid with `unbind = true`" ]
          else if !isString note then
            [ "`note` must be a string" ]
          else
            let
              l = str.singleLine note;
            in
            optional (l.error != null) "note `${str.show note}`: ${l.error}";

        repeatErrors = optional (repeat && unbind) "`repeat = true` is not valid with `unbind = true`";

        allErrs = tableErrors ++ allErrors ++ keyErrors ++ cmdErrors ++ noteErrors ++ repeatErrors;

        line =
          if allErrs != [ ] then
            null
          else if unbind then
            if all then "unbind-key -a -T ${table}" else "unbind-key -T ${table} ${quoteKey key}"
          else
            "bind-key"
            + optionalString repeat " -r"
            + optionalString (note != null) " -N ${quoteValue note}"
            + " -T ${table} ${quoteKey key} ${command}";
      in
      {
        entry =
          if allErrs == [ ] then
            {
              inherit
                unbind
                all
                table
                key
                command
                repeat
                note
                ;
            }
          else
            null;
        inherit line;
        problems = map (m: {
          scope = "bindings";
          path = [ ];
          message = "${label}${m}";
        }) allErrs;
        warnings = map (m: "${label}${m}") tableWarnings;
      };

  # --- Whole config check & rendering ---------------------------------------

  sectionKeys = [
    "server"
    "session"
    "window"
    "pane"
    "options"
    "settings"
    "bindings"
  ];

  normalizeInput =
    cfg:
    if isAttrs cfg && lib.any (k: cfg ? ${k}) sectionKeys then
      {
        server = cfg.server or { };
        session = cfg.session or { };
        window = cfg.window or { };
        pane = cfg.pane or { };
        options = cfg.options or { };
        settings = cfg.settings or { };
        bindings = cfg.bindings or [ ];
      }
    else
      {
        server = { };
        session = { };
        window = { };
        pane = { };
        options = cfg;
        settings = { };
        bindings = [ ];
      };

  checkConfig' =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;
      serverRes = checkOptionSet {
        scope = "server";
        labelPrefix = "server.";
      } cfg.server;
      sessionRes = checkOptionSet {
        scope = "session";
        labelPrefix = "session.";
      } cfg.session;
      windowRes = checkOptionSet {
        scope = "window";
        labelPrefix = "window.";
      } cfg.window;
      paneRes = checkOptionSet {
        scope = "pane";
        labelPrefix = "pane.";
      } cfg.pane;
      optionsRes = checkOptionSet {
        scope = null;
        problemScope = "options";
      } cfg.options;
      settingsRes = checkOptionSet {
        scope = null;
        problemScope = "settings";
      } cfg.settings;

      bindingResults =
        if !isList cfg.bindings then
          [
            {
              entry = null;
              line = null;
              problems = [
                {
                  scope = "bindings";
                  path = [ ];
                  message = "bindings must be a list";
                }
              ];
              warnings = [ ];
            }
          ]
        else
          imap0 checkBinding cfg.bindings;

      allOptionEntries =
        serverRes.entries
        ++ sessionRes.entries
        ++ windowRes.entries
        ++ paneRes.entries
        ++ optionsRes.entries
        ++ settingsRes.entries;

      # Detect the same option configured in multiple sections (e.g. both `server` and `options`).
      crossSectionDup =
        foldl'
          (
            st: item:
            if st.seen ? ${item.canonical} then
              if st.seen.${item.canonical} == item.section then
                st
              else
                st
                // {
                  problems = st.problems ++ [
                    {
                      scope = "whole";
                      path = [ ];
                      message = "${item.canonical}: set multiple times across sections (already set in `${st.seen.${item.canonical}}`)";
                    }
                  ];
                }
            else
              st
              // {
                seen = st.seen // {
                  ${item.canonical} = item.section;
                };
              }
          )
          {
            seen = { };
            problems = [ ];
          }
          allOptionEntries;

      optProblems =
        serverRes.problems
        ++ sessionRes.problems
        ++ windowRes.problems
        ++ paneRes.problems
        ++ optionsRes.problems
        ++ settingsRes.problems
        ++ crossSectionDup.problems
        ++ concatMap (b: b.problems) bindingResults;

      optWarnings =
        serverRes.warnings
        ++ sessionRes.warnings
        ++ windowRes.warnings
        ++ paneRes.warnings
        ++ optionsRes.warnings
        ++ settingsRes.warnings
        ++ concatMap (b: b.warnings) bindingResults;

      byOption = builtins.listToAttrs (
        map (e: {
          name = e.canonical;
          value = e.values;
        }) allOptionEntries
      );

      validBindings = filter (b: b != null) (map (r: r.entry) bindingResults);

      wholeRes = checks.checkWhole {
        inherit byOption;
        bindings = validBindings;
      };

      wholeProblems = map (m: {
        scope = "whole";
        path = [ ];
        message = m;
      }) wholeRes.errors;

      problems = optProblems ++ optionals (optProblems == [ ]) wholeProblems;
      errors = map (p: p.message) problems;
      warnings = optWarnings ++ optionals (optProblems == [ ]) wholeRes.warnings;

      # Group all options by effective scope for clean, deterministic output.
      serverEntries = sort (a: b: a.canonical < b.canonical) (
        filter (e: e.resolvedScope == "server") allOptionEntries
      );
      sessionEntries = sort (a: b: a.canonical < b.canonical) (
        filter (e: e.resolvedScope == "session") allOptionEntries
      );
      windowEntries = sort (a: b: a.canonical < b.canonical) (
        filter (e: e.resolvedScope == "window" || e.resolvedScope == "pane") allOptionEntries
      );

      renderEntries = entries: concatMapStrings (e: concatMapStrings (l: "${l}\n") e.lines) entries;

      bindingLines = filter (l: l != null) (map (r: r.line) bindingResults);
      bindingsText = concatMapStrings (l: "${l}\n") bindingLines;

      sections = filter (s: s != "") [
        (renderEntries serverEntries)
        (renderEntries sessionEntries)
        (renderEntries windowEntries)
        bindingsText
      ];

      text = concatStringsSep "\n" sections;
    in
    {
      inherit
        problems
        errors
        warnings
        text
        ;
    };

  report =
    errors:
    "typed-tmux.nix: invalid tmux.conf (checked against tmux ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;
      r = checkConfig' cfg;
      warned = lib.foldr (w: lib.warn "typed-tmux.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit (cfg)
          server
          session
          window
          pane
          options
          bindings
          ;
        inherit (r) text;
      } r.warnings;

  moduleHelpers = import ./modules.nix {
    inherit checkConfig' version;
    tmuxLib = public;
  };
  configModule = moduleHelpers.module;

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
        server
        session
        window
        pane
        bindings
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      checkOption
      checkBinding
      mkConfig
      evalConfig
      ;

    # The same library, validating against another tmux version.
    forVersion =
      v:
      import ./. {
        inherit lib;
        version = v;
      };

    # The same library, deriving the schema version from a tmux package.
    forTmux =
      tmux:
      import ./. {
        inherit lib;
        version = resolveSchemaVersion (parseTmuxVersion tmux.version);
      };

    # Validate a config without throwing: { errors, warnings, problems, text }.
    checkConfig = checkConfig';

    # Schema metadata for introspection.
    schema = {
      inherit (schema)
        version
        options
        aliases
        namedColours
        keyTables
        missing
        ;
    };

    # NixOS-style module declaring `server`, `session`, `window`, `pane`,
    # `options`, `bindings`, `assertions`, `warnings`.
    module = configModule;

    # Build a derivation containing the validated `tmux.conf`, optionally
    # verified at build time with real `tmux`.
    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        tmux ? pkgs.tmux,
        verify ? true,
        name ? "tmux.conf",
      }:
      let
        self = if args.version or null == null then public.forTmux tmux else public;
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
          tmux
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
        report
        checkConfig'
        parseTmuxVersion
        resolveSchemaVersion
        ;
      inherit (moduleHelpers) mkOptions evalModuleConfig;
      buildFile = import ./build.nix { inherit lib; };
    };
  };
in
public
