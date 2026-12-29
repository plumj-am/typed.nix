# Public library for typed-sudoers.nix. See README.md for usage and examples.
{ lib }:
let
  str = import ./strings.nix { inherit lib; };
  schema = import ./schema.nix { inherit lib; };
  parsers = import ./parsers.nix { inherit lib schema str; };
  checks = import ./checks.nix { inherit lib schema str; };

  inherit (builtins)
    attrNames
    elem
    filter
    isAttrs
    isList
    isString
    substring
    stringLength
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    imap1
    optional
    optionals
    sort
    ;

  validTopFields = [
    "defaults"
    "aliases"
    "rules"
  ];

  validAliasKinds = [
    "users"
    "runas"
    "hosts"
    "commands"
  ];

  validRuleFields = [
    "comment"
    "users"
    "hosts"
    "runAs"
    "tags"
    "commands"
  ];

  validListOps = [
    "set"
    "add"
    "remove"
  ];

  isPlainAttrs = v: isAttrs v && !(v ? outPath);

  # Parse a scope string (`"@SERVERS"`, `":%wheel"`, `"!REBOOT"`, `">root"`)
  # or `{ host/user/cmnd/runas = "..."; }` into `{ kind, target }`.
  parseScope =
    raw:
    if raw == null then
      {
        scope = {
          kind = "global";
          target = "";
        };
        error = null;
      }
    else if isString raw then
      if raw == "" then
        {
          scope = null;
          error = "scope string must not be empty";
        }
      else if (str.singleLine raw).error != null then
        {
          scope = null;
          error = "scope ${(str.singleLine raw).error}";
        }
      else
        let
          sigil = substring 0 1 raw;
          target = substring 1 (stringLength raw - 1) raw;
          kind =
            if sigil == "@" then
              "host"
            else if sigil == ":" then
              "user"
            else if sigil == "!" then
              "cmnd"
            else if sigil == ">" then
              "runas"
            else
              null;
        in
        if kind == null then
          {
            scope = null;
            error = "invalid Defaults scope `${str.show raw}` (must start with `@`, `:`, `!`, or `>`)";
          }
        else if target == "" then
          {
            scope = null;
            error = "Defaults scope `${sigil}` is missing a target";
          }
        else
          {
            scope = {
              inherit kind target;
            };
            error = null;
          }
    else if isPlainAttrs raw then
      let
        ks = attrNames raw;
        validScopeKeys = [
          "host"
          "user"
          "cmnd"
          "runas"
        ];
      in
      if builtins.length ks != 1 then
        {
          scope = null;
          error = "Defaults scope attrset must have exactly one of: ${str.oneOf validScopeKeys}";
        }
      else
        let
          k = builtins.head ks;
          v = raw.${k};
        in
        if !elem k validScopeKeys then
          {
            scope = null;
            error = "unknown Defaults scope key `${k}` (expected one of: ${str.oneOf validScopeKeys})${str.didYouMean validScopeKeys k}";
          }
        else if !isString v || v == "" then
          {
            scope = null;
            error = "Defaults scope `${k}` target must be a non-empty string";
          }
        else if (str.singleLine v).error != null then
          {
            scope = null;
            error = "Defaults scope `${k}` ${(str.singleLine v).error}";
          }
        else
          {
            scope = {
              kind = k;
              target = v;
            };
            error = null;
          }
    else
      {
        scope = null;
        error = "Defaults scope must be a string (e.g. `@SERVERS`, `:%wheel`) or `{ host/user/cmnd/runas = ...; }` (got ${typeOf raw})";
      };

  # Expand a single `optionName = rawValue` pair within `scope` into
  # `{ entries, errors }`.
  checkDefaultPair =
    scope: name: rawValue:
    let
      scopePrefix =
        if scope.kind == "global" then
          "Defaults ${name}: "
        else
          "Defaults${schema.scopeSigils.${scope.kind}}${scope.target} ${name}: ";
    in
    if rawValue == null then
      {
        entries = [ ];
        errors = [ ];
      }
    else if isPlainAttrs rawValue then
      # List-operation attrset: `{ set?, add?, remove? }`.
      let
        ks = attrNames rawValue;
        badKeys = filter (k: !elem k validListOps) ks;
        badKeyErrs = map (
          k:
          "${scopePrefix}unknown operation `${k}` (expected one of: ${str.oneOf validListOps})${str.didYouMean validListOps k}"
        ) badKeys;
        opOrder = filter (k: rawValue ? ${k} && rawValue.${k} != null) validListOps;
        checkedOps = map (
          op:
          let
            res = parsers.checkDefault {
              inherit name op;
              value = rawValue.${op};
            };
          in
          {
            inherit op;
            inherit (res) error rendered;
          }
        ) opOrder;
        opErrs = concatMap (r: optional (r.error != null) "${scopePrefix}${r.error}") checkedOps;
        validEntries = concatMap (
          r:
          optional (r.error == null) {
            inherit scope name;
            inherit (r) op rendered;
          }
        ) checkedOps;
      in
      {
        entries = validEntries;
        errors = badKeyErrs ++ opErrs;
      }
    else
      let
        op = if rawValue == false then "negate" else "set";
        res = parsers.checkDefault {
          inherit name op;
          value = rawValue;
        };
      in
      if res.error != null then
        {
          entries = [ ];
          errors = [ "${scopePrefix}${res.error}" ];
        }
      else
        {
          entries = [
            {
              inherit scope name op;
              inherit (res) rendered;
            }
          ];
          errors = [ ];
        };

  # Check an attrset of Defaults options (global options + optional scoped blocks
  # keyed by `@host`, `:user`, `!cmnd`, `>runas`).
  checkDefaultsAttrs =
    scope: attrs:
    let
      isScopeKey =
        k:
        scope.kind == "global"
        && stringLength k >= 1
        && elem (substring 0 1 k) [
          "@"
          ":"
          "!"
          ">"
        ];
      # Emit global Defaults before scoped Defaults so scoped entries override
      # global settings under sudoers' last-match-wins semantics.
      sortedKeys = sort (
        a: b:
        let
          sa = isScopeKey a;
          sb = isScopeKey b;
        in
        if sa != sb then !sa else a < b
      ) (attrNames attrs);
      results = map (
        k:
        let
          v = attrs.${k};
        in
        if v == null then
          {
            entries = [ ];
            errors = [ ];
          }
        else if isScopeKey k then
          let
            sigil = substring 0 1 k;
            rest = substring 1 (stringLength k - 1) k;
          in
          if sigil == "!" && !isPlainAttrs v && schema.defaults ? ${rest} then
            {
              entries = [ ];
              errors = [
                "Defaults `${k}`: use `${rest} = false;` to negate a Defaults option (keys starting with `!` with an attribute set value define `Defaults!<cmnd>` scopes)"
              ];
            }
          else
            let
              sc = parseScope k;
            in
            if sc.error != null then
              {
                entries = [ ];
                errors = [ sc.error ];
              }
            else if !isPlainAttrs v then
              {
                entries = [ ];
                errors = [
                  "Defaults${k}: scoped Defaults must be an attribute set of options (got ${typeOf v})"
                ];
              }
            else
              checkDefaultsAttrs sc.scope v
        else
          checkDefaultPair scope k v
      ) sortedKeys;
    in
    {
      entries = concatMap (r: r.entries) results;
      errors = concatMap (r: r.errors) results;
    };

  # Check `defaults` (either an attrset or a list of attrsets / `{ scope?, settings/defaults }`).
  checkDefaults =
    rawDefaults:
    if rawDefaults == null then
      {
        entries = [ ];
        errors = [ ];
      }
    else if isPlainAttrs rawDefaults then
      checkDefaultsAttrs {
        kind = "global";
        target = "";
      } rawDefaults
    else if isList rawDefaults then
      let
        results = imap1 (
          idx: item:
          if !isPlainAttrs item then
            {
              entries = [ ];
              errors = [
                "defaults entry #${toString idx}: must be an attribute set (got ${typeOf item})"
              ];
            }
          else if item ? scope || item ? settings || item ? defaults then
            let
              sc = parseScope (item.scope or null);
              body = item.settings or (item.defaults or null);
              unknownKeys = filter (
                k:
                !elem k [
                  "scope"
                  "settings"
                  "defaults"
                ]
              ) (attrNames item);
              ukErrs = map (
                k: "defaults entry #${toString idx}: unknown field `${k}` (expected `scope`, `settings`)"
              ) unknownKeys;
            in
            if sc.error != null then
              {
                entries = [ ];
                errors = ukErrs ++ [ "defaults entry #${toString idx}: ${sc.error}" ];
              }
            else if !isPlainAttrs body then
              {
                entries = [ ];
                errors = ukErrs ++ [
                  "defaults entry #${toString idx}: `settings` must be an attribute set"
                ];
              }
            else
              let
                inner = checkDefaultsAttrs sc.scope body;
              in
              {
                inherit (inner) entries;
                errors = ukErrs ++ inner.errors;
              }
          else
            checkDefaultsAttrs {
              kind = "global";
              target = "";
            } item
        ) rawDefaults;
      in
      {
        entries = concatMap (r: r.entries) results;
        errors = concatMap (r: r.errors) results;
      }
    else
      {
        entries = [ ];
        errors = [ "`defaults` must be an attribute set or list (got ${typeOf rawDefaults})" ];
      };

  # Check `aliases = { users?, runas?, hosts?, commands? }`.
  checkAliases =
    rawAliases:
    if rawAliases == null then
      {
        aliases = {
          users = { };
          runas = { };
          hosts = { };
          commands = { };
        };
        errors = [ ];
      }
    else if !isPlainAttrs rawAliases then
      {
        aliases = {
          users = { };
          runas = { };
          hosts = { };
          commands = { };
        };
        errors = [ "`aliases` must be an attribute set (got ${typeOf rawAliases})" ];
      }
    else
      let
        unknownKinds = filter (k: !elem k validAliasKinds) (attrNames rawAliases);
        kindErrs = map (
          k:
          "unknown alias group `${k}` (expected one of: ${str.oneOf validAliasKinds})${str.didYouMean validAliasKinds k}"
        ) unknownKinds;

        kindLabels = {
          users = "User_Alias";
          runas = "Runas_Alias";
          hosts = "Host_Alias";
          commands = "Cmnd_Alias";
        };

        checkGroup =
          kind:
          let
            label = kindLabels.${kind};
            rawGroup = rawAliases.${kind} or { };
          in
          if rawGroup == null then
            {
              map = { };
              errors = [ ];
            }
          else if !isPlainAttrs rawGroup then
            {
              map = { };
              errors = [ "`aliases.${kind}` must be an attribute set (got ${typeOf rawGroup})" ];
            }
          else
            let
              names = sort (a: b: a < b) (attrNames rawGroup);
              checked = map (
                name:
                let
                  members = rawGroup.${name};
                  nameErrs =
                    optional ((str.singleLine name).error != null) ("${label} name ${(str.singleLine name).error}")
                    ++ optional (!str.isAliasName name) (
                      "invalid ${label} name `${str.show name}` (must match `[A-Z][A-Z0-9_]*`)"
                    )
                    ++ optional (elem name schema.reservedAliasNames) (
                      "${label} name `${name}` is a reserved sudoers keyword"
                    );
                  memberList =
                    if isString members then
                      [ members ]
                    else if isList members then
                      members
                    else
                      null;
                  memberErrs =
                    if memberList == null then
                      [ "${label} `${name}`: members must be a list of strings (got ${typeOf members})" ]
                    else if memberList == [ ] then
                      [ "${label} `${name}`: must contain at least one member" ]
                    else
                      concatMap (
                        m:
                        if !isString m then
                          [ "${label} `${name}`: member must be a string (got ${typeOf m})" ]
                        else if (str.singleLine m).error != null then
                          [ "${label} `${name}`: member ${(str.singleLine m).error}" ]
                        else if lib.trim m == "" then
                          [ "${label} `${name}`: member must not be empty" ]
                        else
                          [ ]
                      ) memberList;
                  errs = nameErrs ++ memberErrs;
                in
                {
                  inherit name;
                  members = if errs == [ ] then memberList else null;
                  errors = errs;
                }
              ) names;
              validMap = builtins.listToAttrs (
                concatMap (
                  r:
                  optional (r.members != null) {
                    inherit (r) name;
                    value = r.members;
                  }
                ) checked
              );
            in
            {
              map = validMap;
              errors = concatMap (r: r.errors) checked;
            };

        gUsers = checkGroup "users";
        gRunas = checkGroup "runas";
        gHosts = checkGroup "hosts";
        gCommands = checkGroup "commands";
      in
      {
        aliases = {
          users = gUsers.map;
          runas = gRunas.map;
          hosts = gHosts.map;
          commands = gCommands.map;
        };
        errors = kindErrs ++ gUsers.errors ++ gRunas.errors ++ gHosts.errors ++ gCommands.errors;
      };

  # Normalize a string or list of strings for rule fields (`users`, `hosts`, `commands`).
  checkStringListField =
    prefix: fieldName: raw:
    let
      items =
        if isString raw then
          [ raw ]
        else if isList raw then
          raw
        else
          null;
    in
    if items == null then
      {
        values = [ ];
        errors = [ "${prefix}`${fieldName}` must be a string or list of strings (got ${typeOf raw})" ];
      }
    else if items == [ ] then
      {
        values = [ ];
        errors = [ "${prefix}`${fieldName}` must not be empty" ];
      }
    else
      let
        errs = concatMap (
          s:
          if !isString s then
            [ "${prefix}`${fieldName}` entry must be a string (got ${typeOf s})" ]
          else if (str.singleLine s).error != null then
            [ "${prefix}`${fieldName}` entry ${(str.singleLine s).error}" ]
          else if lib.trim s == "" then
            [ "${prefix}`${fieldName}` must not contain empty strings" ]
          else
            [ ]
        ) items;
      in
      {
        values = if errs == [ ] then items else [ ];
        errors = errs;
      };

  # Parse `runAs` (null, string like `"ALL:ALL"` / `"root"` / `":wheel"`,
  # list of strings, or `{ users?, groups? }`).
  checkRunAs =
    prefix: raw:
    if raw == null then
      {
        runAs = null;
        errors = [ ];
      }
    else if isString raw then
      if (str.singleLine raw).error != null then
        {
          runAs = null;
          errors = [ "${prefix}`runAs` ${(str.singleLine raw).error}" ];
        }
      else if lib.trim raw == "" then
        {
          runAs = null;
          errors = [ "${prefix}`runAs` must not be empty" ];
        }
      else
        let
          parts = lib.splitString ":" raw;
        in
        if builtins.length parts > 2 then
          {
            runAs = null;
            errors = [ "${prefix}`runAs` `${str.show raw}` has too many `:` separators" ];
          }
        else if builtins.length parts == 1 then
          let
            u = filter (s: s != "") (map lib.trim (lib.splitString "," (builtins.elemAt parts 0)));
          in
          {
            runAs = {
              users = u;
              groups = [ ];
              rendered = raw;
            };
            errors = [ ];
          }
        else
          let
            uPart = lib.trim (builtins.elemAt parts 0);
            gPart = lib.trim (builtins.elemAt parts 1);
            u = filter (s: s != "") (map lib.trim (lib.splitString "," uPart));
            g = filter (s: s != "") (map lib.trim (lib.splitString "," gPart));
          in
          if u == [ ] && g == [ ] then
            {
              runAs = null;
              errors = [ "${prefix}`runAs` `${str.show raw}` specifies neither users nor groups" ];
            }
          else
            {
              runAs = {
                users = u;
                groups = g;
                rendered = raw;
              };
              errors = [ ];
            }
    else if isList raw then
      let
        res = checkStringListField prefix "runAs" raw;
      in
      {
        runAs =
          if res.errors == [ ] then
            {
              users = res.values;
              groups = [ ];
              rendered = concatStringsSep ", " res.values;
            }
          else
            null;
        inherit (res) errors;
      }
    else if isPlainAttrs raw then
      let
        unknownKeys = filter (
          k:
          !elem k [
            "users"
            "groups"
          ]
        ) (attrNames raw);
        ukErrs = map (
          k: "${prefix}`runAs`: unknown key `${k}` (expected `users` and/or `groups`)"
        ) unknownKeys;
        uRes =
          if (raw.users or null) == null then
            {
              values = [ ];
              errors = [ ];
            }
          else
            checkStringListField prefix "runAs.users" raw.users;
        gRes =
          if (raw.groups or null) == null then
            {
              values = [ ];
              errors = [ ];
            }
          else
            checkStringListField prefix "runAs.groups" raw.groups;
        emptyErr = optional (
          ukErrs == [ ]
          && uRes.errors == [ ]
          && gRes.errors == [ ]
          && uRes.values == [ ]
          && gRes.values == [ ]
        ) "${prefix}`runAs` must specify `users` and/or `groups`";
        errs = ukErrs ++ uRes.errors ++ gRes.errors ++ emptyErr;
        rendered =
          if gRes.values == [ ] then
            concatStringsSep ", " uRes.values
          else if uRes.values == [ ] then
            ":${concatStringsSep ", " gRes.values}"
          else
            "${concatStringsSep ", " uRes.values}:${concatStringsSep ", " gRes.values}";
      in
      {
        runAs =
          if errs == [ ] then
            {
              users = uRes.values;
              groups = gRes.values;
              inherit rendered;
            }
          else
            null;
        errors = errs;
      }
    else
      {
        runAs = null;
        errors = [
          "${prefix}`runAs` must be a string, list of strings, or `{ users?, groups? }` (got ${typeOf raw})"
        ];
      };

  # Check a single privilege rule.
  checkRule =
    idx: rawRule:
    let
      prefix = "rule #${toString idx}: ";
    in
    if !isPlainAttrs rawRule then
      {
        rule = null;
        errors = [ "${prefix}rule must be an attribute set (got ${typeOf rawRule})" ];
      }
    else
      let
        unknownFields = filter (k: !elem k validRuleFields) (attrNames rawRule);
        fieldErrs = map (
          f:
          "${prefix}unknown rule field `${f}` (allowed: ${str.oneOf validRuleFields})${str.didYouMean validRuleFields f}"
        ) unknownFields;

        rawComment = rawRule.comment or null;
        commentRes =
          if rawComment == null then
            {
              lines = [ ];
              errors = [ ];
            }
          else if isString rawComment then
            {
              lines = lib.splitString "\n" rawComment;
              errors = [ ];
            }
          else if isList rawComment && lib.all isString rawComment then
            {
              lines = concatMap (lib.splitString "\n") rawComment;
              errors = [ ];
            }
          else
            {
              lines = [ ];
              errors = [ "${prefix}`comment` must be a string, list of strings, or null" ];
            };

        uRes =
          if !(rawRule ? users) then
            {
              values = [ ];
              errors = [ "${prefix}missing required field `users`" ];
            }
          else
            checkStringListField prefix "users" rawRule.users;

        hRes = checkStringListField prefix "hosts" (rawRule.hosts or "ALL");

        rRes = checkRunAs prefix (rawRule.runAs or null);

        rawTags = rawRule.tags or [ ];
        tagList =
          if rawTags == null then
            [ ]
          else if isString rawTags then
            [ rawTags ]
          else if isList rawTags then
            rawTags
          else
            null;
        tagErrs =
          if tagList == null then
            [ "${prefix}`tags` must be a string or list of strings (got ${typeOf rawTags})" ]
          else
            concatMap (
              t:
              if !isString t then
                [ "${prefix}`tags` entry must be a string (got ${typeOf t})" ]
              else if !elem t schema.tags then
                [
                  "${prefix}unknown tag `${str.show t}` (allowed: ${str.oneOf schema.tags})${str.didYouMean schema.tags t}"
                ]
              else
                [ ]
            ) tagList;

        cRes =
          if !(rawRule ? commands) then
            {
              values = [ ];
              errors = [ "${prefix}missing required field `commands`" ];
            }
          else
            checkStringListField prefix "commands" rawRule.commands;

        errs =
          fieldErrs
          ++ commentRes.errors
          ++ uRes.errors
          ++ hRes.errors
          ++ rRes.errors
          ++ tagErrs
          ++ cRes.errors;
      in
      {
        rule =
          if errs == [ ] then
            {
              comment = commentRes.lines;
              users = uRes.values;
              hosts = hRes.values;
              inherit (rRes) runAs;
              tags = if tagList == null then [ ] else tagList;
              commands = cRes.values;
            }
          else
            null;
        errors = errs;
      };

  # Render aliases, defaults, and rules into sudoers syntax.
  renderAliasSection =
    label: aliasMap:
    let
      names = sort (a: b: a < b) (attrNames aliasMap);
    in
    concatMapStrings (name: "${label} ${name} = ${concatStringsSep ", " aliasMap.${name}}\n") names;

  renderDefault =
    d:
    let
      sigil = schema.scopeSigils.${d.scope.kind};
      target = d.scope.target;
    in
    "Defaults${sigil}${target} ${d.rendered}\n";

  renderRule =
    r:
    let
      commentText = concatMapStrings (line: if line == "" then "#\n" else "# ${line}\n") r.comment;
      usersStr = concatStringsSep ", " r.users;
      hostsStr = concatStringsSep ", " r.hosts;
      runAsStr = if r.runAs == null then "" else "(${r.runAs.rendered}) ";
      tagsStr = concatMapStrings (t: "${t}: ") r.tags;
      cmdsStr = concatStringsSep ", " r.commands;
    in
    "${commentText}${usersStr} ${hostsStr} = ${runAsStr}${tagsStr}${cmdsStr}\n";

  renderAll =
    {
      aliases,
      defaults,
      rules,
    }:
    let
      aliasText =
        renderAliasSection "User_Alias" aliases.users
        + renderAliasSection "Runas_Alias" aliases.runas
        + renderAliasSection "Host_Alias" aliases.hosts
        + renderAliasSection "Cmnd_Alias" aliases.commands;
      defaultsText = concatMapStrings renderDefault defaults;
      rulesText = concatMapStrings renderRule rules;
      sections = filter (s: s != "") [
        aliasText
        defaultsText
        rulesText
      ];
    in
    concatStringsSep "\n" sections;

  checkConfig' =
    rawConfig:
    if !isPlainAttrs rawConfig then
      {
        problems = [
          {
            scope = "config";
            message = "sudoers config must be an attribute set (got ${typeOf rawConfig})";
          }
        ];
        errors = [ "sudoers config must be an attribute set (got ${typeOf rawConfig})" ];
        warnings = [ ];
        text = "";
      }
    else
      let
        unknownTop = filter (k: !elem k validTopFields) (attrNames rawConfig);
        topProblems = map (k: {
          scope = "config";
          message = "unknown top-level field `${k}` (allowed: ${str.oneOf validTopFields})${str.didYouMean validTopFields k}";
        }) unknownTop;

        aliasRes = checkAliases (rawConfig.aliases or null);
        aliasProblems = map (m: {
          scope = "aliases";
          message = m;
        }) aliasRes.errors;

        defaultsRes = checkDefaults (rawConfig.defaults or null);
        defaultsProblems = map (m: {
          scope = "defaults";
          message = m;
        }) defaultsRes.errors;

        rawRules = rawConfig.rules or [ ];
        rulesRes =
          if rawRules == null then
            {
              rules = [ ];
              errors = [ ];
            }
          else if !isList rawRules then
            {
              rules = [ ];
              errors = [ "`rules` must be a list (got ${typeOf rawRules})" ];
            }
          else
            let
              checked = imap1 checkRule rawRules;
            in
            {
              rules = filter (r: r != null) (map (c: c.rule) checked);
              errors = concatMap (c: c.errors) checked;
            };
        ruleProblems = map (m: {
          scope = "rules";
          message = m;
        }) rulesRes.errors;

        localProblems = topProblems ++ aliasProblems ++ defaultsProblems ++ ruleProblems;

        wholeRes = checks.checkWhole {
          inherit (aliasRes) aliases;
          defaults = defaultsRes.entries;
          inherit (rulesRes) rules;
        };
        wholeProblems = map (m: {
          scope = "whole";
          message = m;
        }) wholeRes.errors;

        problems = localProblems ++ optionals (localProblems == [ ]) wholeProblems;
        errors = map (p: p.message) problems;
        warnings = optionals (localProblems == [ ]) wholeRes.warnings;
        text =
          if errors == [ ] then
            renderAll {
              inherit (aliasRes) aliases;
              defaults = defaultsRes.entries;
              inherit (rulesRes) rules;
            }
          else
            "";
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
    "typed-sudoers.nix: invalid sudoers configuration:\n" + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawConfig:
    let
      r = checkConfig' rawConfig;
      warned = lib.foldr (w: lib.warn "typed-sudoers.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        config = rawConfig;
        inherit (r) text warnings;
      } r.warnings;

  sudoersModule = import ./modules.nix {
    inherit checkConfig';
    sudoersLib = public;
  };

  evalConfig =
    {
      modules,
      specialArgs ? { },
    }:
    let
      eval = lib.evalModules {
        inherit specialArgs;
        modules = [ sudoersModule ] ++ modules;
      };
    in
    {
      inherit (eval) config options;
      inherit (eval.config.result) text warnings;
    };

  public = {
    inherit
      mkConfig
      evalConfig
      ;

    # Validate config without throwing: { problems, errors, warnings, text }.
    checkConfig = checkConfig';

    # Schema metadata for introspection.
    schema = {
      inherit (schema)
        version
        scopes
        tags
        enums
        defaults
        ;
    };

    # NixOS/Darwin-style submodule declaring `defaults`, `aliases`, `rules`, `assertions`, `warnings`.
    module = sudoersModule;

    # Build a derivation containing the validated sudoers file, verified at
    # build time with `visudo --check --strict --file`.
    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        sudo ? pkgs.sudo,
        verify ? true,
        name ? "sudoers",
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
          sudo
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
        ;
      buildFile = import ./build.nix { inherit lib; };
    };
  };
in
public
