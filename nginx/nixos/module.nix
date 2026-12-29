# NixOS integration: `nginx` directives declared under `typed.nginx` are
# validated at eval time against `config.services.nginx.package`, then
# forwarded to `services.nginx.{appendHttpConfig,upstreams,virtualHosts,streamConfig,eventsConfig}`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  nginxLib = (import ../lib { inherit lib; }).forNginx config.services.nginx.package;
  cfg = config.typed.nginx;

  hasStream =
    cfg.stream.directives != { } || cfg.stream.upstreams != { } || cfg.stream.servers != [ ];
  hasConfig =
    cfg.main != { }
    || cfg.events != { }
    || cfg.http != { }
    || cfg.upstreams != { }
    || cfg.virtualHosts != { }
    || hasStream
    || cfg.assertions != [ ]
    || cfg.warnings != [ ];
  # Directives that NixOS's `services.nginx` emits unconditionally in
  # `nginx.conf` must be routed to their dedicated NixOS options rather than
  # appended to `appendHttpConfig` / `appendConfig` (which would cause
  # duplicate directive errors in `nginx -t`).
  managedHttpNames = [
    "client_max_body_size"
    "server_tokens"
    "ssl_protocols"
    "ssl_ciphers"
  ];
  managedMainNames = [
    "worker_processes"
    "error_log"
  ];

  extraHttpDirs = builtins.removeAttrs cfg.http managedHttpNames;
  extraMainDirs = builtins.removeAttrs cfg.main managedMainNames;

  extraHttpText =
    if extraHttpDirs == { } then
      ""
    else
      nginxLib.mkExtraConfig {
        context = "http";
        directives = extraHttpDirs;
      };

  extraMainText =
    if extraMainDirs == { } then
      ""
    else
      nginxLib.mkExtraConfig {
        context = "main";
        directives = extraMainDirs;
      };

  toBoolFlag = v: if builtins.isBool v then v else lib.toLower (toString v) == "on";
in
{
  options.typed.nginx = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        nginxLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      Nginx directives, upstreams, virtualHosts, and stream blocks, validated
      at evaluation time against `services.nginx.package`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` so eval-time validation errors and
    # assertions fire even when only assertions/warnings are declared.
    warnings = builtins.seq cfg.result.text [ ];

    services.nginx.workerProcesses = lib.mkIf (
      cfg.main ? worker_processes && cfg.main.worker_processes != null
    ) (lib.mkOverride 90 (toString cfg.main.worker_processes));

    services.nginx.logError = lib.mkIf (cfg.main ? error_log && cfg.main.error_log != null) (
      lib.mkOverride 90 (toString cfg.main.error_log)
    );

    services.nginx.appendConfig = lib.mkIf (extraMainText != "") extraMainText;

    services.nginx.eventsConfig = lib.mkIf (cfg.events != { }) (
      nginxLib.mkExtraConfig {
        context = "events";
        directives = cfg.events;
      }
    );

    services.nginx.clientMaxBodySize = lib.mkIf (
      cfg.http ? client_max_body_size && cfg.http.client_max_body_size != null
    ) (lib.mkOverride 90 (toString cfg.http.client_max_body_size));

    services.nginx.serverTokens = lib.mkIf (
      cfg.http ? server_tokens && cfg.http.server_tokens != null
    ) (lib.mkOverride 90 (toBoolFlag cfg.http.server_tokens));

    services.nginx.sslProtocols = lib.mkIf (
      cfg.http ? ssl_protocols && cfg.http.ssl_protocols != null
    ) (lib.mkOverride 90 (toString cfg.http.ssl_protocols));

    services.nginx.sslCiphers = lib.mkIf (cfg.http ? ssl_ciphers && cfg.http.ssl_ciphers != null) (
      lib.mkOverride 90 (toString cfg.http.ssl_ciphers)
    );

    services.nginx.appendHttpConfig = lib.mkIf (extraHttpText != "") extraHttpText;

    services.nginx.upstreams = lib.mkIf (cfg.upstreams != { }) (
      lib.mapAttrs (
        name: ups:
        let
          frag = cfg.result.upstreamFragments.${name};
        in
        if builtins.isAttrs ups.servers then
          {
            inherit (ups) servers;
            extraConfig = lib.mkIf (frag.extraConfig != "") frag.extraConfig;
          }
        else
          {
            extraConfig = frag.allDirectivesText;
          }
      ) cfg.upstreams
    );

    services.nginx.virtualHosts = lib.mkIf (cfg.virtualHosts != { }) (
      lib.mapAttrs (
        name: _:
        let
          frag = cfg.result.vhostFragments.${name};
        in
        {
          extraConfig = lib.mkIf (frag.extraConfig != "") frag.extraConfig;
          locations = lib.mapAttrs (_: locText: { extraConfig = locText; }) frag.locations;
        }
      ) cfg.virtualHosts
    );

    services.nginx.streamConfig = lib.mkIf (cfg.result.streamInnerText != "") (
      cfg.result.streamInnerText
    );
  };
}
