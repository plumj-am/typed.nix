# Write a validated `.rules` file to `$out/etc/udev/rules.d/<fileName>` and
# optionally verify it at build time with `udevadm verify`.
{ lib }:
{
  pkgs,
  text,
  systemd ? pkgs.systemd,
  verify ? true,
  resolveNames ? "never",
  fileName ? "99-typed-udev.rules",
  name ? "udev-rules",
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
      mkdir -p "$out/etc/udev/rules.d"
      cp "$textPath" "$out/etc/udev/rules.d/${fileName}"
    ''
    + lib.optionalString verify ''
      if ! out_log=$(udevadm verify --resolve-names=${resolveNames} --no-summary "$out/etc/udev/rules.d/${fileName}" 2>&1); then
        echo "udevadm verify rejected the generated udev rules:" >&2
        echo "$out_log" >&2
        exit 1
      fi
    ''
  )
