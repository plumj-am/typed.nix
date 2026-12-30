# Write a validated `.conf` file to `$out/etc/tmpfiles.d/<fileName>` and
# optionally verify it at build time with `systemd-tmpfiles --dry-run`.
{ lib }:
{
  pkgs,
  text,
  systemd ? pkgs.systemd,
  verify ? true,
  fileName ? "99-typed-tmpfiles.conf",
  name ? "tmpfiles-config",
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
    nativeBuildInputs = lib.optionals verify [ systemd ];
  }
  (
    ''
      mkdir -p "$out/etc/tmpfiles.d"
      cp "$textPath" "$out/etc/tmpfiles.d/${fileName}"
    ''
    + lib.optionalString verify ''
      root_dir=$(mktemp -d)
      mkdir -p "$root_dir/etc"
      echo "0123456789abcdef0123456789abcdef" > "$root_dir/etc/machine-id"
      set +e
      out_log=$(systemd-tmpfiles --dry-run --create --remove --clean --boot --graceful --root="$root_dir" "$out/etc/tmpfiles.d/${fileName}" 2>&1)
      rc=$?
      set -e
      rm -rf "$root_dir"
      # Exit 0 = clean; exit 73 (EX_CANTCREAT) = config parsed cleanly but dry-run
      # could not stat missing parent paths inside the empty sandbox root.
      # Exit 65 (EX_DATAERR) or any other code indicates a configuration error.
      if [ "$rc" -ne 0 ] && [ "$rc" -ne 73 ]; then
        echo "systemd-tmpfiles rejected the generated tmpfiles.d config (exit $rc):" >&2
        echo "$out_log" >&2
        exit 1
      fi
    ''
  )
