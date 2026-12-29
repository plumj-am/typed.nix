# Write a validated Forgejo `app.ini` to a store directory and optionally
# verify it at build time against the real `forgejo` binary.
{ lib }:
{
  pkgs,
  iniText,
  forgejo,
  verify,
  name,
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit iniText passthru;
    passAsFile = [ "iniText" ];
    nativeBuildInputs = lib.optionals verify [ forgejo ];
  }
  (
    ''
      mkdir -p "$out"
      cp "$iniTextPath" "$out/app.ini"
    ''
    + lib.optionalString verify ''
      work_dir="$TMPDIR/forgejo-work"
      mkdir -p "$work_dir"
      if ! err_log=$(forgejo --work-path "$work_dir" --config "$out/app.ini" doctor check --list 2>&1); then
        echo "forgejo rejected the generated app.ini:" >&2
        echo "$err_log" >&2
        exit 1
      fi
    ''
  )
