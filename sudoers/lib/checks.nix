# Whole-config cross-checks and warnings for typed-sudoers.nix.
{
  lib,
  schema,
  str,
}:
let
  inherit (builtins)
    attrNames
    elem
    filter
    foldl'
    length
    ;
  inherit (lib)
    concatMap
    hasInfix
    hasPrefix
    imap1
    optional
    removePrefix
    ;

  # Strip leading negation `!` and return the token if it looks like a sudoers
  # alias reference (`[A-Z][A-Z0-9_]*`, excluding `ALL`).
  aliasRefOf =
    token:
    let
      bare = removePrefix "!" (lib.trim token);
    in
    if bare != "ALL" && str.isAliasName bare then bare else null;

  # For commands, only treat a standalone token (no spaces, no `/`) as a
  # Cmnd_Alias reference.
  cmndAliasRefOf =
    cmd:
    let
      bare = removePrefix "!" (lib.trim cmd);
    in
    if bare != "ALL" && !hasInfix " " bare && !hasInfix "/" bare && str.isAliasName bare then
      bare
    else
      null;

  # Detect cycles in an alias map `{ NAME = [ members... ]; }` using DFS.
  detectAliasCycles =
    kindLabel: refFn: aliasMap:
    let
      names = attrNames aliasMap;
      visit =
        path: current:
        let
          members = aliasMap.${current} or [ ];
          refs = filter (r: r != null && aliasMap ? ${r}) (map refFn members);
        in
        concatMap (
          next:
          if elem next path then
            [ "${kindLabel} `${current}` has a circular reference to `${next}`" ]
          else
            visit (path ++ [ next ]) next
        ) refs;
    in
    lib.unique (concatMap (n: visit [ n ] n) names);

  # Check whether a command list grants `ALL` directly or transitively through
  # `Cmnd_Alias` definitions.
  grantsAllCommand =
    cmndAliases: cmds:
    let
      go =
        visited: items:
        lib.any (
          item:
          let
            t = lib.trim item;
          in
          if t == "ALL" then
            true
          else if hasPrefix "!" t then
            false
          else
            let
              ref = cmndAliasRefOf t;
            in
            if ref != null && cmndAliases ? ${ref} && !elem ref visited then
              go (visited ++ [ ref ]) cmndAliases.${ref}
            else
              false
        ) items;
    in
    go [ ] cmds;

  # Check whether a rule's tags effectively enable NOPASSWD.
  isNoPasswd =
    tags:
    foldl' (
      acc: t:
      if t == "NOPASSWD" then
        true
      else if t == "PASSWD" then
        false
      else
        acc
    ) false tags;

  checkWhole =
    {
      aliases,
      defaults,
      rules,
    }:
    let
      userAliasNames = attrNames aliases.users;
      runasAliasNames = attrNames aliases.runas;
      hostAliasNames = attrNames aliases.hosts;
      cmndAliasNames = attrNames aliases.commands;

      # 1. Alias-to-alias undefined references and cycles.
      checkAliasRefs =
        kindLabel: refFn: aliasMap:
        let
          defined = attrNames aliasMap;
        in
        concatMap (
          name:
          concatMap (
            member:
            let
              ref = refFn member;
            in
            optional (ref != null && !(aliasMap ? ${ref})) (
              "${kindLabel} `${name}` references undefined ${kindLabel} `${ref}`${str.didYouMean defined ref}"
            )
          ) aliasMap.${name}
        ) defined;

      aliasRefErrors =
        checkAliasRefs "User_Alias" aliasRefOf aliases.users
        ++ checkAliasRefs "Runas_Alias" aliasRefOf aliases.runas
        ++ checkAliasRefs "Host_Alias" aliasRefOf aliases.hosts
        ++ checkAliasRefs "Cmnd_Alias" cmndAliasRefOf aliases.commands
        ++ detectAliasCycles "User_Alias" aliasRefOf aliases.users
        ++ detectAliasCycles "Runas_Alias" aliasRefOf aliases.runas
        ++ detectAliasCycles "Host_Alias" aliasRefOf aliases.hosts
        ++ detectAliasCycles "Cmnd_Alias" cmndAliasRefOf aliases.commands;

      # 2. Rule alias references (errors, matching `visudo --strict`).
      ruleRefErrors = concatMap (
        { idx, rule }:
        let
          p = "rule #${toString idx}: ";
          uErrs = concatMap (
            u:
            let
              ref = aliasRefOf u;
            in
            optional (ref != null && !(aliases.users ? ${ref})) (
              "${p}references undefined User_Alias `${ref}`${str.didYouMean userAliasNames ref}"
            )
          ) rule.users;
          hErrs = concatMap (
            h:
            let
              ref = aliasRefOf h;
            in
            optional (ref != null && !(aliases.hosts ? ${ref})) (
              "${p}references undefined Host_Alias `${ref}`${str.didYouMean hostAliasNames ref}"
            )
          ) rule.hosts;
          rUsers = if rule.runAs == null then [ ] else rule.runAs.users;
          rGroups = if rule.runAs == null then [ ] else rule.runAs.groups;
          ruErrs = concatMap (
            r:
            let
              ref = aliasRefOf r;
            in
            optional (ref != null && !(aliases.runas ? ${ref})) (
              "${p}references undefined Runas_Alias `${ref}`${str.didYouMean runasAliasNames ref}"
            )
          ) (rUsers ++ rGroups);
          cErrs = concatMap (
            c:
            let
              ref = cmndAliasRefOf c;
            in
            optional (ref != null && !(aliases.commands ? ${ref})) (
              "${p}references undefined Cmnd_Alias `${ref}`${str.didYouMean cmndAliasNames ref}"
            )
          ) rule.commands;
        in
        uErrs ++ hErrs ++ ruErrs ++ cErrs
      ) (imap1 (idx: rule: { inherit idx rule; }) rules);

      # 3. Scoped Defaults alias reference warnings (visudo accepts uppercase
      # host/user names in scoped Defaults, so warn rather than error).
      scopedDefaultWarnings = concatMap (
        d:
        if d.scope.kind == "global" then
          [ ]
        else
          let
            ref = if d.scope.kind == "cmnd" then cmndAliasRefOf d.scope.target else aliasRefOf d.scope.target;
            info =
              if d.scope.kind == "host" then
                {
                  label = "Host_Alias";
                  map = aliases.hosts;
                  names = hostAliasNames;
                }
              else if d.scope.kind == "user" then
                {
                  label = "User_Alias";
                  map = aliases.users;
                  names = userAliasNames;
                }
              else if d.scope.kind == "cmnd" then
                {
                  label = "Cmnd_Alias";
                  map = aliases.commands;
                  names = cmndAliasNames;
                }
              else
                {
                  label = "Runas_Alias";
                  map = aliases.runas;
                  names = runasAliasNames;
                };
          in
          optional (ref != null && !(info.map ? ${ref})) (
            "Defaults${
              schema.scopeSigils.${d.scope.kind}
            }${d.scope.target}: references undefined ${info.label} `${ref}`${str.didYouMean info.names ref}"
          )
      ) defaults;

      # 4. NOPASSWD: ALL warnings.
      noPasswdAllWarnings = concatMap (
        { idx, rule }:
        optional (isNoPasswd rule.tags && grantsAllCommand aliases.commands rule.commands) (
          "rule #${toString idx}: grants NOPASSWD: ALL (passwordless unrestricted command execution)"
        )
      ) (imap1 (idx: rule: { inherit idx rule; }) rules);

      # 5. Duplicate / conflicting Defaults warnings within the same scope.
      defaultsDupState =
        foldl'
          (
            acc: d:
            let
              scopeKey = "${d.scope.kind}:${d.scope.target}";
              scopeDesc =
                if d.scope.kind == "global" then
                  "global Defaults"
                else
                  "Defaults${schema.scopeSigils.${d.scope.kind}}${d.scope.target}";
              entryKey = "${scopeKey}|${d.name}";
              prev = acc.seen.${entryKey} or null;
              isAssign = d.op == "set" || d.op == "negate";
            in
            if prev == null then
              {
                seen = acc.seen // {
                  ${entryKey} = {
                    inherit (d) op rendered;
                  };
                };
                inherit (acc) warnings;
              }
            else if isAssign && (prev.op == "set" || prev.op == "negate") then
              let
                kind = if prev.rendered == d.rendered then "duplicate" else "conflicting";
              in
              {
                seen = acc.seen // {
                  ${entryKey} = {
                    inherit (d) op rendered;
                  };
                };
                warnings = acc.warnings ++ [
                  "${kind} Defaults option `${d.name}` in ${scopeDesc} (`${prev.rendered}` vs `${d.rendered}`)"
                ];
              }
            else if d.op == "negate" && (prev.op == "add" || prev.op == "remove") then
              {
                seen = acc.seen // {
                  ${entryKey} = {
                    inherit (d) op rendered;
                  };
                };
                warnings = acc.warnings ++ [
                  "conflicting Defaults option `${d.name}` in ${scopeDesc} (`${prev.rendered}` cleared by `${d.rendered}`)"
                ];
              }
            else
              acc
          )
          {
            seen = { };
            warnings = [ ];
          }
          defaults;
    in
    {
      errors = aliasRefErrors ++ ruleRefErrors;
      warnings = scopedDefaultWarnings ++ noPasswdAllWarnings ++ defaultsDupState.warnings;
    };
in
{
  inherit checkWhole;
}
