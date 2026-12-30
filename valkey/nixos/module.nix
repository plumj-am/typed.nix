# NixOS integration: `valkey.conf` / `redis.conf` settings declared under
# `typed.valkey.servers.<name>` are validated at eval time, then wired into
# `services.redis.servers.<name>.settings`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  valkeyLib = import ../lib { inherit lib; };
  servers = config.typed.valkey.servers;

  hasServerConfig = cfg: cfg.settings != { } || cfg.assertions != [ ] || cfg.warnings != [ ];

  activeServers = lib.filterAttrs (_: hasServerConfig) servers;
in
{
  options.typed.valkey.servers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submoduleWith {
        modules = [
          valkeyLib.module
          { _module.args.pkgs = pkgs; }
        ];
      }
    );
    default = { };
    example = {
      "" = {
        settings = {
          maxmemory = "256mb";
          maxmemory-policy = "allkeys-lru";
          appendonly = true;
          appendfsync = "everysec";
        };
      };
    };
    description = ''
      Per-instance Valkey / Redis configuration, validated at evaluation time
      and forwarded to `services.redis.servers.<name>.settings`.
    '';
  };

  config = lib.mkIf (activeServers != { }) {
    services.redis.servers = lib.mapAttrs (
      _: cfg:
      let
        res = cfg.result;
      in
      {
        # Force evaluation of `cfg.result` so eval-time validation errors,
        # assertions, and warnings always fire before building the system.
        # Priority 90 overrides NixOS's un-defaulted `services.redis.servers.<name>.settings`
        # entries (priority 100) while still yielding to `mkForce` (50).
        settings = lib.seq res (
          lib.mapAttrs (_: lib.mkOverride 90) (
            res.nixosSettings
            # NixOS's `services.redis` always emits `slowlog-max-len` and
            # `slowlog-log-slower-than` (which sort alphabetically AFTER
            # Valkey's canonical `commandlog-*` names and would otherwise
            # clobber them in the rendered `redis.conf`).
            // lib.optionalAttrs (res.nixosSettings ? commandlog-slow-execution-max-len) {
              slowlog-max-len = res.nixosSettings.commandlog-slow-execution-max-len;
            }
            // lib.optionalAttrs (res.nixosSettings ? commandlog-execution-slower-than) {
              slowlog-log-slower-than = res.nixosSettings.commandlog-execution-slower-than;
            }
          )
        );
      }
      // lib.optionalAttrs (res.nixosSettings ? appendonly) {
        # NixOS's `services.redis` sets `settings.appendOnly` (camelCase) from
        # `config.appendOnly`; mirror it so there is no conflicting duplicate.
        appendOnly = lib.mkOverride 90 res.nixosSettings.appendonly;
      }
    ) activeServers;
  };
}
