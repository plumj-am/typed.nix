# Public library for typed-nftables.nix. See README.md for usage and examples.
{ lib }:
let
  schema = import ./schema.nix { inherit lib; };
  str = import ../../lib/strings.nix { inherit lib; };
  parsers = import ./parsers.nix { inherit lib schema; };
  checks = import ./checks.nix { inherit lib schema; };

  inherit (builtins)
    attrNames
    elem
    filter
    isAttrs
    isBool
    isInt
    isList
    isString
    length
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    mapAttrs
    mapAttrsToList
    optional
    optionals
    optionalString
    sort
    unique
    ;

  validConfigFields = [
    "flushRuleset"
    "tables"
  ];

  validTableFields = [
    "family"
    "comment"
    "sets"
    "maps"
    "chains"
  ];

  validSetFields = [
    "type"
    "flags"
    "autoMerge"
    "timeout"
    "gcInterval"
    "size"
    "elements"
    "comment"
  ];

  validMapFields = [
    "keyType"
    "valueType"
    "flags"
    "autoMerge"
    "timeout"
    "gcInterval"
    "size"
    "elements"
    "comment"
  ];

  validChainFields = [
    "type"
    "hook"
    "priority"
    "device"
    "devices"
    "policy"
    "comment"
    "rules"
  ];

  checkUnknownFields =
    prefix: valid: attrs:
    map (f: "${prefix}unknown field `${f}` (allowed: ${str.oneOf valid})${str.didYouMean valid f}") (
      filter (k: !elem k valid) (attrNames attrs)
    );

  checkComment =
    prefix: raw:
    if raw == null then
      [ ]
    else if !isString raw then
      [ "${prefix}`comment` must be a string or null" ]
    else
      let
        sl = str.singleLine raw;
      in
      if sl.error != null then
        [ "${prefix}`comment` ${sl.error}" ]
      else if lib.hasInfix "\"" raw then
        [ "${prefix}`comment` must not contain double quotes `\"` (not allowed in nftables strings)" ]
      else
        [ ];

  # Validate a single set definition.
  checkSet =
    tablePrefix: setName: rawSet:
    let
      prefix = "${tablePrefix}set `${setName}`: ";
      nameErr = parsers.checkIdentifier "set" setName;
    in
    if !isAttrs rawSet then
      {
        normalized = null;
        errors = optional (nameErr != null) "${tablePrefix}${nameErr}" ++ [
          "${prefix}must be an attribute set"
        ];
      }
    else
      let
        fieldErrs = checkUnknownFields prefix validSetFields rawSet;
        commentErrs = checkComment prefix (rawSet.comment or null);

        rawType = rawSet.type or null;
        typeErrs =
          if rawType == null then
            [ "${prefix}missing required `type`" ]
          else
            let
              e = parsers.checkDatatype false rawType;
            in
            optional (e != null) "${prefix}${e}";

        rawFlags = rawSet.flags or [ ];
        rawAutoMerge = rawSet.autoMerge or false;
        autoMergeTypeErrs = optional (!isBool rawAutoMerge) "${prefix}`autoMerge` must be a bool";
        effectiveFlags =
          if isList rawFlags then
            unique (rawFlags ++ optional (isBool rawAutoMerge && rawAutoMerge) "auto-merge")
          else
            rawFlags;
        flagErrs = map (e: "${prefix}${e}") (parsers.checkSetFlags effectiveFlags);
        hasInterval = isList effectiveFlags && elem "interval" effectiveFlags;
        hasAutoMerge = isList effectiveFlags && elem "auto-merge" effectiveFlags;
        renderedFlags = if isList effectiveFlags then filter (f: f != "auto-merge") effectiveFlags else [ ];

        rawTimeout = rawSet.timeout or null;
        timeoutErrs =
          if rawTimeout == null then
            [ ]
          else
            let
              e = parsers.checkDuration "timeout" rawTimeout;
            in
            optional (e != null) "${prefix}${e}";

        rawGc = rawSet.gcInterval or null;
        gcErrs =
          if rawGc == null then
            [ ]
          else
            let
              e = parsers.checkDuration "gcInterval" rawGc;
            in
            optional (e != null) "${prefix}${e}";

        rawSize = rawSet.size or null;
        sizeErrs =
          if rawSize == null then
            [ ]
          else if !isInt rawSize || rawSize <= 0 then
            [ "${prefix}`size` must be a positive integer" ]
          else
            [ ];

        rawElems = rawSet.elements or [ ];
        elemErrs =
          if !isList rawElems then
            [ "${prefix}`elements` must be a list" ]
          else if typeErrs != [ ] then
            [ ]
          else
            concatMap (
              el:
              let
                e = parsers.checkElement {
                  dtype = rawType;
                  inherit hasInterval;
                  raw = el;
                };
              in
              optional (e != null) "${prefix}${e}"
            ) rawElems;

        allErrs =
          optional (nameErr != null) "${tablePrefix}${nameErr}"
          ++ fieldErrs
          ++ commentErrs
          ++ typeErrs
          ++ autoMergeTypeErrs
          ++ flagErrs
          ++ timeoutErrs
          ++ gcErrs
          ++ sizeErrs
          ++ elemErrs;
      in
      {
        normalized =
          if allErrs == [ ] then
            {
              name = setName;
              type = rawType;
              flags = renderedFlags;
              autoMerge = hasAutoMerge;
              timeout = if rawTimeout == null then null else toString rawTimeout;
              gcInterval = if rawGc == null then null else toString rawGc;
              size = rawSize;
              elements = map (el: if isInt el then toString el else el) rawElems;
              comment = rawSet.comment or null;
            }
          else
            null;
        errors = allErrs;
      };

  # Validate a single map definition.
  checkMap =
    tablePrefix: mapName: rawMap:
    let
      prefix = "${tablePrefix}map `${mapName}`: ";
      nameErr = parsers.checkIdentifier "map" mapName;
    in
    if !isAttrs rawMap then
      {
        normalized = null;
        errors = optional (nameErr != null) "${tablePrefix}${nameErr}" ++ [
          "${prefix}must be an attribute set"
        ];
      }
    else
      let
        fieldErrs = checkUnknownFields prefix validMapFields rawMap;
        commentErrs = checkComment prefix (rawMap.comment or null);

        rawKeyType = rawMap.keyType or null;
        keyTypeErrs =
          if rawKeyType == null then
            [ "${prefix}missing required `keyType`" ]
          else
            let
              e = parsers.checkDatatype false rawKeyType;
            in
            optional (e != null) "${prefix}`keyType`: ${e}";

        rawValType = rawMap.valueType or null;
        valTypeErrs =
          if rawValType == null then
            [ "${prefix}missing required `valueType`" ]
          else
            let
              e = parsers.checkDatatype true rawValType;
            in
            optional (e != null) "${prefix}`valueType`: ${e}";

        rawFlags = rawMap.flags or [ ];
        rawAutoMerge = rawMap.autoMerge or false;
        autoMergeTypeErrs = optional (!isBool rawAutoMerge) "${prefix}`autoMerge` must be a bool";
        effectiveFlags =
          if isList rawFlags then
            unique (rawFlags ++ optional (isBool rawAutoMerge && rawAutoMerge) "auto-merge")
          else
            rawFlags;
        flagErrs = map (e: "${prefix}${e}") (parsers.checkSetFlags effectiveFlags);
        hasInterval = isList effectiveFlags && elem "interval" effectiveFlags;
        hasAutoMerge = isList effectiveFlags && elem "auto-merge" effectiveFlags;
        renderedFlags = if isList effectiveFlags then filter (f: f != "auto-merge") effectiveFlags else [ ];

        rawTimeout = rawMap.timeout or null;
        timeoutErrs =
          if rawTimeout == null then
            [ ]
          else
            let
              e = parsers.checkDuration "timeout" rawTimeout;
            in
            optional (e != null) "${prefix}${e}";

        rawGc = rawMap.gcInterval or null;
        gcErrs =
          if rawGc == null then
            [ ]
          else
            let
              e = parsers.checkDuration "gcInterval" rawGc;
            in
            optional (e != null) "${prefix}${e}";

        rawSize = rawMap.size or null;
        sizeErrs =
          if rawSize == null then
            [ ]
          else if !isInt rawSize || rawSize <= 0 then
            [ "${prefix}`size` must be a positive integer" ]
          else
            [ ];

        rawElems = rawMap.elements or { };
        elemErrs =
          if !isAttrs rawElems then
            [ "${prefix}`elements` must be an attribute set mapping key -> value" ]
          else if keyTypeErrs != [ ] || valTypeErrs != [ ] then
            [ ]
          else
            concatMap (
              k:
              let
                v = rawElems.${k};
                kErr = parsers.checkElement {
                  dtype = rawKeyType;
                  inherit hasInterval;
                  raw = k;
                };
                vErr = parsers.checkElement {
                  dtype = rawValType;
                  hasInterval = false;
                  raw = v;
                };
              in
              optional (kErr != null) "${prefix}element key `${str.show k}`: ${kErr}"
              ++ optional (vErr != null) "${prefix}element value for `${str.show k}`: ${vErr}"
            ) (attrNames rawElems);

        allErrs =
          optional (nameErr != null) "${tablePrefix}${nameErr}"
          ++ fieldErrs
          ++ commentErrs
          ++ keyTypeErrs
          ++ valTypeErrs
          ++ autoMergeTypeErrs
          ++ flagErrs
          ++ timeoutErrs
          ++ gcErrs
          ++ sizeErrs
          ++ elemErrs;
      in
      {
        normalized =
          if allErrs == [ ] then
            {
              name = mapName;
              keyType = rawKeyType;
              valueType = rawValType;
              flags = renderedFlags;
              autoMerge = hasAutoMerge;
              timeout = if rawTimeout == null then null else toString rawTimeout;
              gcInterval = if rawGc == null then null else toString rawGc;
              size = rawSize;
              elements = mapAttrs (_: v: if isInt v then toString v else v) rawElems;
              comment = rawMap.comment or null;
            }
          else
            null;
        errors = allErrs;
      };

  # Validate a single chain definition.
  checkChain =
    tablePrefix: family: chainName: rawChain:
    let
      prefix = "${tablePrefix}chain `${chainName}`: ";
      nameErr = parsers.checkIdentifier "chain" chainName;
    in
    if !isAttrs rawChain then
      {
        normalized = null;
        errors = optional (nameErr != null) "${tablePrefix}${nameErr}" ++ [
          "${prefix}must be an attribute set"
        ];
      }
    else
      let
        fieldErrs = checkUnknownFields prefix validChainFields rawChain;
        commentErrs = checkComment prefix (rawChain.comment or null);

        rawType = rawChain.type or null;
        rawHook = rawChain.hook or null;
        rawPrio = rawChain.priority or null;
        rawDevice = rawChain.device or null;
        rawDevices = rawChain.devices or null;
        rawPolicy = rawChain.policy or null;

        isBase =
          rawType != null
          || rawHook != null
          || rawPrio != null
          || rawDevice != null
          || rawDevices != null
          || rawPolicy != null;

        basePresenceErrs = optionals isBase (
          optional (rawType == null) "${prefix}base chain requires `type`"
          ++ optional (rawHook == null) "${prefix}base chain requires `hook`"
          ++ optional (rawPrio == null) "${prefix}base chain requires `priority`"
        );

        familyHooksMap = schema.familyTypeHooks.${family} or { };
        allowedTypes = attrNames familyHooksMap;

        typeErrs = optionals (rawType != null) (
          if !isString rawType then
            [ "${prefix}`type` must be a string" ]
          else if !elem rawType schema.chainTypes then
            [
              "${prefix}unknown chain type `${str.show rawType}` (expected one of: ${str.oneOf schema.chainTypes})${str.didYouMean schema.chainTypes rawType}"
            ]
          else if !elem rawType allowedTypes then
            [
              "${prefix}chain type `${rawType}` is not supported for family `${family}` (allowed for `${family}`: ${str.oneOf allowedTypes})"
            ]
          else
            [ ]
        );

        allowedHooks =
          if rawType != null && isString rawType && (familyHooksMap ? ${rawType}) then
            familyHooksMap.${rawType}
          else
            [ ];

        hookErrs = optionals (rawHook != null) (
          if !isString rawHook then
            [ "${prefix}`hook` must be a string" ]
          else if !elem rawHook schema.hooks then
            [
              "${prefix}unknown hook `${str.show rawHook}` (expected one of: ${str.oneOf schema.hooks})${str.didYouMean schema.hooks rawHook}"
            ]
          else if typeErrs == [ ] && allowedHooks != [ ] && !elem rawHook allowedHooks then
            [
              "${prefix}hook `${rawHook}` is not valid for family `${family}` with chain type `${rawType}` (allowed: ${str.oneOf allowedHooks})"
            ]
          else
            [ ]
        );

        needsDevice = isBase && (family == "netdev" || rawHook == "ingress" || rawHook == "egress");

        deviceErrs =
          optional (rawDevice != null && rawDevices != null) "${prefix}cannot set both `device` and `devices`"
          ++ optional (
            needsDevice && rawDevice == null && rawDevices == null
          ) "${prefix}hook `${toString rawHook}` in family `${family}` requires `device` or `devices`"
          ++ optional (
            !needsDevice && (rawDevice != null || rawDevices != null)
          ) "${prefix}`device`/`devices` is only valid for `netdev` hooks or `inet` `ingress` hook"
          ++ optionals (rawDevice != null) (
            let
              e = parsers.checkDevice rawDevice;
            in
            optional (e != null) "${prefix}${e}"
          )
          ++ optionals (rawDevices != null) (
            if !isList rawDevices || rawDevices == [ ] then
              [ "${prefix}`devices` must be a non-empty list of interface names" ]
            else
              concatMap (
                d:
                let
                  e = parsers.checkDevice d;
                in
                optional (e != null) "${prefix}devices: ${e}"
              ) rawDevices
          );

        prioRes =
          if rawPrio != null && typeErrs == [ ] && hookErrs == [ ] && rawType != null && rawHook != null then
            parsers.parsePriority {
              inherit family;
              chainType = rawType;
              hook = rawHook;
              raw = rawPrio;
            }
          else
            {
              value = null;
              rendered = null;
              error = null;
            };
        prioErrs = optional (prioRes.error != null) "${prefix}${prioRes.error}";

        policyErrs = optionals (rawPolicy != null) (
          let
            e = parsers.checkPolicy rawPolicy;
          in
          optional (e != null) "${prefix}${e}"
        );

        rawRules = rawChain.rules or [ ];
        ruleErrs =
          if !isList rawRules then
            [ "${prefix}`rules` must be a list of strings" ]
          else
            concatMap (
              entry:
              let
                idx = entry.idx;
                r = entry.val;
              in
              if !isString r then
                [ "${prefix}rule #${toString idx} must be a string" ]
              else
                let
                  e = parsers.checkSafeRule r;
                in
                optional (e != null) "${prefix}rule #${toString idx}: ${e}"
            ) (lib.imap1 (idx: val: { inherit idx val; }) rawRules);

        allErrs =
          optional (nameErr != null) "${tablePrefix}${nameErr}"
          ++ fieldErrs
          ++ commentErrs
          ++ basePresenceErrs
          ++ typeErrs
          ++ hookErrs
          ++ deviceErrs
          ++ prioErrs
          ++ policyErrs
          ++ ruleErrs;
      in
      {
        normalized =
          if allErrs == [ ] then
            {
              name = chainName;
              type = rawType;
              hook = rawHook;
              priority = prioRes.rendered;
              device = rawDevice;
              devices = rawDevices;
              policy = rawPolicy;
              comment = rawChain.comment or null;
              rules = rawRules;
            }
          else
            null;
        errors = allErrs;
      };

  # Validate a single table definition.
  checkTable =
    tableName: rawTable:
    let
      nameErr = parsers.checkIdentifier "table" tableName;
    in
    if !isAttrs rawTable then
      {
        normalized = null;
        errors = optional (nameErr != null) nameErr ++ [
          "table `${tableName}`: must be an attribute set"
        ];
        warnings = [ ];
      }
    else
      let
        rawFamily = rawTable.family or null;
        familyValid = isString rawFamily && elem rawFamily schema.families;
        tablePrefix = "table `${if isString rawFamily then rawFamily else "?"} ${tableName}`: ";

        fieldErrs = checkUnknownFields tablePrefix validTableFields rawTable;
        commentErrs = checkComment tablePrefix (rawTable.comment or null);

        familyErrs =
          if rawFamily == null then
            [
              "table `${tableName}`: missing required `family` (expected one of: ${str.oneOf schema.families})"
            ]
          else if !isString rawFamily then
            [ "table `${tableName}`: `family` must be a string" ]
          else if !familyValid then
            [
              "table `${tableName}`: unknown family `${str.show rawFamily}` (expected one of: ${str.oneOf schema.families})${str.didYouMean schema.families rawFamily}"
            ]
          else
            [ ];

        rawSets = rawTable.sets or { };
        setsTypeErrs = optional (!isAttrs rawSets) "${tablePrefix}`sets` must be an attribute set";
        setResults = if isAttrs rawSets then mapAttrs (checkSet tablePrefix) rawSets else { };
        setErrs = concatMap (r: r.errors) (mapAttrsToList (_: r: r) setResults);

        rawMaps = rawTable.maps or { };
        mapsTypeErrs = optional (!isAttrs rawMaps) "${tablePrefix}`maps` must be an attribute set";
        mapResults = if isAttrs rawMaps then mapAttrs (checkMap tablePrefix) rawMaps else { };
        mapErrs = concatMap (r: r.errors) (mapAttrsToList (_: r: r) mapResults);

        rawChains = rawTable.chains or { };
        chainsTypeErrs = optional (!isAttrs rawChains) "${tablePrefix}`chains` must be an attribute set";
        chainResults =
          if isAttrs rawChains && familyValid then
            mapAttrs (checkChain tablePrefix rawFamily) rawChains
          else
            { };
        chainErrs = concatMap (r: r.errors) (mapAttrsToList (_: r: r) chainResults);

        structErrs =
          optional (nameErr != null) nameErr
          ++ fieldErrs
          ++ commentErrs
          ++ familyErrs
          ++ setsTypeErrs
          ++ setErrs
          ++ mapsTypeErrs
          ++ mapErrs
          ++ chainsTypeErrs
          ++ chainErrs;

        normalized =
          if structErrs == [ ] then
            {
              name = tableName;
              family = rawFamily;
              comment = rawTable.comment or null;
              sets = mapAttrs (_: r: r.normalized) setResults;
              maps = mapAttrs (_: r: r.normalized) mapResults;
              chains = mapAttrs (_: r: r.normalized) chainResults;
            }
          else
            null;

        cross =
          if normalized != null then
            checks.checkTableCross normalized
          else
            {
              errors = [ ];
              warnings = [ ];
            };
      in
      {
        inherit normalized;
        errors = structErrs ++ cross.errors;
        warnings = cross.warnings;
      };

  # --- Rendering ---

  renderSet =
    s:
    let
      lines = [
        "  set ${s.name} {"
      ]
      ++ optional (s.comment != null) "    comment \"${s.comment}\""
      ++ [ "    type ${s.type}" ]
      ++ optional (s.flags != [ ]) "    flags ${concatStringsSep ", " s.flags}"
      ++ optional s.autoMerge "    auto-merge"
      ++ optional (s.timeout != null) "    timeout ${s.timeout}"
      ++ optional (s.gcInterval != null) "    gc-interval ${s.gcInterval}"
      ++ optional (s.size != null) "    size ${toString s.size}"
      ++ optional (s.elements != [ ]) ("    elements = { " + concatStringsSep ", " s.elements + " }")
      ++ [ "  }" ];
    in
    concatStringsSep "\n" lines;

  renderMap =
    m:
    let
      elemPairs = map (k: "${k} : ${m.elements.${k}}") (sort (a: b: a < b) (attrNames m.elements));
      lines = [
        "  map ${m.name} {"
      ]
      ++ optional (m.comment != null) "    comment \"${m.comment}\""
      ++ [ "    type ${m.keyType} : ${m.valueType}" ]
      ++ optional (m.flags != [ ]) "    flags ${concatStringsSep ", " m.flags}"
      ++ optional m.autoMerge "    auto-merge"
      ++ optional (m.timeout != null) "    timeout ${m.timeout}"
      ++ optional (m.gcInterval != null) "    gc-interval ${m.gcInterval}"
      ++ optional (m.size != null) "    size ${toString m.size}"
      ++ optional (elemPairs != [ ]) ("    elements = { " + concatStringsSep ", " elemPairs + " }")
      ++ [ "  }" ];
    in
    concatStringsSep "\n" lines;

  renderChain =
    c:
    let
      devClause =
        if c.device != null then
          " device \"${c.device}\""
        else if c.devices != null then
          " devices = { " + concatStringsSep ", " (map (d: "\"${d}\"") c.devices) + " }"
        else
          "";
      policyClause = optionalString (c.policy != null) " policy ${c.policy};";
      hookLine = optional (c.hook != null) (
        "    type ${c.type} hook ${c.hook}${devClause} priority ${c.priority};${policyClause}"
      );
      lines = [
        "  chain ${c.name} {"
      ]
      ++ optional (c.comment != null) "    comment \"${c.comment}\""
      ++ hookLine
      ++ map (r: "    ${r}") c.rules
      ++ [ "  }" ];
    in
    concatStringsSep "\n" lines;

  renderTableContent =
    t:
    let
      setBlocks = map (n: renderSet t.sets.${n}) (sort (a: b: a < b) (attrNames t.sets));
      mapBlocks = map (n: renderMap t.maps.${n}) (sort (a: b: a < b) (attrNames t.maps));
      chainBlocks = map (n: renderChain t.chains.${n}) (sort (a: b: a < b) (attrNames t.chains));
      commentLine = optional (t.comment != null) "  comment \"${t.comment}\"";
    in
    concatStringsSep "\n\n" (commentLine ++ setBlocks ++ mapBlocks ++ chainBlocks);

  renderTable =
    t:
    let
      body = renderTableContent t;
    in
    "table ${t.family} ${t.name} {\n${body}\n}";

  # Validate a full nftables configuration `{ flushRuleset?, tables }`.
  checkConfig' =
    rawCfg:
    if !isAttrs rawCfg then
      {
        problems = [
          {
            scope = "config";
            table = null;
            message = "nftables configuration must be an attribute set";
          }
        ];
        errors = [ "nftables configuration must be an attribute set" ];
        warnings = [ ];
        text = "";
        tablesText = "";
        tables = { };
      }
    else
      let
        fieldErrs = checkUnknownFields "" validConfigFields rawCfg;
        rawFlush = rawCfg.flushRuleset or false;
        flushErrs = optional (!isBool rawFlush) "`flushRuleset` must be a bool";
        rawTables = rawCfg.tables or { };
        tablesTypeErrs = optional (!isAttrs rawTables) "`tables` must be an attribute set";

        topProblems = map (m: {
          scope = "config";
          table = null;
          message = m;
        }) (fieldErrs ++ flushErrs ++ tablesTypeErrs);

        tableNames = if isAttrs rawTables then sort (a: b: a < b) (attrNames rawTables) else [ ];
        tableResults = map (n: {
          name = n;
          res = checkTable n rawTables.${n};
        }) tableNames;

        tableProblems = concatMap (
          tr:
          map (m: {
            scope = "table";
            table = tr.name;
            message = m;
          }) tr.res.errors
        ) tableResults;

        allProblems = topProblems ++ tableProblems;
        allErrors = map (p: p.message) allProblems;
        allWarnings = concatMap (tr: tr.res.warnings) tableResults;

        validTables = filter (tr: tr.res.normalized != null) tableResults;
        tablesText =
          let
            rendered = concatStringsSep "\n\n" (map (tr: renderTable tr.res.normalized) validTables);
          in
          if rendered == "" then "" else "${rendered}\n";
        text = optionalString (isBool rawFlush && rawFlush) "flush ruleset\n\n" + tablesText;

        nixosTables = builtins.listToAttrs (
          map (tr: {
            name = tr.name;
            value = {
              inherit (tr.res.normalized) family;
              content = renderTableContent tr.res.normalized;
            };
          }) validTables
        );
      in
      {
        problems = allProblems;
        errors = allErrors;
        warnings = allWarnings;
        inherit text tablesText;
        tables = nixosTables;
      };

  report =
    errors:
    "typed-nftables.nix: invalid nftables configuration:\n" + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawCfg:
    let
      r = checkConfig' rawCfg;
      warned = lib.foldr (w: lib.warn "typed-nftables.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        config = rawCfg;
        inherit (r)
          text
          tablesText
          tables
          warnings
          ;
      } r.warnings;

  nftablesModule = import ./modules.nix {
    inherit checkConfig';
    nftablesLib = public;
  };

  evalConfig =
    {
      modules,
      specialArgs ? { },
    }:
    let
      eval = lib.evalModules {
        inherit specialArgs;
        modules = [ nftablesModule ] ++ modules;
      };
    in
    {
      inherit (eval) config options;
      inherit (eval.config.result)
        flushRuleset
        tables
        text
        tablesText
        nixosTables
        warnings
        ;
    };

  public = {
    inherit
      mkConfig
      evalConfig
      ;

    # Validate configuration without throwing: { problems, errors, warnings, text, tablesText, tables }.
    checkConfig = checkConfig';

    # Schema metadata for introspection.
    inherit schema;

    # NixOS-style module declaring `flushRuleset`, `tables`, `assertions`, `warnings`.
    module = nftablesModule;

    # Build a derivation containing `etc/<fileName>`, verified at build time
    # with `nft --check --file` inside Linux Kernel Library (`lklWithFirewall`).
    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        nftables ? pkgs.nftables,
        verify ? pkgs.stdenv.hostPlatform.isLinux,
        fileName ? "nftables.conf",
        name ? "nftables-ruleset",
      }:
      let
        evaluated =
          if config != null then
            mkConfig config
          else
            evalConfig {
              inherit specialArgs;
              modules = [ { _module.args.pkgs = lib.mkDefault pkgs; } ] ++ modules;
            };
      in
      import ./build.nix { inherit lib; } {
        inherit
          pkgs
          nftables
          verify
          fileName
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
        ;
      buildFile = import ./build.nix { inherit lib; };
    };
  };
in
public
