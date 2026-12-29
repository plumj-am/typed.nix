# Module system for typed-nginx.nix: declares `main`, `events`, `http`,
# `upstreams`, `virtualHosts`, `servers`, `stream`, `assertions`, and
# `warnings`, tracks file locations via `definitionsWithLocations`, and
# produces one consolidated error report.
{
  checkConfig',
  version,
  nginxLib,
}:
{
  lib,
  config,
  options,
  ...
}:
let
  inherit (lib)
    filter
    foldl'
    isAttrs
    mkOption
    types
    unique
    ;

  shared = import ../../lib/modules.nix { inherit lib; };
  inherit (shared) filesFor;

  isPlainAttrs = v: isAttrs v && !(v ? outPath);

  directiveValueType = lib.mkOptionType {
    name = "nginxDirectiveValue";
    description = "nginx directive value (bool, int, string, path, list, or key-value attrset)";
    check =
      v:
      v == null
      || lib.isBool v
      || lib.isInt v
      || lib.isString v
      || lib.isPath v
      || (isAttrs v && v ? outPath)
      || lib.isList v
      || isPlainAttrs v;
    merge =
      loc: defs:
      let
        vals = map (d: d.value) defs;
      in
      if lib.all lib.isList vals then
        unique (lib.concatLists vals)
      else if lib.all isPlainAttrs vals then
        foldl' (acc: x: acc // x) { } vals
      else
        lib.mergeEqualOption loc defs;
  };

  directivesType = types.attrsOf directiveValueType;

  upstreamType = types.submodule {
    options = {
      servers = mkOption {
        type = types.oneOf [
          (types.listOf types.str)
          (types.attrsOf (
            types.attrsOf (
              types.oneOf [
                types.bool
                types.int
                types.str
              ]
            )
          ))
        ];
        default = [ ];
        example = [
          "127.0.0.1:8080 weight=5"
          "127.0.0.1:8081 backup"
        ];
        description = ''
          Upstream server entries, either as a list of `server` directive
          strings or as an attrset matching `services.nginx.upstreams.<name>.servers`.
        '';
      };

      directives = mkOption {
        type = directivesType;
        default = { };
        example = {
          least_conn = true;
          keepalive = 16;
        };
        description = "Additional directives inside this `upstream` block.";
      };
    };
  };

  virtualHostType = types.submodule {
    options = {
      directives = mkOption {
        type = directivesType;
        default = { };
        example = {
          client_max_body_size = "50m";
          add_header = [ "X-Frame-Options DENY always" ];
        };
        description = "Validated `server`-context directives for this virtual host.";
      };

      locations = mkOption {
        type = types.attrsOf directivesType;
        default = { };
        example = {
          "/" = {
            proxy_pass = "http://backend";
            proxy_http_version = "1.1";
          };
        };
        description = "Validated `location`-context directives keyed by location path.";
      };
    };
  };

  streamServerType = types.submodule {
    options = {
      directives = mkOption {
        type = directivesType;
        default = { };
        example = {
          listen = "5432";
          proxy_pass = "pg_backend";
          proxy_timeout = "30s";
        };
        description = "Validated `stream_server`-context directives.";
      };
    };
  };

  streamType = types.submodule {
    options = {
      directives = mkOption {
        type = directivesType;
        default = { };
        description = "Validated `stream`-context directives.";
      };

      upstreams = mkOption {
        type = types.attrsOf upstreamType;
        default = { };
        description = "Stream `upstream` blocks.";
      };

      servers = mkOption {
        type = types.listOf (
          types.oneOf [
            streamServerType
            directivesType
          ]
        );
        default = [ ];
        description = "Stream `server` blocks.";
      };
    };
  };

  # Combine `virtualHosts` (attrset) and `servers` (list) for unified checking.
  allServers =
    (lib.mapAttrsToList (
      name: vh:
      vh.directives
      // {
        _label = "virtualHost `${name}`";
        _vhostName = name;
        locations = vh.locations;
      }
    ) config.virtualHosts)
    ++ config.servers;

  checked = checkConfig' {
    inherit (config)
      main
      events
      http
      upstreams
      stream
      ;
    servers = allServers;
  };

  attachFiles =
    p:
    let
      files =
        if p.scope == "main" then
          filesFor options.main p.path
        else if p.scope == "events" then
          filesFor options.events p.path
        else if p.scope == "http" then
          filesFor options.http p.path
        else if p.scope == "upstreams" then
          filesFor options.upstreams p.path
        else if p.scope == "virtualHosts" then
          filesFor options.virtualHosts p.path
        else if p.scope == "servers" then
          filesFor options.servers [ ]
        else if p.scope == "stream" then
          filesFor options.stream p.path
        else
          [ ];
    in
    p // { inherit files; };

  errors = map attachFiles checked.problems;
  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report = shared.formatReport errors failedAssertions;
in
{
  options = {
    main = mkOption {
      type = directivesType;
      default = { };
      description = "Top-level `main`-context nginx directives.";
    };

    events = mkOption {
      type = directivesType;
      default = { };
      description = "Directives inside the `events { ... }` block.";
    };

    http = mkOption {
      type = directivesType;
      default = { };
      description = "Directives inside the `http { ... }` block.";
    };

    upstreams = mkOption {
      type = types.attrsOf upstreamType;
      default = { };
      description = "HTTP `upstream` blocks.";
    };

    virtualHosts = mkOption {
      type = types.attrsOf virtualHostType;
      default = { };
      description = "Named HTTP virtual hosts with validated server and location directives.";
    };

    servers = mkOption {
      type = types.listOf types.anything;
      default = [ ];
      description = "Ordered list of HTTP `server` blocks (for standalone `nginx.conf` generation).";
    };

    stream = mkOption {
      type = streamType;
      default = { };
      description = "Configuration for the `stream { ... }` block.";
    };

    assertions = shared.assertionsOption;
    warnings = shared.warningsOption;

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
      description = "The validated nginx configuration and rendered fragments.";
    };
  };

  config = {
    _module.args.nginx = nginxLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-nginx.nix: invalid nginx.conf (checked against nginx ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-nginx.nix: ${w}") {
          inherit (config)
            main
            events
            http
            upstreams
            virtualHosts
            servers
            stream
            ;
          inherit (checked)
            text
            httpDirectivesText
            streamInnerText
            upstreamFragments
            vhostFragments
            ;
          inherit warnings;
        } warnings;
  };
}
