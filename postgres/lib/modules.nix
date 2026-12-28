# Module system for postgres.nix: declares `settings`, `hba`, `assertions`,
# and `warnings`, tracks file locations via `definitionsWithLocations`, and
# produces one consolidated error report.
{
  checkConfig',
  version,
  postgresLib,
}:
{
  lib,
  config,
  options,
  ...
}:
let
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    filter
    foldl'
    isAttrs
    mkOption
    optional
    optionals
    types
    unique
    ;

  dischargeProperties =
    v:
    let
      t = v._type or null;
    in
    if !isAttrs v then
      [ v ]
    else if t == "merge" then
      concatMap dischargeProperties v.contents
    else if t == "if" then
      optionals v.condition (dischargeProperties v.content)
    else if t == "order" then
      dischargeProperties v.content
    else
      [ v ];

  # Collect the files that defined a value at `path` within `option`.
  filesFor =
    option: path:
    let
      discharge =
        defs:
        lib.filterOverrides (
          concatMap (
            d:
            map (value: {
              inherit (d) file;
              inherit value;
            }) (dischargeProperties d.value)
          ) defs
        );
      descend =
        defs: name:
        concatMap (
          d:
          optional (isAttrs d.value && d.value ? ${name}) {
            inherit (d) file;
            value = d.value.${name};
          }
        ) (discharge defs);
    in
    filter (f: f != (lib.modules.unknownModule or "<unknown-file>")) (
      unique (
        map (d: toString d.file) (discharge (foldl' descend option.definitionsWithLocations path))
      )
    );

  checked = checkConfig' {
    inherit (config) settings hba;
  };

  attachFiles =
    p:
    let
      files =
        if p.scope == "settings" then
          filesFor options.settings p.path
        else if p.scope == "hba" then
          filesFor options.hba [ ]
        else
          [ ];
    in
    p // { inherit files; };

  errors = map attachFiles checked.problems;
  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report =
    concatMapStrings (
      e:
      "  - ${e.message}\n"
      + lib.optionalString (e.files != [ ]) "    set in ${concatStringsSep ", " e.files}\n"
    ) errors
    + lib.optionalString (failedAssertions != [ ]) (
      "\nfailed assertions:\n" + concatMapStrings (m: "  - ${m}\n") failedAssertions
    );

  settingValueType = lib.mkOptionType {
    name = "postgresSettingValue";
    description = "postgresql.conf parameter value (bool, int, float, string, path, or list of strings)";
    check =
      v:
      v == null
      || lib.isBool v
      || lib.isInt v
      || lib.isFloat v
      || lib.isString v
      || lib.isPath v
      || (isAttrs v && v ? outPath)
      || lib.isList v;
    merge =
      loc: defs:
      let
        vals = map (d: d.value) defs;
      in
      if lib.all lib.isList vals then
        unique (lib.concatLists vals)
      else
        lib.mergeEqualOption loc defs;
  };

  hbaRuleType = types.submodule {
    options = {
      type = mkOption {
        type = types.str;
        example = "hostssl";
        description = "Connection type: `local`, `host`, `hostssl`, `hostnossl`, `hostgssenc`, or `hostnogssenc`.";
      };

      database = mkOption {
        type = types.oneOf [
          types.str
          (types.listOf types.str)
        ];
        example = "all";
        description = "Database name(s), `all`, `sameuser`, `samerole`, or `replication`.";
      };

      user = mkOption {
        type = types.oneOf [
          types.str
          (types.listOf types.str)
        ];
        example = "all";
        description = "User/role name(s) or `all`.";
      };

      address = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "127.0.0.1/32";
        description = "Client address (CIDR, IP, hostname, `all`, `samehost`, `samenet`). Omit for `local` rules.";
      };

      method = mkOption {
        type = types.str;
        example = "scram-sha-256";
        description = "Authentication method (e.g. `scram-sha-256`, `peer`, `reject`, `cert`).";
      };

      options = mkOption {
        type = types.attrsOf (
          types.oneOf [
            types.str
            types.int
            types.bool
          ]
        );
        default = { };
        example = {
          clientcert = "verify-full";
        };
        description = "Optional authentication method options rendered as `key=value`.";
      };
    };
  };
in
{
  options = {
    settings = mkOption {
      type = types.attrsOf settingValueType;
      default = { };
      example = {
        shared_buffers = "256MB";
        max_connections = 100;
        listen_addresses = "localhost";
      };
      description = ''
        `postgresql.conf` parameters, validated at evaluation time against the
        target PostgreSQL schema.
      '';
    };

    hba = mkOption {
      type = types.listOf hbaRuleType;
      default = [ ];
      example = [
        {
          type = "local";
          database = "all";
          user = "all";
          method = "peer";
        }
        {
          type = "host";
          database = "all";
          user = "all";
          address = "127.0.0.1/32";
          method = "scram-sha-256";
        }
      ];
      description = ''
        Ordered list of `pg_hba.conf` authentication rules.
      '';
    };

    assertions = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            assertion = mkOption { type = types.bool; };
            message = mkOption { type = types.str; };
          };
        }
      );
      default = [ ];
      description = "Conditions that must hold, each with the message to fail with if it doesn't.";
    };

    warnings = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Messages to emit during evaluation.";
    };

    problems = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "What `result` reports: { errors, assertions, warnings }.";
    };

    result = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "The validated PostgreSQL configuration: { text, confText, hbaText, settings, hba, nixosSettings }.";
    };
  };

  config = {
    _module.args.postgres = postgresLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "postgres.nix: invalid PostgreSQL configuration (checked against PostgreSQL ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "postgres.nix: ${w}") {
          inherit (config) settings hba;
          inherit (checked)
            text
            confText
            hbaText
            nixosSettings
            ;
          inherit warnings;
        } warnings;
  };
}
