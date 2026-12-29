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
    services.postgresql.settings = lib.mkIf hasSettings cfg.result.nixosSettings;
    services.postgresql.authentication = lib.mkIf (cfg.result.hbaText != "") cfg.result.hbaText;
  };
}
