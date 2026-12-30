# Whole-config cross-checks and warnings for tmux.conf.
{
  lib,
}:
let
  inherit (builtins)
    foldl'
    ;
  inherit (lib)
    hasPrefix
    optional
    ;
in
{
  checkWhole =
    {
      # Map of canonical option name -> rendered values list
      byOption,
      # List of validated binding entries: { unbind, all, table, key, ... }
      bindings,
    }:
    let
      # Warn if `default-terminal` does not start with `tmux` or `screen`.
      defaultTermValues = byOption."default-terminal" or [ ];
      defaultTermWarnings = lib.concatMap (
        v:
        optional (v != "" && !hasPrefix "tmux" v && !hasPrefix "screen" v)
          "default-terminal: `${v}` does not start with `tmux` or `screen` (tmux recommends `tmux-256color` or `screen-256color`)"
      ) defaultTermValues;

      # Detect duplicate keybindings in the same key table (two `bind-key`
      # entries with the same `(table, key)` without an intervening `unbind`).
      dupRes =
        foldl'
          (
            st: b:
            if b.unbind then
              if b.all then
                # Unbinding all keys in this table clears tracked binds for that table.
                st
                // {
                  seen = lib.filterAttrs (k: _: !hasPrefix "${b.table}\u0000" k) st.seen;
                }
              else
                st
                // {
                  seen = builtins.removeAttrs st.seen [ "${b.table}\u0000${b.key}" ];
                }
            else
              let
                slot = "${b.table}\u0000${b.key}";
              in
              if st.seen ? ${slot} then
                st
                // {
                  warnings = st.warnings ++ [
                    "bindings: duplicate keybinding for `${b.key}` in table `${b.table}` (later binding overrides earlier one)"
                  ];
                }
              else
                st
                // {
                  seen = st.seen // {
                    ${slot} = true;
                  };
                }
          )
          {
            seen = { };
            warnings = [ ];
          }
          bindings;
    in
    {
      errors = [ ];
      warnings = defaultTermWarnings ++ dupRes.warnings;
    };
}
