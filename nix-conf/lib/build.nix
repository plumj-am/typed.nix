# Build a nix.conf derivation and optionally verify it at build time using
# the real `nix show-config` binary.
{ lib }:
{
  pkgs,
  text,
  nix ? pkgs.nix,
  verify ? true,
  name ? "nix.conf",
  passthru ? { },
}:
pkgs.runCommand name
  {
    inherit text passthru;
    passAsFile = [ "text" ];
    preferLocalBuild = true;
    nativeBuildInputs = lib.optionals verify [ nix ];
  }
  (
    ''
      cp "$textPath" "$out"
    ''
    + lib.optionalString verify ''
      export HOME="$TMPDIR"
      export NIX_STATE_DIR="$TMPDIR/state"
      export NIX_LOG_DIR="$TMPDIR/log"
      export NIX_CONF_DIR="$TMPDIR/empty-conf"
      mkdir -p "$NIX_STATE_DIR" "$NIX_LOG_DIR" "$NIX_CONF_DIR"

      status=0
      NIX_USER_CONF_FILES="$out" \
        nix --extra-experimental-features nix-command config show \
        >/dev/null 2>"$TMPDIR/stderr.log" || status=$?

      if [ "$status" -ne 0 ] && grep -q "is not a recognised command" "$TMPDIR/stderr.log"; then
        status=0
        NIX_USER_CONF_FILES="$out" \
          nix --extra-experimental-features nix-command show-config \
          >/dev/null 2>"$TMPDIR/stderr.log" || status=$?
      fi

      # Filter out the harmless deprecation notice for `show-config` on newer Nix.
      filtered=$(grep -v "is a deprecated alias for 'config show'" "$TMPDIR/stderr.log" || true)

      if [ "$status" -ne 0 ] || printf '%s\n' "$filtered" | grep -qE "warning: unknown setting|warning: unknown experimental feature|warning: Ignoring setting|error:"; then
        echo "typed-nix-conf.nix: build-time verification with \`nix show-config\` failed:" >&2
        cat "$TMPDIR/stderr.log" >&2
        exit 1
      fi
    ''
  )
