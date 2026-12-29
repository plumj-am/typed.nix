# OpenSSH client (`ssh_config`) validation, semantic checks, and rendering.
{ lib, schema }:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    foldl'
    head
    isAttrs
    isBool
    isInt
    isList
    isPath
    isString
    length
    match
    stringLength
    substring
    tail
    typeOf
    ;
  inherit (lib)
    concatLists
    concatMap
    concatMapStrings
    concatStringsSep
    hasInfix
    hasPrefix
    imap0
    mapAttrsToList
    optional
    optionals
    removePrefix
    sort
    toLower
    ;
  inherit (str)
    didYouMean
    isCIDR
    isIPv4
    isIPv6
    words
    ;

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

  commaListParsers = [
    "alg_cipher"
    "alg_mac"
    "alg_kex"
    "alg_key_sig"
    "alg_sig"
    "preferred_auth"
    "proxy_jump"
  ];

  spaceListParsers = [
    "canonical_cnames"
    "channel_timeout"
    "ip_qos"
    "path_list"
    "pattern_list"
  ];

  singlePathParsers = [
    "path"
    "client_path_or_none"
    "forward_agent"
    "identity_agent"
    "quoted_string"
  ];

  quoteArg =
    s:
    if hasInfix "\n" s || hasInfix "\r" s then
      s
    else if hasPrefix "\"" s && lib.hasSuffix "\"" s && stringLength s >= 2 then
      s
    else
      str.quoteIfNeeded s;

  encodeValue =
    spec: v:
    if isAttrs v && !(v ? outPath) && spec.parser == "set_env" then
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
          fmt = if spec.parser == "path_list" then quoteArg else lib.id;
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
      "needs OpenSSH ${intro} or later (validating against ${schema.version})"
    else
      "unknown directive${didYouMean (attrNames schema.directives) name}";

  checkDirective =
    name: v:
    if v == null then
      {
        canonical =
          let
            r = schema.resolveDirective name;
          in
          if r == null then name else r.canonical;
        multi = false;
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
          multi = false;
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
            optional (resolved.deprecated or false) "directive is deprecated in OpenSSH ${schema.version}"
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
          inherit (resolved) multi;
          lines = if encodeErrors == [ ] then lines else [ ];
          errors = encodeErrors ++ multiErrors ++ valueErrors;
          warnings = valueWarnings;
        };

  checkDirectiveSet =
    {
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
            r = checkDirective rawName attrs.${rawName};
          in
          r // { inherit rawName; }
        ) rawNames;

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

  # --- Host pattern validation ----------------------------------------------

  checkHostPattern =
    raw:
    let
      rawStr =
        if isString raw then
          raw
        else if isList raw then
          if lib.all isString raw then concatStringsSep " " raw else null
        else
          null;
    in
    if rawStr == null then
      {
        rendered = "";
        isWildcard = false;
        errors = [ "Host pattern must be a string or list of strings" ];
      }
    else
      let
        line = str.singleLine rawStr;
      in
      if line.error != null then
        {
          rendered = "";
          isWildcard = false;
          errors = [ line.error ];
        }
      else
        let
          toks = words line.value;
          hasStar = elem "*" toks;
          hasNeg = lib.any (hasPrefix "!") toks;
          badToks = filter (t: t == "!") toks;
        in
        if toks == [ ] then
          {
            rendered = "";
            isWildcard = false;
            errors = [ "Host pattern must not be empty" ];
          }
        else if badToks != [ ] then
          {
            rendered = "";
            isWildcard = false;
            errors = [ "Host pattern contains bare `!` without a pattern" ];
          }
        else
          {
            rendered = concatStringsSep " " toks;
            isWildcard = hasStar && !hasNeg;
            errors = [ ];
          };

  # --- Client Match condition parsing & validation --------------------------

  # Split a Match condition string into tokens, keeping double-quoted strings
  # (e.g. `exec "test -f /tmp/foo"`) intact as a single token.
  tokenizeMatch =
    s:
    let
      len = stringLength s;
      go =
        i: acc:
        if i >= len then
          {
            tokens = acc;
            error = null;
          }
        else
          let
            ch = substring i 1 s;
          in
          if ch == " " || ch == "\t" then
            go (i + 1) acc
          else if ch == "\"" then
            let
              scanQuoted =
                j: buf:
                if j >= len then
                  {
                    tokens = acc;
                    error = "unterminated double quote in Match condition";
                  }
                else
                  let
                    c = substring j 1 s;
                  in
                  if c == "\"" then
                    go (j + 1) (acc ++ [ buf ])
                  else if c == "\\" && j + 1 < len then
                    scanQuoted (j + 2) (buf + substring (j + 1) 1 s)
                  else
                    scanQuoted (j + 1) (buf + c);
            in
            scanQuoted (i + 1) ""
          else
            let
              scanWord =
                j: buf:
                if j >= len then
                  go j (acc ++ [ buf ])
                else
                  let
                    c = substring j 1 s;
                  in
                  if c == " " || c == "\t" then go j (acc ++ [ buf ]) else scanWord (j + 1) (buf + c);
            in
            scanWord i "";
    in
    go 0 [ ];

  checkClientMatchArg =
    canon: arg: allowEmpty:
    if arg == "" then
      if allowEmpty then [ ] else [ "missing argument for Match criterion `${canon}`" ]
    else if canon == "localnetwork" then
      let
        items = lib.splitString "," arg;
        checkOne =
          item:
          if item == "" then
            "empty pattern in `localnetwork ${arg}`"
          else if hasPrefix "!" item then
            "negation `!` is not allowed on `localnetwork` entries (`${item}`); negate the criterion with `!localnetwork` instead"
          else if isCIDR item || isIPv4 item || isIPv6 item then
            null
          else
            "invalid CIDR/address `${item}` in `Match localnetwork`";
      in
      filter (e: e != null) (map checkOne items)
    else if canon == "sessiontype" then
      let
        items = lib.splitString "," arg;
        valid = [
          "shell"
          "exec"
          "subsystem"
          "none"
        ];
        checkOne =
          item:
          let
            v = toLower (if hasPrefix "!" item then removePrefix "!" item else item);
          in
          if v == "" then
            "empty pattern in `sessiontype ${arg}`"
          else if hasInfix "*" v || hasInfix "?" v || elem v valid then
            null
          else
            "invalid sessiontype `${item}` (expected ${str.oneOf valid})";
      in
      filter (e: e != null) (map checkOne items)
    else
      [ ];

  parseMatchTokens =
    tokens:
    let
      go =
        acc: rest:
        if rest == [ ] then
          {
            items = acc;
            errors = [ ];
          }
        else
          let
            rawTok = head rest;
            rem = tail rest;
            neg = hasPrefix "!" rawTok;
            unneg = if neg then removePrefix "!" rawTok else rawTok;
            eqMatch = match "([^=]+)=(.*)" unneg;
            key = if eqMatch != null then elemAt eqMatch 0 else unneg;
            inlineArg = if eqMatch != null then elemAt eqMatch 1 else null;
            resolved = schema.resolveMatchCriterion key;
          in
          if resolved == null then
            let
              intro = schema.matchCriterionIntroducedIn key;
              msg =
                if intro != null then
                  "Match criterion `${key}` needs OpenSSH ${intro} or later (validating against ${schema.version})"
                else
                  "unknown Match criterion `${key}`${didYouMean (attrNames schema.matchCriteria) key}";
            in
            {
              items = acc;
              errors = [ msg ];
            }
          else if !resolved.takesArg then
            if inlineArg != null then
              {
                items = acc;
                errors = [ "Match criterion `${resolved.canonical}` does not take an argument" ];
              }
            else
              go (
                acc
                ++ [
                  {
                    canonical = resolved.canonical;
                    negated = neg;
                    arg = null;
                    allowEmpty = false;
                  }
                ]
              ) rem
          else if inlineArg != null then
            go (
              acc
              ++ [
                {
                  canonical = resolved.canonical;
                  negated = neg;
                  arg = inlineArg;
                  allowEmpty = resolved.allowEmpty or false;
                }
              ]
            ) rem
          else if rem == [ ] then
            {
              items = acc;
              errors = [ "Match criterion `${resolved.canonical}` requires an argument" ];
            }
          else
            go (
              acc
              ++ [
                {
                  canonical = resolved.canonical;
                  negated = neg;
                  arg = head rem;
                  allowEmpty = resolved.allowEmpty or false;
                }
              ]
            ) (tail rem);
    in
    go [ ] tokens;

  checkMatchCondition =
    cond:
    let
      parsed =
        if isString cond then
          let
            line = str.singleLine cond;
          in
          if line.error != null then
            {
              items = [ ];
              errors = [ line.error ];
            }
          else
            let
              tokRes = tokenizeMatch line.value;
            in
            if tokRes.error != null then
              {
                items = [ ];
                errors = [ tokRes.error ];
              }
            else
              parseMatchTokens tokRes.tokens
        else if isAttrs cond then
          let
            entries = mapAttrsToList (
              rawKey: v:
              if v == null || v == false then
                {
                  items = [ ];
                  errors = [ ];
                }
              else
                let
                  neg = hasPrefix "!" rawKey;
                  key = if neg then removePrefix "!" rawKey else rawKey;
                  resolved = schema.resolveMatchCriterion key;
                in
                if resolved == null then
                  let
                    intro = schema.matchCriterionIntroducedIn key;
                    msg =
                      if intro != null then
                        "Match criterion `${key}` needs OpenSSH ${intro} or later (validating against ${schema.version})"
                      else
                        "unknown Match criterion `${key}`${didYouMean (attrNames schema.matchCriteria) key}";
                  in
                  {
                    items = [ ];
                    errors = [ msg ];
                  }
                else if !resolved.takesArg then
                  if v == true then
                    {
                      items = [
                        {
                          canonical = resolved.canonical;
                          negated = neg;
                          arg = null;
                          allowEmpty = false;
                        }
                      ];
                      errors = [ ];
                    }
                  else
                    {
                      items = [ ];
                      errors = [ "Match criterion `${resolved.canonical}` does not take an argument (use `true`)" ];
                    }
                else
                  let
                    valStr =
                      if isList v then
                        concatStringsSep "," (map toString v)
                      else if isString v || isInt v then
                        toString v
                      else
                        null;
                  in
                  if valStr == null then
                    {
                      items = [ ];
                      errors = [ "Match criterion `${resolved.canonical}` must be a string, int, or list" ];
                    }
                  else
                    let
                      line = str.singleLine valStr;
                    in
                    if line.error != null then
                      {
                        items = [ ];
                        errors = [ line.error ];
                      }
                    else
                      {
                        items = [
                          {
                            canonical = resolved.canonical;
                            negated = neg;
                            arg = line.value;
                            allowEmpty = resolved.allowEmpty or false;
                          }
                        ];
                        errors = [ ];
                      }
            ) cond;
          in
          {
            items = concatMap (e: e.items) entries;
            errors = concatMap (e: e.errors) entries;
          }
        else
          {
            items = [ ];
            errors = [ "Match condition must be a string or an attribute set" ];
          };

      items = parsed.items;
      hasAll = lib.any (i: i.canonical == "all") items;
      # For attrset inputs, canonical/final must precede `all` when rendered.
      orderedItems =
        if isAttrs cond && hasAll && length items == 2 then
          let
            nonAll = filter (i: i.canonical != "all") items;
            allItem = filter (i: i.canonical == "all") items;
          in
          if
            length nonAll == 1
            && elem (head nonAll).canonical [
              "canonical"
              "final"
            ]
          then
            nonAll ++ allItem
          else
            items
        else
          items;
      isValidAllOrdered =
        !hasAll
        || length orderedItems == 1
        || (
          length orderedItems == 2
          && (lib.last orderedItems).canonical == "all"
          && elem (head orderedItems).canonical [
            "canonical"
            "final"
          ]
        );
      isUnconditionalAll = hasAll && length orderedItems == 1 && !(head orderedItems).negated;
      semanticErrors =
        parsed.errors
        ++ optional (parsed.errors == [ ] && orderedItems == [ ]) "Match condition must not be empty"
        ++ optional (
          !isValidAllOrdered
        ) "`Match all` can only appear alone or immediately after `canonical` or `final`"
        ++ concatMap (
          i: optionals (i.arg != null) (checkClientMatchArg i.canonical i.arg i.allowEmpty)
        ) orderedItems;

      renderItem =
        i:
        let
          k = (if i.negated then "!" else "") + i.canonical;
        in
        if i.arg == null then k else "${k} ${str.quoteIfNeeded i.arg}";
    in
    {
      errors = semanticErrors;
      isAll = isUnconditionalAll;
      rendered = concatStringsSep " " (map renderItem orderedItems);
    };

  # --- Whole-config semantic checks & invariants ----------------------------

  isEnabled =
    v:
    v != null
    && !(elem (toLower v) [
      "no"
      "false"
    ]);

  checkWhole =
    {
      global,
      hostBlocks,
      matchBlocks,
    }:
    let
      first = m: k: if m ? ${k} && m.${k} != [ ] then head m.${k} else null;
      allOf = m: k: m.${k} or [ ];

      allBlocks =
        map (b: {
          kind = "Host";
          label = "Host ${b.pattern}";
          isCatchAll = b.isWildcard;
          settings = b.byCanonical;
        }) hostBlocks
        ++ map (b: {
          kind = "Match";
          label = "Match ${b.cond}";
          isCatchAll = b.isAll;
          settings = b.byCanonical;
        }) matchBlocks;

      globalControlPath = first global "ControlPath";
      globalControlMaster = first global "ControlMaster";
      globalIdentitiesOnly = first global "IdentitiesOnly";
      globalCanonicalDomains = first global "CanonicalDomains";

      # Check per-block invariants (including global scope).
      checkBlockInvariants =
        {
          prefix,
          isWildcardOrGlobal,
          m,
          inheritGlobal,
        }:
        let
          cp =
            let
              local = first m "ControlPath";
            in
            if local != null then
              local
            else if inheritGlobal then
              globalControlPath
            else
              null;
          cm =
            let
              local = first m "ControlMaster";
            in
            if local != null then
              local
            else if inheritGlobal then
              globalControlMaster
            else
              null;
          cper = first m "ControlPersist";
          fa = first m "ForwardAgent";
          shkc = first m "StrictHostKeyChecking";
          pj = first m "ProxyJump";
          pc = first m "ProxyCommand";
          idFiles = allOf m "IdentityFile";
          idOnly =
            let
              local = first m "IdentitiesOnly";
            in
            if local != null then
              local
            else if inheritGlobal then
              globalIdentitiesOnly
            else
              null;
          canonHost = first m "CanonicalizeHostname";
          canonDom =
            let
              local = first m "CanonicalDomains";
            in
            if local != null then
              local
            else if inheritGlobal then
              globalCanonicalDomains
            else
              null;
        in
        # ControlPersist without ControlPath or with ControlMaster=no
        optional (
          isEnabled cper && (cp == null || toLower cp == "none")
        ) "${prefix}ControlPersist is enabled without ControlPath; multiplexing will not activate"
        ++ optional (
          isEnabled cper && cm != null && !isEnabled cm
        ) "${prefix}ControlPersist is enabled while ControlMaster is `${cm}`"
        ++ optional (
          isEnabled (first m "ControlMaster") && (cp == null || toLower cp == "none")
        ) "${prefix}ControlMaster is enabled without ControlPath; multiplexing will not activate"
        # ForwardAgent yes globally or on Host * / Match all
        ++ optional (
          isWildcardOrGlobal
          && fa != null
          && elem (toLower fa) [
            "yes"
            "true"
          ]
        ) "${prefix}ForwardAgent is enabled globally or on a wildcard block; restrict it to trusted hosts"
        # StrictHostKeyChecking no/off
        ++ optional (
          shkc != null
          && elem (toLower shkc) [
            "no"
            "false"
            "off"
          ]
        ) "${prefix}StrictHostKeyChecking is `${shkc}`; consider `accept-new` or `yes`"
        # ProxyJump and ProxyCommand together
        ++
          optional (pj != null && toLower pj != "none" && pc != null && toLower pc != "none")
            "${prefix}both ProxyJump and ProxyCommand are set; ProxyJump and ProxyCommand are mutually exclusive"
        # Many IdentityFile entries without IdentitiesOnly
        ++
          optional (length idFiles > 5 && !isEnabled idOnly)
            "${prefix}${toString (length idFiles)} IdentityFile entries configured without `IdentitiesOnly yes`; may exceed server MaxAuthTries"
        # CanonicalizeHostname without CanonicalDomains
        ++ optional (
          canonHost != null
          && elem (toLower canonHost) [
            "yes"
            "true"
            "always"
          ]
          && canonDom == null
        ) "${prefix}CanonicalizeHostname is `${canonHost}` without CanonicalDomains";

      globalWarnings = checkBlockInvariants {
        prefix = "";
        isWildcardOrGlobal = true;
        m = global;
        inheritGlobal = false;
      };

      blockInvariantWarnings = concatMap (
        b:
        checkBlockInvariants {
          prefix = "${b.label}: ";
          isWildcardOrGlobal = b.isCatchAll;
          m = b.settings;
          inheritGlobal = true;
        }
      ) allBlocks;

      # First-match-wins: global single-valued directive shadowed in a Host/Match block.
      globalSingleKeys = filter (
        k:
        let
          r = schema.resolveDirective k;
        in
        r != null && !r.multi
      ) (attrNames global);

      globalShadowWarnings = concatMap (
        b:
        concatMap (
          k:
          optional (b.settings ? ${k})
            "${b.label}: `${k}` is already set globally and will be ignored (OpenSSH ssh_config is first-match-wins)"
        ) globalSingleKeys
      ) allBlocks;

      # First-match-wins: single-valued directives in blocks after `Host *` or `Match all`
      # that were already set by the earlier catch-all block.
      singleKeysOf =
        m:
        filter (
          k:
          let
            r = schema.resolveDirective k;
          in
          r != null && !r.multi
        ) (attrNames m);

      catchAllWarnings =
        (foldl'
          (
            st: b:
            let
              shadowed = concatMap (
                ca:
                concatMap (
                  k:
                  optional (
                    b.settings ? ${k}
                  ) "${b.label}: `${k}` is shadowed by earlier `${ca.label}` (OpenSSH ssh_config is first-match-wins)"
                ) ca.singleKeys
              ) st.catchAlls;
              nextCatchAlls =
                if b.isCatchAll then
                  st.catchAlls
                  ++ [
                    {
                      inherit (b) label;
                      singleKeys = singleKeysOf b.settings;
                    }
                  ]
                else
                  st.catchAlls;
            in
            {
              catchAlls = nextCatchAlls;
              warns = st.warns ++ shadowed;
            }
          )
          {
            catchAlls = [ ];
            warns = [ ];
          }
          allBlocks
        ).warns;
    in
    {
      errors = [ ];
      warnings = globalWarnings ++ blockInvariantWarnings ++ globalShadowWarnings ++ catchAllWarnings;
    };

  # --- Whole config validation & rendering ----------------------------------

  normalizeInput =
    cfg:
    if isAttrs cfg && (cfg ? settings || cfg ? hosts || cfg ? matches) then
      {
        settings = cfg.settings or { };
        hosts = cfg.hosts or [ ];
        matches = cfg.matches or [ ];
      }
    else
      {
        settings = cfg;
        hosts = [ ];
        matches = [ ];
      };

  validateClient =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;

      globalRes = checkDirectiveSet {
        scope = "settings";
      } cfg.settings;

      hostResults =
        if !isList cfg.hosts then
          [
            {
              pattern = "";
              isWildcard = false;
              entries = [ ];
              byCanonical = { };
              problems = [
                {
                  scope = "hosts";
                  path = [ ];
                  message = "hosts must be a list";
                }
              ];
              warnings = [ ];
            }
          ]
        else
          imap0 (
            idx: blk:
            let
              prefix = "Host #${toString (idx + 1)}: ";
            in
            if !isAttrs blk then
              {
                pattern = "";
                isWildcard = false;
                entries = [ ];
                byCanonical = { };
                problems = [
                  {
                    scope = "hosts";
                    path = [ ];
                    message = "${prefix}block must be an attribute set with `host` and `settings`";
                  }
                ];
                warnings = [ ];
              }
            else if !(blk ? host) then
              {
                pattern = "";
                isWildcard = false;
                entries = [ ];
                byCanonical = { };
                problems = [
                  {
                    scope = "hosts";
                    path = [ ];
                    message = "${prefix}missing required `host` pattern";
                  }
                ];
                warnings = [ ];
              }
            else
              let
                patRes = checkHostPattern blk.host;
                blkLabel = if patRes.rendered != "" then "Host ${patRes.rendered}: " else prefix;
                setRes = checkDirectiveSet {
                  scope = "hosts";
                  labelPrefix = blkLabel;
                } (blk.settings or { });
                patProblems = map (m: {
                  scope = "hosts";
                  path = [ ];
                  message = "${prefix}${m}";
                }) patRes.errors;
              in
              {
                pattern = patRes.rendered;
                isWildcard = patRes.isWildcard;
                inherit (setRes) entries byCanonical;
                problems = patProblems ++ setRes.problems;
                warnings = setRes.warnings;
              }
          ) cfg.hosts;

      matchResults =
        if !isList cfg.matches then
          [
            {
              cond = "";
              isAll = false;
              entries = [ ];
              byCanonical = { };
              problems = [
                {
                  scope = "matches";
                  path = [ ];
                  message = "matches must be a list";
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
                    scope = "matches";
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
                    scope = "matches";
                    path = [ ];
                    message = "${prefix}missing required `match` condition";
                  }
                ];
                warnings = [ ];
              }
            else
              let
                condRes = checkMatchCondition blk.match;
                blkLabel = if condRes.rendered != "" then "Match ${condRes.rendered}: " else prefix;
                setRes = checkDirectiveSet {
                  scope = "matches";
                  labelPrefix = blkLabel;
                } (blk.settings or { });
                condProblems = map (m: {
                  scope = "matches";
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
          ) cfg.matches;

      directiveProblems =
        globalRes.problems
        ++ concatMap (b: b.problems) hostResults
        ++ concatMap (b: b.problems) matchResults;
      directiveWarnings =
        globalRes.warnings
        ++ concatMap (b: b.warnings) hostResults
        ++ concatMap (b: b.warnings) matchResults;

      wholeRes = checkWhole {
        global = globalRes.byCanonical;
        hostBlocks = hostResults;
        matchBlocks = matchResults;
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
      hostsText = concatStringsSep "\n" (
        map (b: "Host ${b.pattern}\n" + renderEntries "  " b.entries) hostResults
      );
      matchesText = concatStringsSep "\n" (
        map (b: "Match ${b.cond}\n" + renderEntries "  " b.entries) matchResults
      );
      blocksText = concatStringsSep "\n" (
        filter (s: s != "") [
          hostsText
          matchesText
        ]
      );

      text = concatStringsSep "\n" (
        filter (s: s != "") [
          globalText
          blocksText
        ]
      );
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
    "typed-openssh.nix: invalid ssh_config (checked against OpenSSH ${schema.version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkClientConfig =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;
      r = validateClient cfg;
      warned = lib.foldr (w: lib.warn "typed-openssh.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit (cfg) settings hosts matches;
        inherit (r) text globalText blocksText;
      } r.warnings;
in
{
  inherit
    checkDirective
    checkMatchCondition
    validateClient
    mkClientConfig
    report
    ;
}
