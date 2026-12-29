# Write a validated Docker `daemon.json` to a store path and optionally verify
# it at build time with `jq` and `dockerd --validate --config-file`.
{ lib }:
{
  pkgs,
  text,
  docker ? pkgs.docker,
  verify ? true,
  name ? "daemon.json",
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
    nativeBuildInputs = [ pkgs.jq ] ++ lib.optionals verify [ docker ];
  }
  (
    ''
      jq . "$textPath" > "$out"
    ''
    + lib.optionalString verify ''
      if ! out_log=$(dockerd --validate --config-file "$out" 2>&1); then
        echo "dockerd --validate rejected the generated daemon.json:" >&2
        echo "$out_log" >&2
        exit 1
      fi
    ''
  )
