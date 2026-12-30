# Module system for typed-podman.nix: declares `containers`, `storage`,
# `registries`, `assertions`, and `warnings`, tracks file locations via
# `definitionsWithLocations`, and produces one consolidated error report.
{
  checkConfig',
  version,
  podmanLib,
}:
{
  lib,
  config,
  options,
  ...
}:
let
  inherit (lib) filter mkOption types;

  shared = import ../../lib/modules.nix { inherit lib; };
  inherit (shared) filesFor;

  checked = checkConfig' {
    inherit (config) containers storage registries;
  };

  attachFiles =
    p:
    let
      files =
        if p.scope == "containers" then
          filesFor options.containers p.path
        else if p.scope == "storage" then
          filesFor options.storage p.path
        else if p.scope == "registries" then
          filesFor options.registries p.path
        else
          [ ];
    in
    p // { inherit files; };

  errors = map attachFiles checked.problems;
  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report = shared.formatReport errors failedAssertions;

  freeformType = types.attrsOf types.anything;
in
{
  options = {
    containers = mkOption {
      type = freeformType;
      default = { };
      example = {
        containers = {
          pids_limit = 2048;
          log_driver = "journald";
        };
        engine = {
          cgroup_manager = "systemd";
          events_logger = "journald";
        };
      };
      description = ''
        `containers.conf` settings grouped by TOML table (`containers`,
        `engine`, `network`, `secrets`, `configmaps`, `machine`, `farms`,
        `podmansh`), validated at evaluation time.
      '';
    };

    storage = mkOption {
      type = freeformType;
      default = { };
      example = {
        driver = "overlay";
        options.overlay.mountopt = "nodev";
      };
      description = ''
        `storage.conf` settings (`driver`, `runroot`, `graphroot`,
        `options`, `options.overlay`, etc.). May be written either directly
        or nested under `storage = { ... };`.
      '';
    };

    registries = mkOption {
      type = freeformType;
      default = { };
      example = {
        unqualified-search-registries = [
          "docker.io"
          "quay.io"
        ];
        short-name-mode = "enforcing";
      };
      description = ''
        `registries.conf` (v2) settings (`unqualified-search-registries`,
        `short-name-mode`, `credential-helpers`, `aliases`, `registry`).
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
      description = "Validated Podman configuration: { containersText, storageText, registriesText, nixosContainers, nixosStorage, nixosRegistries, warnings }.";
    };
  };

  config = {
    _module.args.podman = podmanLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-podman.nix: invalid Podman configuration (checked against Podman ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-podman.nix: ${w}") {
          inherit (config) containers storage registries;
          inherit (checked)
            containersText
            storageText
            registriesText
            nixosContainers
            nixosStorage
            nixosRegistries
            ;
          inherit warnings;
        } warnings;
  };
}
