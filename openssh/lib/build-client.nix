# Write a validated ssh_config to a store path and optionally verify it at
# build time with the real `ssh -G -F $out testhost`.
{ lib }:
{
  pkgs,
  text,
  openssh,
  verify,
  name,
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
    nativeBuildInputs = lib.optionals verify [ openssh ];
  }
  (
    ''
      cp "$textPath" "$out"
    ''
    + lib.optionalString verify ''
      if ! out_log=$(ssh -G -F "$out" testhost 2>&1 >/dev/null); then
        echo "ssh -G -F rejected the generated ssh_config:" >&2
        echo "$out_log" >&2
        exit 1
      fi
    ''
  )
