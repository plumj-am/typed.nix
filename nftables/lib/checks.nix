# Cross-setting checks and safety warnings for typed-nftables.nix.
{ lib, schema }:
let
  str = import ../../lib/strings.nix { inherit lib; };

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    isList
    isString
    match
    ;
  inherit (lib)
    any
    concatMap
    hasInfix
    mapAttrsToList
    optional
    optionals
    splitString
    ;

  # Strip double-quoted strings (e.g. comments) so tokens inside comments
  # do not trigger `@set` or `jump`/`goto` reference checks.
  stripQuoted =
    rule:
    let
      parts = splitString "\"" rule;
      outside = concatMap (p: optional (lib.mod p.idx 2 == 0) p.val) (
        lib.imap0 (idx: val: { inherit idx val; }) parts
      );
    in
    lib.concatStringsSep " " outside;

  # Extract all `@<ident>` set/map references from a rule string.
  extractSetRefs =
    rule:
    let
      cleaned = stripQuoted rule;
      tokens = str.words (
        lib.replaceStrings [ "," ";" "{" "}" "(" ")" ] [ " " " " " " " " " " " " ] cleaned
      );
    in
    concatMap (
      tok:
      let
        m = match "@([A-Za-z_][A-Za-z0-9_.-]*)" tok;
      in
      optional (m != null) (elemAt m 0)
    ) tokens;

  # Extract all `jump <chain>` and `goto <chain>` target names from a rule or verdict string.
  extractChainTargets =
    rule:
    let
      cleaned = stripQuoted rule;
      tokens = str.words (
        lib.replaceStrings
          [
            ","
            ";"
            "{"
            "}"
            "("
            ")"
            ":"
          ]
          [
            " "
            " "
            " "
            " "
            " "
            " "
            " "
          ]
          cleaned
      );
      pairs = lib.zipLists tokens (if tokens == [ ] then [ ] else lib.tail tokens);
    in
    concatMap (
      p:
      optional (
        (p.fst == "jump" || p.fst == "goto") && str.matches "[A-Za-z_][A-Za-z0-9_.-]*" p.snd
      ) p.snd
    ) pairs;

  # Heuristic check: does a list of rules contain an `established,related` allow rule?
  hasEstablishedRelated =
    rules:
    any (
      r:
      let
        low = lib.toLower r;
      in
      hasInfix "ct state" low
      && hasInfix "established" low
      && (hasInfix "related" low || hasInfix "accept" low)
    ) rules;

  # Heuristic check: does a list of rules accept loopback (`lo`) traffic?
  hasLoopbackAccept =
    rules:
    any (
      r:
      let
        low = lib.toLower r;
      in
      (
        hasInfix "iifname \"lo\"" low
        || hasInfix "iifname lo" low
        || hasInfix "iif \"lo\"" low
        || hasInfix "iif lo" low
      )
      && hasInfix "accept" low
    ) rules;

  # Validate a single normalized table for cross-chain, cross-set, and safety invariants.
  # Expects `{ name, family, sets, maps, chains }` where each sub-attr has already passed
  # structural validation.
  checkTableCross =
    table:
    let
      tablePrefix = "table `${table.family} ${table.name}`: ";
      setNames = attrNames table.sets;
      mapNames = attrNames table.maps;
      allSetAndMapNames = setNames ++ mapNames;
      chainNames = attrNames table.chains;

      # 1. Duplicate names between sets and maps.
      dupSetMapErrors = concatMap (
        n: optional (elem n mapNames) "${tablePrefix}name `${n}` is declared as both a set and a map"
      ) setNames;

      # 2. Validate `@setname` and `jump`/`goto` references in every chain's rules.
      ruleRefErrors = concatMap (
        chainName:
        let
          chain = table.chains.${chainName};
          chainPrefix = "${tablePrefix}chain `${chainName}`: ";
          rules = chain.rules or [ ];
        in
        concatMap (
          rule:
          let
            setRefs = extractSetRefs rule;
            missingSetErrs = concatMap (
              ref:
              optional (!elem ref allSetAndMapNames) (
                "${chainPrefix}references undeclared set/map `@${ref}`" + str.didYouMean allSetAndMapNames ref
              )
            ) setRefs;

            targets = extractChainTargets rule;
            missingChainErrs = concatMap (
              target:
              optional (!elem target chainNames) (
                "${chainPrefix}jumps/gotos undeclared chain `${target}`" + str.didYouMean chainNames target
              )
            ) targets;
          in
          missingSetErrs ++ missingChainErrs
        ) rules
      ) chainNames;

      # 3. Validate `jump`/`goto` targets inside verdict maps.
      mapVerdictErrors = concatMap (
        mapName:
        let
          m = table.maps.${mapName};
          isVerdict = m.valueType == "verdict";
          elems = m.elements or { };
          values =
            if lib.isAttrs elems then
              mapAttrsToList (_: v: if isString v then v else toString v) elems
            else
              [ ];
        in
        optionals isVerdict (
          concatMap (
            v:
            let
              targets = extractChainTargets v;
            in
            concatMap (
              target:
              optional (!elem target chainNames) (
                "${tablePrefix}map `${mapName}`: verdict `${v}` references undeclared chain `${target}`"
                + str.didYouMean chainNames target
              )
            ) targets
          ) values
        )
      ) mapNames;

      # Collect all referenced chain targets across rules and verdict maps (for unreachable warning).
      allReferencedChains =
        concatMap (
          chainName: concatMap extractChainTargets (table.chains.${chainName}.rules or [ ])
        ) chainNames
        ++ concatMap (
          mapName:
          let
            m = table.maps.${mapName};
            elems = m.elements or { };
          in
          optionals (m.valueType == "verdict" && lib.isAttrs elems) (
            concatMap (v: if isString v then extractChainTargets v else [ ]) (mapAttrsToList (_: v: v) elems)
          )
        ) mapNames;

      # 4. Safety & operational warnings.
      chainWarnings = concatMap (
        chainName:
        let
          chain = table.chains.${chainName};
          chainPrefix = "${tablePrefix}chain `${chainName}`: ";
          isBase = chain.hook != null;
          rules = chain.rules or [ ];
        in
        # Lockout warnings on `input` base chain with `policy = "drop"`.
        optionals (isBase && chain.hook == "input" && chain.policy == "drop") (
          optional (!hasEstablishedRelated rules)
            "${chainPrefix}`input` chain has `policy = \"drop\"` without a `ct state established,related` rule (risk of locking out return traffic / SSH)"
          ++
            optional (!hasLoopbackAccept rules)
              "${chainPrefix}`input` chain has `policy = \"drop\"` without an `iifname \"lo\" accept` rule (local services may fail)"
        )
        # `nat` chain with `policy = "drop"` warning.
        ++
          optional (isBase && chain.type == "nat" && chain.policy == "drop")
            "${chainPrefix}`nat` chain has `policy = \"drop\"`; unmatched packets will be dropped instead of bypassing NAT"
        # Empty `drop` base chain warning.
        ++
          optional
            (
              isBase
              && (chain.hook == "output" || chain.hook == "forward")
              && chain.policy == "drop"
              && rules == [ ]
            )
            "${chainPrefix}`${chain.hook}` chain has `policy = \"drop\"` with no rules; all ${chain.hook} traffic will be dropped"
        # Unreachable non-base chain warning.
        ++ optional (
          !isBase && !elem chainName allReferencedChains
        ) "${chainPrefix}non-base chain is never referenced by any `jump`, `goto`, or verdict map"
      ) chainNames;
    in
    {
      errors = dupSetMapErrors ++ ruleRefErrors ++ mapVerdictErrors;
      warnings = chainWarnings;
    };
in
{
  inherit
    extractSetRefs
    extractChainTargets
    checkTableCross
    ;
}
