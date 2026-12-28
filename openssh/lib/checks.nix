# Match-block criteria validation and whole-config semantic checks.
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
    isString
    length
    tail
    ;
  inherit (lib)
    concatLists
    concatMap
    concatStringsSep
    hasInfix
    hasPrefix
    imap0
    mapAttrsToList
    optional
    optionals
    removePrefix
    toLower
    ;
  inherit (str)
    didYouMean
    isCIDR
    isIPv4
    isIPv6
    isPort
    words
    ;

  # Validate a comma-separated pattern list for a Match criterion argument.
  checkMatchArg =
    canon: arg:
    let
      items = lib.splitString "," arg;
      stripNeg = s: if hasPrefix "!" s then removePrefix "!" s else s;
      checkOne =
        item:
        let
          v = stripNeg item;
        in
        if v == "" then
          "empty pattern in `${canon} ${arg}`"
        else if canon == "LocalPort" then
          if v == "*" || isPort v then
            null
          else
            "invalid port `${v}` in `Match LocalPort` (expected 1..65535 or `*`)"
        else if canon == "Address" || canon == "LocalAddress" then
          if
            v == "*"
            || hasInfix "*" v
            || hasInfix "?" v
            || isCIDR v
            || isIPv4 v
            || isIPv6 v
          then
            null
          else
            "invalid address/CIDR `${v}` in `Match ${canon}`"
        else
          null;
      errs = filter (e: e != null) (map checkOne items);
    in
    if arg == "" then [ "missing argument for Match criterion `${canon}`" ] else errs;

  # Parse a Match condition string into a list of { negated, name, arg } tokens.
  parseMatchString =
    s:
    let
      ws = words s;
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
          in
          if hasPrefix "!" rawTok then
            {
              items = acc;
              errors = [
                "negation `!` belongs on the pattern argument, not the Match criterion `${rawTok}` (e.g. write `User !root`, not `!User root`)"
              ];
            }
          else
            let
              resolved = schema.resolveMatchCriterion rawTok;
            in
            if resolved == null then
              let
                intro = schema.matchCriterionIntroducedIn rawTok;
                msg =
                  if intro != null then
                    "Match criterion `${rawTok}` needs OpenSSH ${intro} or later (validating against ${schema.version})"
                  else
                    "unknown Match criterion `${rawTok}`${didYouMean (attrNames schema.matchCriteria) rawTok}";
              in
              {
                items = acc;
                errors = [ msg ];
              }
            else if !resolved.takesArg then
              go (
                acc
                ++ [
                  {
                    canonical = resolved.canonical;
                    arg = null;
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
                    arg = head rem;
                  }
                ]
              ) (tail rem);
    in
    go [ ] ws;

  # Normalize either a string or an attrset Match condition into
  # { rendered, isAll, errors }.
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
            parseMatchString line.value
        else if isAttrs cond then
          let
            entries = mapAttrsToList (
              k: v:
              if v == null || v == false then
                {
                  items = [ ];
                  errors = [ ];
                }
              else if hasPrefix "!" k then
                {
                  items = [ ];
                  errors = [
                    "negation `!` belongs on the pattern argument, not the Match criterion `${k}` (e.g. write `{ User = \"!root\"; }`)"
                  ];
                }
              else
                let
                  resolved = schema.resolveMatchCriterion k;
                in
                if resolved == null then
                  let
                    intro = schema.matchCriterionIntroducedIn k;
                    msg =
                      if intro != null then
                        "Match criterion `${k}` needs OpenSSH ${intro} or later (validating against ${schema.version})"
                      else
                        "unknown Match criterion `${k}`${didYouMean (attrNames schema.matchCriteria) k}";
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
                          arg = null;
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
                            arg = line.value;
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
      hasAll = lib.any (i: i.canonical == "All") items;
      semanticErrors =
        parsed.errors
        ++ optional (parsed.errors == [ ] && items == [ ]) "Match condition must not be empty"
        ++ optional (hasAll && length items > 1) "`Match All` cannot be combined with other criteria"
        ++ concatMap (
          i: optionals (i.arg != null) (checkMatchArg i.canonical i.arg)
        ) items;

      renderItem =
        i:
        if i.arg == null then
          i.canonical
        else
          "${i.canonical} ${str.quoteIfNeeded i.arg}";
    in
    {
      errors = semanticErrors;
      isAll = hasAll && length items == 1;
      rendered = concatStringsSep " " (map renderItem items);
    };

  # Find duplicate elements in a list, preserving first-duplicate order.
  duplicates =
    xs:
    (foldl'
      (
        st: x:
        if elem x st.seen then
          st // { dups = st.dups ++ optional (!elem x st.dups) x; }
        else
          st // { seen = st.seen ++ [ x ]; }
      )
      {
        seen = [ ];
        dups = [ ];
      }
      xs
    ).dups;

  # Whole-config semantic checks over already-validated global directives and Match blocks.
  #   global: { <CanonicalName> = [ "val1" ... ]; }
  #   blocks: [ { cond, isAll, settings = { <CanonicalName> = [ "val1" ... ]; } } ... ]
  checkWhole =
    { global, blocks }:
    let
      first = m: k: if m ? ${k} && m.${k} != [ ] then head m.${k} else null;
      allOf = m: k: m.${k} or [ ];

      # 1. Duplicate Port / ListenAddress.
      dupPorts = duplicates (allOf global "Port");
      dupListens = duplicates (allOf global "ListenAddress");

      # 2. AuthorizedKeysCommand without AuthorizedKeysCommandUser (sshd -t hard error).
      checkAuthCmd =
        prefix: m:
        let
          akc = first m "AuthorizedKeysCommand";
          akcu = first m "AuthorizedKeysCommandUser";
          apc = first m "AuthorizedPrincipalsCommand";
          apcu = first m "AuthorizedPrincipalsCommandUser";
        in
        optional (
          akc != null && toLower akc != "none" && (akcu == null || toLower akcu == "none")
        ) "${prefix}AuthorizedKeysCommand is set without AuthorizedKeysCommandUser"
        ++ optional (
          apc != null && toLower apc != "none" && (apcu == null || toLower apcu == "none")
        ) "${prefix}AuthorizedPrincipalsCommand is set without AuthorizedPrincipalsCommandUser";

      # 3. Match blocks appearing after an unconditional `Match All`.
      afterAllWarnings =
        (foldl'
          (
            st: b:
            if st.seenAll then
              st
              // {
                warns = st.warns ++ [
                  "Match `${b.cond}` appears after `Match All`; directives already set in `Match All` will shadow it (first-match-wins)"
                ];
              }
            else if b.isAll then
              st // { seenAll = true; }
            else
              st
          )
          {
            seenAll = false;
            warns = [ ];
          }
          blocks
        ).warns;

      # 4. ChrootDirectory with non-internal sftp Subsystem.
      sftpSubsystems = filter (s: hasPrefix "sftp " s) (allOf global "Subsystem");
      hasExternalSftp = lib.any (s: !hasInfix "internal-sftp" s) sftpSubsystems;
      anyChroot =
        let
          gc = first global "ChrootDirectory";
          bc = lib.any (
            b:
            let
              c = first b.settings "ChrootDirectory";
            in
            c != null && toLower c != "none"
          ) blocks;
        in
        (gc != null && toLower gc != "none") || bc;

      # 5. Security hygiene warnings.
      rootLogin = first global "PermitRootLogin";
      passAuth = first global "PasswordAuthentication";
      emptyPass = first global "PermitEmptyPasswords";

      errors =
        map (p: "duplicate Port `${p}`") dupPorts
        ++ map (a: "duplicate ListenAddress `${a}`") dupListens
        ++ checkAuthCmd "" global
        ++ concatLists (imap0 (i: b: checkAuthCmd "Match #${toString (i + 1)} (${b.cond}): " b.settings) blocks);

      warnings =
        afterAllWarnings
        ++ optional (
          anyChroot && hasExternalSftp
        ) "ChrootDirectory is configured while `Subsystem sftp` does not use `internal-sftp`; chrooted SFTP sessions may fail"
        ++ optional (
          rootLogin != null && toLower rootLogin == "yes" && passAuth != null && toLower passAuth == "yes"
        ) "PermitRootLogin is `yes` with PasswordAuthentication enabled; consider `prohibit-password` or `no`"
        ++ optional (
          emptyPass != null && toLower emptyPass == "yes" && (passAuth == null || toLower passAuth == "yes")
        ) "PermitEmptyPasswords is enabled alongside password authentication";
    in
    {
      inherit errors warnings;
    };
in
{
  inherit checkMatchCondition checkWhole;
}
