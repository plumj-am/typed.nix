# Pure Nix TOML renderer for Podman configuration files
# (`containers.conf`, `storage.conf`, `registries.conf`).
{ lib }:
let
  str = import ../../lib/strings.nix { inherit lib; };
  parsers = import ./parsers.nix { inherit lib; };
  inherit (builtins)
    attrNames
    filter
    isAttrs
    isBool
    isFloat
    isInt
    isList
    isString
    ;
  inherit (lib)
    concatMapStrings
    concatStringsSep
    optionalString
    replaceStrings
    sort
    ;

  escapeString =
    s:
    replaceStrings
      [
        "\\"
        "\""
        "\t"
        "\n"
        "\r"
      ]
      [
        "\\\\"
        "\\\""
        "\\t"
        "\\n"
        "\\r"
      ]
      s;

  quoteString = s: "\"${escapeString s}\"";

  formatKey = k: if str.matches "[A-Za-z0-9_-]+" k then k else quoteString k;

  formatTablePath = path: concatStringsSep "." (map formatKey path);

  # Drop null values recursively so unset optional keys don't emit empty entries.
  stripNulls =
    v:
    if parsers.isPathLike v then
      "${v}"
    else if isAttrs v then
      lib.filterAttrs (_: x: x != null) (lib.mapAttrs (_: stripNulls) v)
    else if isList v then
      map stripNulls (filter (x: x != null) v)
    else
      v;

  isArrayOfTables = v: isList v && v != [ ] && lib.all isAttrs v;

  isInlineValue = v: !isAttrs v && !(isArrayOfTables v);

  renderInline =
    v:
    if isBool v then
      if v then "true" else "false"
    else if isInt v || isFloat v then
      toString v
    else if isString v then
      quoteString v
    else if isList v then
      "[${concatStringsSep ", " (map renderInline v)}]"
    else
      throw "typed-podman.nix: cannot render value of type ${builtins.typeOf v} as inline TOML";

  renderBody =
    path: attrs:
    let
      names = sort (a: b: a < b) (attrNames attrs);
      scalarNames = filter (k: isInlineValue attrs.${k}) names;
      tableNames = filter (k: isAttrs attrs.${k}) names;
      aotNames = filter (k: isArrayOfTables attrs.${k}) names;

      header = optionalString (
        path != [ ] && (scalarNames != [ ] || (tableNames == [ ] && aotNames == [ ]))
      ) ("[${formatTablePath path}]\n");

      scalars = concatMapStrings (k: "${formatKey k} = ${renderInline attrs.${k}}\n") scalarNames;

      tables = concatMapStrings (
        k:
        let
          sub = renderBody (path ++ [ k ]) attrs.${k};
        in
        optionalString (sub != "") "\n${sub}"
      ) tableNames;

      aots = concatMapStrings (
        k:
        let
          fullPath = path ++ [ k ];
        in
        concatMapStrings (
          item:
          let
            itemNames = sort (a: b: a < b) (attrNames item);
            itemScalars = filter (ik: isInlineValue item.${ik}) itemNames;
            itemTables = filter (ik: isAttrs item.${ik}) itemNames;
            itemAots = filter (ik: isArrayOfTables item.${ik}) itemNames;
            itemScalarText = concatMapStrings (
              ik: "${formatKey ik} = ${renderInline item.${ik}}\n"
            ) itemScalars;
            itemSubTables = concatMapStrings (
              ik:
              let
                sub = renderBody (fullPath ++ [ ik ]) item.${ik};
              in
              optionalString (sub != "") "\n${sub}"
            ) itemTables;
            itemSubAots = concatMapStrings (
              ik:
              concatMapStrings (
                subItem:
                "\n[[${formatTablePath (fullPath ++ [ ik ])}]]\n"
                + concatMapStrings (sk: "${formatKey sk} = ${renderInline subItem.${sk}}\n") (
                  sort (a: b: a < b) (attrNames subItem)
                )
              ) item.${ik}
            ) itemAots;
          in
          "\n[[${formatTablePath fullPath}]]\n${itemScalarText}${itemSubTables}${itemSubAots}"
        ) attrs.${k}
      ) aotNames;
    in
    "${header}${scalars}${tables}${aots}";

  # Render an attrset to clean TOML (stripping leading blank lines).
  renderToml =
    raw:
    let
      cleaned = stripNulls raw;
      rendered = renderBody [ ] cleaned;
    in
    if cleaned == { } then "" else lib.removePrefix "\n" rendered;
in
{
  inherit renderToml stripNulls;
}
