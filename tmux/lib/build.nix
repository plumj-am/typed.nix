# Write a validated tmux.conf to a store path and optionally verify it at
# build time against the real `tmux` binary using an isolated `-L` socket in
# `$TMPDIR`.
{ lib }:
{
  pkgs,
  text,
  tmux,
  verify,
  name,
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
    nativeBuildInputs = lib.optionals verify [ tmux ];
  }
  (
    ''
      cp "$textPath" "$out"
    ''
    + lib.optionalString verify ''
      export TMUX_TMPDIR="$TMPDIR/tmux-verify"
      mkdir -p "$TMUX_TMPDIR"
      sock_name="typed-tmux-check"
      cleanup() {
        tmux -L "$sock_name" kill-server >/dev/null 2>&1 || true
      }
      trap cleanup EXIT

      if ! out_log=$(tmux -L "$sock_name" -f /dev/null start-server \; source-file "$out" 2>&1); then
        echo "tmux rejected the generated tmux.conf:" >&2
        echo "$out_log" >&2
        exit 1
      fi
    ''
  )
