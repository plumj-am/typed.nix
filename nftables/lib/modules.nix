# Module system for typed-nftables.nix: declares `flushRuleset`, `tables`,
# `assertions`, and `warnings`, tracks file locations via
# `definitionsWithLocations`, and produces one consolidated error report.
{
  checkConfig',
  nftablesLib,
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
    mkOption
    types
    ;

  shared = import ../../lib/modules.nix { inherit lib; };

  checked = checkConfig' {
    inherit (config) flushRuleset tables;
  };

  errors = map (
    p:
    p
    // {
      files =
        if p.scope == "table" && p.table != null then
          shared.filesFor options.tables [ p.table ]
        else
          shared.filesFor options.tables [ ];
    }
  ) checked.problems;

  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report = shared.formatReport errors failedAssertions;

  rawAttrsType = lib.mkOptionType {
    name = "nftablesTable";
    description = "nftables table definition";
    check = lib.isAttrs;
    merge = lib.mergeOneOption;
  };
in
{
  options = {
    flushRuleset = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether to emit `flush ruleset` before loading the configured tables
        (and forward to `networking.nftables.flushRuleset` on NixOS).
      '';
    };

    tables = mkOption {
      type = types.attrsOf rawAttrsType;
      default = { };
      example = {
        filter = {
          family = "inet";
          sets.allowed_tcp_ports = {
            type = "inet_service";
            elements = [
              22
              80
              443
            ];
          };
          chains.input = {
            type = "filter";
            hook = "input";
            priority = "filter";
            policy = "drop";
            rules = [
              "iifname \"lo\" accept"
              "ct state established,related accept"
              "tcp dport @allowed_tcp_ports accept"
            ];
          };
        };
      };
      description = ''
        Structured nftables tables keyed by table name. Each table specifies
        `family`, and optional `sets`, `maps`, `chains`, and `comment`.
      '';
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
      description = "The validated nftables configuration: { flushRuleset, tables, text, tablesText, nixosTables, warnings }.";
    };
  };

  config = {
    _module.args.nftables = nftablesLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-nftables.nix: invalid nftables configuration:\n${report}"
      else
        lib.foldr (w: lib.warn "typed-nftables.nix: ${w}") {
          inherit (config) flushRuleset tables;
          inherit (checked) text tablesText;
          nixosTables = checked.tables;
          inherit warnings;
        } warnings;
  };
}
