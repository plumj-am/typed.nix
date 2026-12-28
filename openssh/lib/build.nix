# Write a validated sshd_config to a store path and optionally verify it at
# build time with the real `sshd -t -f $out`.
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
      hostkey="$TMPDIR/ssh_host_ed25519_key"
      ssh-keygen -t ed25519 -N "" -f "$hostkey" -q
      # Run sshd -t against the generated config using the temporary host key.
      # Capture output so any unexpected error is shown clearly.
      if ! out_log=$(sshd -t -f "$out" -h "$hostkey" 2>&1); then
        echo "sshd -t rejected the generated sshd_config:" >&2
        echo "$out_log" >&2
        exit 1
      fi
    ''
  )
