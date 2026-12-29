# NixOS integration: `postgresql.conf` settings and `pg_hba.conf` rules
# declared under `typed.postgres` are validated at eval time against the version
# of `config.services.postgresql.package`, then wired into
# `services.postgresql.settings` and `services.postgresql.authentication`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  postgresLib = (import ../lib { inherit lib; }).forPostgres config.services.postgresql.package;
  cfg = config.typed.postgres;
  hasSettings = cfg.settings != { };
  hasHba = cfg.hba != [ ];
  hasConfig = hasSettings || hasHba || cfg.assertions != [ ] || cfg.warnings != [ ];
in
{
  options.typed.postgres = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        postgresLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      PostgreSQL `postgresql.conf` settings and `pg_hba.conf` rules, validated
      at evaluation time against `services.postgresql.package`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` so eval-time validation errors and
    # assertions fire before building the system configuration.
    # Priority 90 overrides NixOS's un-defaulted `listen_addresses` /
    # `log_destination` (priority 100) while still yielding to `mkForce` (50).
    services.postgresql.settings = lib.mkIf hasSettings (
      lib.mapAttrs (_: lib.mkOverride 90) cfg.result.nixosSettings
    );
    # Priority 500 replaces NixOS's default `authentication` rules when `hba`
    # is declared under `typed.postgres`.
    services.postgresql.authentication = lib.mkIf (cfg.result.hbaText != "") (
      lib.mkOverride 500 cfg.result.hbaText
    );
  };
}
