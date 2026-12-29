# Differential test cases comparing typed-forgejo.nix generated `app.ini`
# configs against the real `forgejo` binary's INI loader.
{ lib }:
let
  fj = (import ../lib { inherit lib; }).forVersion "17";

  mkValidCase =
    name: settings:
    let
      res = fj.checkConfig settings;
    in
    {
      inherit name;
      ourValid = res.errors == [ ];
      ourErrors = res.errors;
      text = res.iniText;
    };

  mkRawInvalidIni = name: text: {
    inherit name text;
    ourValid = false;
    ourErrors = [ "raw malformed INI syntax" ];
  };
in
[
  (mkValidCase "minimal" (import ../examples/minimal.nix).settings)
  (mkValidCase "production" (import ../examples/production.nix).settings)
  (mkValidCase "dynamic-sections" {
    "log.console" = {
      LEVEL = "Warn";
      STDERR = true;
    };
    "storage.custom" = {
      STORAGE_TYPE = "local";
      PATH = "/var/lib/forgejo/custom-storage";
    };
    "queue.mail" = {
      TYPE = "persistable-channel";
      LENGTH = 500;
    };
    "cron.archive_cleanup" = {
      SCHEDULE = "@every 4h";
      OLDER_THAN = "4h";
    };
    "markup.pandoc" = {
      ENABLED = true;
      FILE_EXTENSIONS = ".org";
      RENDER_COMMAND = "pandoc -f org -t html";
    };
    "git.config" = {
      "diff.algorithm" = "histogram";
    };
  })
  (mkValidCase "quoted-semicolon" {
    "mailer.override_header"."Content-Type" = "text/html; charset=utf-8";
    webhook.ALLOWED_HOST_LIST = [
      "127.0.0.1"
      "::1"
    ];
  })
  (mkRawInvalidIni "unclosed-section" "[server\nDOMAIN = git.example.com\n")
  (mkRawInvalidIni "missing-equals" "[server]\nDOMAIN\n")
]
