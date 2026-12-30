# Write validated containers.conf, storage.conf, and registries.conf to a store
# directory and optionally verify them at build time with Nushell's TOML parser
# and the real `podman` binary.
{ lib }:
{
  pkgs,
  containersText,
  storageText,
  registriesText,
  podman,
  verify,
  name,
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit
      containersText
      storageText
      registriesText
      passthru
      ;
    passAsFile = [
      "containersText"
      "storageText"
      "registriesText"
    ];
    nativeBuildInputs = lib.optionals verify [
      pkgs.nushell
      podman
    ];
  }
  (
    ''
      mkdir -p "$out"
      cp "$containersTextPath" "$out/containers.conf"
      cp "$storageTextPath" "$out/storage.conf"
      cp "$registriesTextPath" "$out/registries.conf"
    ''
    + lib.optionalString verify ''
      # 1. Verify TOML syntax of all three files via Nushell's TOML parser.
      for f in containers.conf storage.conf registries.conf; do
        if [ -s "$out/$f" ]; then
          if ! toml_err=$(nu --commands "open --raw '$out/$f' | from toml | ignore" 2>&1); then
            echo "Invalid TOML in generated $f:" >&2
            echo "$toml_err" >&2
            exit 1
          fi
        fi
      done

      # 2. Verify containers.conf and storage.conf with real `podman`.
      #    `podman --version` loads and validates CONTAINERS_CONF_OVERRIDE and
      #    CONTAINERS_STORAGE_CONF without requiring rootless user namespaces.
      export HOME="$TMPDIR/home"
      export XDG_RUNTIME_DIR="$TMPDIR/run"
      export TZDIR="${pkgs.tzdata}/share/zoneinfo"
      mkdir -p "$HOME" "$XDG_RUNTIME_DIR"

      podman_env=()
      if [ -s "$out/containers.conf" ]; then
        podman_env+=("CONTAINERS_CONF_OVERRIDE=$out/containers.conf")
      fi
      if [ -s "$out/storage.conf" ]; then
        podman_env+=("CONTAINERS_STORAGE_CONF=$out/storage.conf")
      fi
      if [ -s "$out/registries.conf" ]; then
        podman_env+=("CONTAINERS_REGISTRIES_CONF=$out/registries.conf")
      fi

      if ! podman_log=$(env "''${podman_env[@]}" podman --version 2>&1); then
        echo "podman rejected the generated configuration:" >&2
        echo "$podman_log" >&2
        exit 1
      fi
    ''
  )
