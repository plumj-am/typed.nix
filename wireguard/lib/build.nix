# Write a validated `wg-quick` `.conf` file to `$out/etc/wireguard/<interfaceName>.conf`
# and optionally verify it at build time with `wg-quick strip` and `wg setconf`.
{ lib }:
{
  pkgs,
  text,
  interfaceName ? "wg0",
  wireguard-tools ? pkgs.wireguard-tools,
  verify ? true,
  name ? "wireguard-${interfaceName}",
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
    nativeBuildInputs = lib.optionals verify [
      wireguard-tools
      pkgs.gnused
      pkgs.gnugrep
    ];
  }
  (
    ''
      mkdir -p "$out/etc/wireguard"
      cp "$textPath" "$out/etc/wireguard/${interfaceName}.conf"
    ''
    + lib.optionalString verify ''
      work="$(mktemp -d)"
      trap 'rm -rf "$work"' EXIT

      # Copy with restricted permissions so wg-quick does not warn about world readability.
      cp "$out/etc/wireguard/${interfaceName}.conf" "$work/${interfaceName}.conf"
      chmod 600 "$work/${interfaceName}.conf"

      # Locate the real wg-quick bash script (nixpkgs wraps it into .wg-quick-wrapped)
      # and override auto_su at upstream's insertion point so strip works unprivileged in the Nix sandbox.
      wg_quick_src="${wireguard-tools}/bin/.wg-quick-wrapped"
      if [ ! -f "$wg_quick_src" ]; then
        wg_quick_src="${wireguard-tools}/bin/wg-quick"
      fi
      sed 's/^# ~~ function override insertion point ~~/auto_su() { :; }/' "$wg_quick_src" > "$work/wg-quick-strip"
      chmod +x "$work/wg-quick-strip"

      if ! "$work/wg-quick-strip" strip "$work/${interfaceName}.conf" > "$work/stripped.conf" 2> "$work/strip.err"; then
        echo "wg-quick strip rejected the generated WireGuard config:" >&2
        cat "$work/strip.err" >&2
        exit 1
      fi

      # Replace non-IP hostname endpoints with 127.0.0.1:<port> in a temporary copy so
      # `wg setconf` can parse the entire file offline in the Nix build sandbox without
      # failing getaddrinfo() on DNS names (IPv4/IPv6 literal endpoints are left untouched).
      sed -E 's/^([[:space:]]*Endpoint[[:space:]]*=[[:space:]]*)([^[:space:]:[]*[A-Za-z][^[:space:]:]*)(:[0-9]+[[:space:]]*)$/\1127.0.0.1\3/' \
        "$work/stripped.conf" > "$work/parse-check.conf"

      # `wg setconf` parses the entire config before attempting netlink ipc_set_device().
      # A valid config reaches "Unable to modify interface"; any other failure is a parse error.
      set +e
      wg_out="$(WG_ENDPOINT_RESOLUTION_RETRIES=0 wg setconf "${interfaceName}" "$work/parse-check.conf" 2>&1)"
      wg_rc=$?
      set -e
      if [ "$wg_rc" -ne 0 ] && ! printf '%s\n' "$wg_out" | grep -q "Unable to modify interface"; then
        echo "wg setconf rejected the stripped WireGuard config:" >&2
        printf '%s\n' "$wg_out" >&2
        exit 1
      fi
    ''
  )
