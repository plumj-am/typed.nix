# Differential test cases comparing typed-gitconfig.nix verdicts against real
# `git config --file <file> --list` and `git config --file <file> --type=<t>`.
{ lib }:
let
  gc = import ../lib { inherit lib; };

  # Syntax/config case checked via `git config --file <file> --list`
  mkListCase =
    name: config: rawText:
    let
      res = gc.checkConfig config;
      text = if res.text != null then res.text else rawText;
    in
    {
      inherit name text;
      kind = "list";
      ourValid = res.errors == [ ];
      ourErrors = res.errors;
    };

  # Typed value case checked via `git config --file <file> --type=<gitType> <key>`
  mkTypeCase =
    name: gitType: key: config: rawText:
    let
      res = gc.checkConfig config;
      text = if res.text != null then res.text else rawText;
    in
    {
      inherit
        name
        gitType
        key
        text
        ;
      kind = "type";
      ourValid = res.errors == [ ];
      ourErrors = res.errors;
    };
in
[
  # --- Valid full configs ---
  (mkListCase "developer-example" (import ../examples/developer.nix) "")
  (mkListCase "quoted-and-escaped" {
    alias.lg = "log --oneline # comment";
    user.name = "Jane \"J\" Doe";
    url."ssh://git@github.com/".insteadOf = [
      "gh:"
      "https://github.com/"
    ];
  } "")

  # --- Syntax errors (both typed-gitconfig and git reject) ---
  (mkListCase "bad-section-underscore" { my_sec.foo = "bar"; } "[my_sec]\n\tfoo = bar\n")
  (mkListCase "bad-key-digit-start" { alias."1bad" = "status"; } "[alias]\n\t1bad = status\n")

  # --- Bool type agreement ---
  (mkTypeCase "bool-true" "bool" "core.fileMode" { core.fileMode = true; } "")
  (mkTypeCase "bool-yes" "bool" "core.fileMode" { core.fileMode = "yes"; } "")
  (mkTypeCase "bool-off" "bool" "core.fileMode" { core.fileMode = "off"; } "")
  (mkTypeCase "bool-invalid" "bool" "core.fileMode" {
    core.fileMode = "maybe";
  } "[core]\n\tfileMode = maybe\n")

  # --- Int/size type agreement ---
  (mkTypeCase "int-plain" "int" "core.compression" { core.compression = 9; } "")
  (mkTypeCase "int-negative" "int" "core.compression" { core.compression = -1; } "")
  (mkTypeCase "int-suffix-k" "int" "core.packedGitWindowSize" {
    core.packedGitWindowSize = "64k";
  } "")
  (mkTypeCase "int-suffix-m" "int" "core.bigFileThreshold" {
    core.bigFileThreshold = "512m";
  } "")
  (mkTypeCase "int-suffix-g" "int" "core.deltaBaseCacheLimit" {
    core.deltaBaseCacheLimit = "1G";
  } "")
  (mkTypeCase "int-invalid" "int" "core.compression" {
    core.compression = "notanint";
  } "[core]\n\tcompression = notanint\n")

  # --- Color type agreement ---
  (mkTypeCase "color-named-attr" "color" "color.diff.meta" {
    color.diff.meta = "yellow bold";
  } "")
  (mkTypeCase "color-hex-and-bg" "color" "color.diff.old" {
    color.diff.old = "#ff0000 black dim";
  } "")
  (mkTypeCase "color-256-nobold" "color" "color.diff.new" {
    color.diff.new = "231 22 nobold";
  } "")
  (mkTypeCase "color-reset" "color" "color.diff.whitespace" {
    color.diff.whitespace = "reset";
  } "")
  (mkTypeCase "color-invalid-name" "color" "color.diff.meta" {
    color.diff.meta = "notacolor";
  } "[color \"diff\"]\n\tmeta = notacolor\n")
  (mkTypeCase "color-too-many" "color" "color.diff.meta" {
    color.diff.meta = "red green blue";
  } "[color \"diff\"]\n\tmeta = red green blue\n")
  (mkTypeCase "color-bright-no-attr" "color" "color.diff.meta" {
    color.diff.meta = "brightred no-bold italic";
  } "")
  (mkTypeCase "color-256-invalid" "color" "color.diff.meta" {
    color.diff.meta = "256";
  } "[color \"diff\"]\n\tmeta = 256\n")
  (mkTypeCase "color-short-hex-invalid" "color" "color.diff.meta" {
    color.diff.meta = "#12345";
  } "[color \"diff\"]\n\tmeta = \"#12345\"\n")
  (mkListCase "shell-alias-and-empty-helper" {
    alias.fn = "!f() { echo \"hi\"; }; f";
    credential.helper = [
      ""
      "oauth"
    ];
  } "")
]
