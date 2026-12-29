# Write a validated sudoers snippet to a store path and optionally verify it
# at build time with `visudo --check --strict --file`.
{ lib }:
{
  pkgs,
  text,
  sudo ? pkgs.sudo,
  verify ? true,
  name ? "sudoers",
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
    nativeBuildInputs = lib.optionals verify [ sudo ];
  }
  (
    ''
      cp "$textPath" "$out"
    ''
    + lib.optionalString verify ''
      if ! out_log=$(visudo --check --strict --file "$out" 2>&1); then
        echo "visudo --check --strict rejected the generated sudoers file:" >&2
        echo "$out_log" >&2
        exit 1
      fi
    ''
  )
