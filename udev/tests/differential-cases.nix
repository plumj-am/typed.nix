# Differential test cases comparing typed-udev.nix verdicts against live
# `udevadm verify --resolve-names=never --no-summary`.
#
# Each case produces `{ name, text, ourValid, ourErrors }`. When `typed-udev.nix`
# rejects a case, we also provide `rawText` so `udevadm verify` evaluates the
# exact same `.rules` syntax.
{ lib }:
let
  udev = import ../lib { inherit lib; };

  mkCase =
    {
      name,
      rules,
      rawText ? null,
    }:
    let
      r = udev.checkRules rules;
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
    name = "valid-vial";
    rules = import ../examples/vial.nix;
  })
  (mkCase {
    name = "valid-storage-goto-label";
    rules = import ../examples/storage.nix;
  })
  (mkCase {
    name = "valid-action-alternation";
    rules = [
      {
        match = {
          ACTION = "add|change";
          KERNEL = "sd[a-z]";
          SUBSYSTEM = "block";
        };
        set = {
          ATTR."queue/scheduler" = "mq-deadline";
          MODE = "0660";
        };
      }
    ];
  })
  (mkCase {
    name = "valid-program-result-run";
    rules = [
      [
        {
          key = "KERNEL";
          op = "==";
          value = "eth*";
        }
        {
          key = "PROGRAM";
          op = "==";
          value = "/bin/echo ok";
        }
        {
          key = "RESULT";
          op = "==";
          value = "ok";
        }
        {
          key = "RUN";
          attr = "program";
          op = "+=";
          value = "/bin/true";
        }
        {
          key = "RUN";
          attr = "builtin";
          op = "+=";
          value = "kmod load dummy";
        }
      ]
    ];
  })
  (mkCase {
    name = "valid-symlink-all-ops";
    rules = [
      {
        match.KERNEL = "sda";
        set.SYMLINK = "disk-a";
        add.SYMLINK = "disk-b";
        remove.SYMLINK = "disk-c";
        final.SYMLINK = "disk-final";
      }
    ];
  })
  (mkCase {
    name = "valid-tag-ops";
    rules = [
      {
        match = {
          KERNEL = "hidraw*";
          TAG = "seat";
        };
        add.TAG = "uaccess";
        remove.TAG = "oldtag";
      }
    ];
  })
  (mkCase {
    name = "valid-env-sysctl-seclabel-const-test";
    rules = [
      {
        match = {
          "CONST{arch}" = "x86-64";
          "CONST{virt}" = "none";
          "TEST{0644}" = "/etc/passwd";
          ENV.ID_BUS = "usb";
        };
        set = {
          SYSCTL."net.ipv4.ip_forward" = "1";
          SECLABEL.selinux = "system_u:object_r:device_t:s0";
          ENV.MY_FLAG = "1";
          MODE = "0660";
        };
      }
    ];
  })
  (mkCase {
    name = "valid-options";
    rules = [
      {
        match.KERNEL = "sda";
        add.OPTIONS = [
          "link_priority=-100"
          "string_escape=replace"
          "static_node=fuse"
          "watch"
          "db_persist"
          "log_level=info"
          "dump"
        ];
      }
    ];
  })
  (mkCase {
    name = "valid-import-types";
    rules = [
      {
        match.KERNEL = "sda";
        set.IMPORT = {
          builtin = "blkid";
          program = "/bin/true";
          file = "/etc/os-release";
          db = "ID_SERIAL";
          cmdline = "root";
          parent = "ID_*";
        };
      }
    ];
  })

  # --- Invalid cases (both reject) ---
  (mkCase {
    name = "invalid-op-action-assign";
    rules = [
      {
        set.ACTION = "add";
        set.MODE = "0660";
      }
    ];
    rawText = ''ACTION="add", MODE="0660"'';
  })
  (mkCase {
    name = "invalid-op-attrs-assign";
    rules = [
      {
        match.KERNEL = "sda";
        set.ATTRS.idVendor = "1234";
      }
    ];
    rawText = ''KERNEL=="sda", ATTRS{idVendor}="1234"'';
  })
  (mkCase {
    name = "invalid-op-mode-match";
    rules = [ { match.MODE = "0660"; } ];
    rawText = ''MODE=="0660"'';
  })
  (mkCase {
    name = "invalid-op-mode-plus";
    rules = [
      {
        match.KERNEL = "sda";
        add.MODE = "0660";
      }
    ];
    rawText = ''KERNEL=="sda", MODE+="0660"'';
  })
  (mkCase {
    name = "invalid-op-tag-final";
    rules = [
      {
        match.KERNEL = "sda";
        final.TAG = "uaccess";
      }
    ];
    rawText = ''KERNEL=="sda", TAG:="uaccess"'';
  })
  (mkCase {
    name = "invalid-op-env-final";
    rules = [
      {
        match.KERNEL = "sda";
        final.ENV.FOO = "bar";
      }
    ];
    rawText = ''KERNEL=="sda", ENV{FOO}:="bar"'';
  })
  (mkCase {
    name = "invalid-missing-attr-env";
    rules = [
      {
        match.KERNEL = "sda";
        set.ENV = "bar";
      }
    ];
    rawText = ''KERNEL=="sda", ENV="bar"'';
  })
  (mkCase {
    name = "invalid-empty-attr-attr";
    rules = [
      {
        match."ATTR{}" = "1";
        set.MODE = "0660";
      }
    ];
    rawText = ''ATTR{}=="1", MODE="0660"'';
  })
  (mkCase {
    name = "invalid-forbidden-attr-kernel";
    rules = [
      {
        match."KERNEL{foo}" = "sda";
        set.MODE = "0660";
      }
    ];
    rawText = ''KERNEL{foo}=="sda", MODE="0660"'';
  })
  (mkCase {
    name = "invalid-const-attr";
    rules = [
      {
        match.CONST.bogus = "x";
        set.MODE = "0660";
      }
    ];
    rawText = ''CONST{bogus}=="x", MODE="0660"'';
  })
  (mkCase {
    name = "invalid-import-type";
    rules = [
      {
        match.KERNEL = "sda";
        set.IMPORT.bogus = "x";
      }
    ];
    rawText = ''KERNEL=="sda", IMPORT{bogus}="x"'';
  })
  (mkCase {
    name = "invalid-import-builtin";
    rules = [
      {
        match.KERNEL = "sda";
        set.IMPORT.builtin = "not_a_builtin";
      }
    ];
    rawText = ''KERNEL=="sda", IMPORT{builtin}="not_a_builtin"'';
  })
  (mkCase {
    name = "invalid-run-type";
    rules = [
      {
        match.KERNEL = "sda";
        add.RUN.bogus = "/bin/true";
      }
    ];
    rawText = ''KERNEL=="sda", RUN{bogus}+="/bin/true"'';
  })
  (mkCase {
    name = "invalid-run-builtin";
    rules = [
      {
        match.KERNEL = "sda";
        add.RUN.builtin = "not_a_builtin";
      }
    ];
    rawText = ''KERNEL=="sda", RUN{builtin}+="not_a_builtin"'';
  })
  (mkCase {
    name = "invalid-test-octal";
    rules = [
      {
        match."TEST{0999}" = "/etc/passwd";
        set.MODE = "0660";
      }
    ];
    rawText = ''TEST{0999}=="/etc/passwd", MODE="0660"'';
  })
  (mkCase {
    name = "invalid-options-last-rule";
    rules = [
      {
        match.KERNEL = "sda";
        set.OPTIONS = "last_rule";
      }
    ];
    rawText = ''KERNEL=="sda", OPTIONS="last_rule"'';
  })
  (mkCase {
    name = "invalid-options-link-priority";
    rules = [
      {
        match.KERNEL = "sda";
        add.OPTIONS = "link_priority=abc";
      }
    ];
    rawText = ''KERNEL=="sda", OPTIONS+="link_priority=abc"'';
  })
  (mkCase {
    name = "invalid-options-string-escape";
    rules = [
      {
        match.KERNEL = "sda";
        add.OPTIONS = "string_escape=bogus";
      }
    ];
    rawText = ''KERNEL=="sda", OPTIONS+="string_escape=bogus"'';
  })
  (mkCase {
    name = "invalid-options-log-level";
    rules = [
      {
        match.KERNEL = "sda";
        add.OPTIONS = "log_level=bogus";
      }
    ];
    rawText = ''KERNEL=="sda", OPTIONS+="log_level=bogus"'';
  })
  (mkCase {
    name = "invalid-removed-key-wait-for";
    rules = [
      {
        match.KERNEL = "sda";
        set.WAIT_FOR = "/dev/null";
      }
    ];
    rawText = ''KERNEL=="sda", WAIT_FOR="/dev/null"'';
  })
  (mkCase {
    name = "invalid-removed-key-devname";
    rules = [
      {
        match.DEVNAME = "/dev/sda";
        set.MODE = "0660";
      }
    ];
    rawText = ''DEVNAME=="/dev/sda", MODE="0660"'';
  })
  (mkCase {
    name = "invalid-goto-missing-label";
    rules = [
      {
        match.KERNEL = "sda";
        set.GOTO = "nope";
      }
    ];
    rawText = ''KERNEL=="sda", GOTO="nope"'';
  })
  (mkCase {
    name = "invalid-goto-backwards";
    rules = [
      { set.LABEL = "top"; }
      {
        match.KERNEL = "sda";
        set.GOTO = "top";
      }
    ];
    rawText = ''
      LABEL="top"
      KERNEL=="sda", GOTO="top"
    '';
  })
]
