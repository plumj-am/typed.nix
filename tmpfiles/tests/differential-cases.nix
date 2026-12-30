# Differential test cases comparing typed-tmpfiles.nix verdicts against live
# `systemd-tmpfiles --dry-run --create --remove --clean --boot --graceful`.
#
# Each case produces `{ name, text, ourValid, ourErrors }`. When
# `typed-tmpfiles.nix` rejects a case, we also provide `rawText` so
# `systemd-tmpfiles` evaluates the exact same `.conf` syntax.
{ lib }:
let
  tmpfiles = import ../lib { inherit lib; };

  mkCase =
    {
      name,
      rules,
      rawText ? null,
    }:
    let
      r = tmpfiles.checkRules rules;
      ourValid = r.errors == [ ];
    in
    {
      inherit name ourValid;
      ourErrors = r.errors;
      text = if ourValid then r.text else (if rawText != null then rawText else r.text);
    };
in
[
  # --- Valid cases (both accept) ---
  (mkCase {
    name = "valid-server-example";
    rules = import ../examples/server.nix;
  })
  (mkCase {
    name = "valid-service-example";
    rules = import ../examples/service.nix;
  })
  (mkCase {
    name = "valid-creation-types";
    rules = [
      {
        type = "f";
        path = "/run/test/file";
        mode = "0644";
        user = "root";
        group = "root";
        argument = "hello";
      }
      {
        type = "f+";
        path = "/run/test/trunc";
        mode = "0600";
        user = "root";
        group = "root";
        argument = "fresh";
      }
      {
        type = "d";
        path = "/run/test/dir";
        mode = "0755";
        user = "root";
        group = "root";
        age = "10d";
      }
      {
        type = "v";
        path = "/run/test/subvol";
        mode = "0755";
        user = "root";
        group = "root";
      }
      {
        type = "p+";
        path = "/run/test/pipe";
        mode = "0660";
        user = "root";
        group = "root";
      }
      {
        type = "L+";
        path = "/run/test/link";
        argument = "/run/test/file";
      }
      {
        type = "c";
        path = "/run/test/char";
        mode = "0666";
        user = "root";
        group = "root";
        argument = "1:3";
      }
      {
        type = "b";
        path = "/run/test/blk";
        mode = "0660";
        user = "root";
        group = "root";
        argument = "8:0";
      }
      {
        type = "C";
        path = "/run/test/copy";
        argument = "/etc/os-release";
      }
    ];
  })
  (mkCase {
    name = "valid-mode-and-owner-prefixes";
    rules = [
      {
        type = "d";
        path = "/run/test/masked";
        mode = "~0750";
        user = ":root";
        group = ":root";
      }
      {
        type = "d";
        path = "/run/test/create-only";
        mode = ":0700";
        user = "0";
        group = "0";
      }
      {
        type = "d";
        path = "/run/test/both-prefixes";
        mode = "~:0755";
      }
    ];
  })
  (mkCase {
    name = "valid-age-formats";
    rules = [
      "d /run/age/a 0755 root root 0"
      "d /run/age/b 0755 root root 10d"
      "d /run/age/c 0755 root root 2w"
      "d /run/age/d 0755 root root 1h30m"
      "d /run/age/e 0755 root root ~10d"
      "d /run/age/f 0755 root root aM:7d"
      "d /run/age/g 0755 root root ~abcm:12h"
      ''d /run/age/h 0755 root root "1h 30m"''
    ];
  })
  (mkCase {
    name = "valid-quoted-path-with-spaces";
    rules = [
      {
        type = "d";
        path = "/var/lib/my app/data";
        mode = "0755";
        user = "root";
        group = "root";
      }
    ];
  })
  (mkCase {
    name = "valid-specifiers";
    rules = [
      "d %t/app 0755 root root -"
      "d %S/app 0755 root root -"
      "d %C/app 0755 root root -"
      "d %L/app 0755 root root -"
      "d %T/app 0755 root root -"
      "d %V/app 0755 root root -"
      "d /var/lib/app-%m 0755 root root -"
    ];
  })
  (mkCase {
    name = "valid-modifiers-purge-and-ignore-missing";
    rules = [
      {
        type = "d";
        purge = true;
        path = "/var/cache/purgeable";
        mode = "0755";
      }
      {
        type = "L";
        ignoreIfTargetMissing = true;
        path = "/run/maybe-link";
        argument = "/run/nonexistent";
      }
    ];
  })
  (mkCase {
    name = "valid-multiple-w-append";
    rules = [
      {
        type = "w+";
        path = "/run/test/log";
        argument = "line1\\n";
      }
      {
        type = "w+";
        path = "/run/test/log";
        argument = "line2\\n";
      }
    ];
  })
  (mkCase {
    name = "valid-chattr-clear";
    rules = [
      {
        type = "h";
        path = "/var/lib/app";
        argument = "=";
      }
      {
        type = "H";
        path = "/var/lib/app2";
        argument = "-i";
      }
    ];
  })

  # --- Invalid cases (both reject) ---
  (mkCase {
    name = "invalid-unknown-type";
    rules = [ "Y /run/bad 0755 root root -" ];
    rawText = "Y /run/bad 0755 root root -";
  })
  (mkCase {
    name = "invalid-unknown-modifier";
    rules = [ "d@ /run/bad 0755 root root -" ];
    rawText = "d@ /run/bad 0755 root root -";
  })
  (mkCase {
    name = "invalid-duplicate-modifier";
    rules = [ "d!! /run/bad 0755 root root -" ];
    rawText = "d!! /run/bad 0755 root root -";
  })
  (mkCase {
    name = "invalid-relative-path";
    rules = [ "d var/lib/app 0755 root root -" ];
    rawText = "d var/lib/app 0755 root root -";
  })
  (mkCase {
    name = "invalid-unknown-specifier";
    rules = [ "d /run/%z/app 0755 root root -" ];
    rawText = "d /run/%z/app 0755 root root -";
  })
  (mkCase {
    name = "invalid-octal-mode";
    rules = [ "d /run/bad 0999 root root -" ];
    rawText = "d /run/bad 0999 root root -";
  })
  (mkCase {
    name = "invalid-alpha-mode";
    rules = [ "d /run/bad rwx root root -" ];
    rawText = "d /run/bad rwx root root -";
  })
  (mkCase {
    name = "invalid-age-timespan";
    rules = [ "d /run/bad 0755 root root notanage" ];
    rawText = "d /run/bad 0755 root root notanage";
  })
  (mkCase {
    name = "invalid-age-by-flag";
    rules = [ "d /run/bad 0755 root root z:10d" ];
    rawText = "d /run/bad 0755 root root z:10d";
  })
  (mkCase {
    name = "invalid-age-tilde-on-r";
    rules = [ "r /run/bad - - - ~10d" ];
    rawText = "r /run/bad - - - ~10d";
  })
  (mkCase {
    name = "invalid-unexpected-arg-on-d";
    rules = [ "d /run/bad 0755 root root - unexpected" ];
    rawText = "d /run/bad 0755 root root - unexpected";
  })
  (mkCase {
    name = "invalid-unexpected-arg-on-r";
    rules = [ "r /run/bad - - - - unexpected" ];
    rawText = "r /run/bad - - - - unexpected";
  })
  (mkCase {
    name = "invalid-unexpected-arg-on-x";
    rules = [ "x /run/bad - - - - unexpected" ];
    rawText = "x /run/bad - - - - unexpected";
  })
  (mkCase {
    name = "invalid-unexpected-arg-on-z";
    rules = [ "z /run/bad 0600 root root - unexpected" ];
    rawText = "z /run/bad 0600 root root - unexpected";
  })
  (mkCase {
    name = "invalid-missing-arg-on-w";
    rules = [ "w /run/bad - - - -" ];
    rawText = "w /run/bad - - - -";
  })
  (mkCase {
    name = "invalid-missing-arg-on-c";
    rules = [ "c /run/bad 0666 root root -" ];
    rawText = "c /run/bad 0666 root root -";
  })
  (mkCase {
    name = "invalid-devnum-format";
    rules = [ "c /run/bad 0666 root root - notadev" ];
    rawText = "c /run/bad 0666 root root - notadev";
  })
  (mkCase {
    name = "invalid-chattr-flag";
    rules = [ "h /run/bad - - - - +Z" ];
    rawText = "h /run/bad - - - - +Z";
  })
  (mkCase {
    name = "invalid-chattr-empty-plus";
    rules = [ "h /run/bad - - - - +" ];
    rawText = "h /run/bad - - - - +";
  })
  (mkCase {
    name = "invalid-base64-on-symlink";
    rules = [ "L~ /run/bad - - - - /run/target" ];
    rawText = "L~ /run/bad - - - - /run/target";
  })
  (mkCase {
    name = "invalid-base64-on-copy";
    rules = [ "C~ /run/bad - - - - /etc/os-release" ];
    rawText = "C~ /run/bad - - - - /etc/os-release";
  })
  (mkCase {
    name = "invalid-purge-on-r";
    rules = [ "r$ /run/bad - - - -" ];
    rawText = "r$ /run/bad - - - -";
  })
  (mkCase {
    name = "invalid-ignore-missing-on-d";
    rules = [ "d? /run/bad 0755 root root -" ];
    rawText = "d? /run/bad 0755 root root -";
  })
  (mkCase {
    name = "invalid-copy-relative-source";
    rules = [ "C /run/bad - - - - relative/source" ];
    rawText = "C /run/bad - - - - relative/source";
  })
  (mkCase {
    name = "invalid-unterminated-quote";
    rules = [ ''d "/run/unterminated 0755 root root -'' ];
    rawText = ''d "/run/unterminated 0755 root root -'';
  })
  (mkCase {
    name = "invalid-missing-path";
    rules = [ "d" ];
    rawText = "d";
  })
]
