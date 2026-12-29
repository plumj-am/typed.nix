# Differential test cases comparing typed-sudoers.nix verdicts against live
# `visudo --check --strict --file`.
{ lib }:
let
  sudoers = import ../lib { inherit lib; };

  mkCase =
    {
      name,
      config,
      rawText ? null,
    }:
    let
      r = sudoers.checkConfig config;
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
    name = "valid-hardened";
    config = import ../examples/hardened.nix;
  })
  (mkCase {
    name = "valid-desktop";
    config = import ../examples/desktop.nix;
  })
  (mkCase {
    name = "valid-real-sudo-server";
    config = {
      defaults = {
        pwfeedback = true;
        lecture = false;
        env_keep.add = [
          "DISPLAY"
          "EDITOR"
          "PATH"
        ];
        timestamp_timeout = 0;
      };
    };
  })
  (mkCase {
    name = "valid-list-ops-and-clear";
    config = {
      defaults = [
        { env_keep = false; }
        {
          env_keep = {
            set = [ "LANG" ];
            add = [
              "EDITOR"
              "VISUAL"
            ];
            remove = [ "LANG" ];
          };
        }
      ];
    };
  })
  (mkCase {
    name = "valid-all-default-types";
    config = {
      defaults = {
        closefrom = 3;
        passwd_tries = 5;
        umask = "0022";
        syslog = "authpriv";
        syslog_goodpri = "notice";
        syslog_badpri = "alert";
        lecture = "once";
        timestamp_timeout = "15.5";
        command_timeout = "1h30m";
        rlimit_nofile = "1024,4096";
        rlimit_core = "infinity";
        logfile = "/var/log/sudo.log";
        runcwd = "~";
        badpass_message = "Sorry, try again.";
      };
    };
  })
  (mkCase {
    name = "valid-bare-logfac-and-tuple";
    config = {
      defaults = {
        syslog = true;
        lecture = true;
      };
    };
  })
  (mkCase {
    name = "valid-all-tags";
    config = {
      rules = [
        {
          users = [ "alice" ];
          hosts = "ALL";
          runAs = "root:wheel";
          tags = [
            "NOPASSWD"
            "NOEXEC"
            "SETENV"
            "LOG_INPUT"
            "LOG_OUTPUT"
            "MAIL"
          ];
          commands = [ "/usr/bin/id" ];
        }
      ];
    };
  })

  # --- Invalid cases (both reject) ---
  (mkCase {
    name = "invalid-unknown-default";
    config = {
      defaults.bogus_option = true;
    };
    rawText = "Defaults bogus_option\n";
  })
  (mkCase {
    name = "invalid-flag-with-value";
    config = {
      defaults.pwfeedback = "yes";
    };
    rawText = "Defaults pwfeedback=yes\n";
  })
  (mkCase {
    name = "invalid-non-negatable-default";
    config = {
      defaults.passwd_tries = false;
    };
    rawText = "Defaults !passwd_tries\n";
  })
  (mkCase {
    name = "invalid-plus-op-on-non-list";
    config = {
      defaults.passwd_tries.add = [ "1" ];
    };
    rawText = "Defaults passwd_tries+=1\n";
  })
  (mkCase {
    name = "invalid-negative-uint";
    config = {
      defaults.passwd_tries = -1;
    };
    rawText = "Defaults passwd_tries=-1\n";
  })
  (mkCase {
    name = "invalid-octal-mode";
    config = {
      defaults.umask = "0999";
    };
    rawText = "Defaults umask=0999\n";
  })
  (mkCase {
    name = "invalid-syslog-facility";
    config = {
      defaults.syslog = "notafacility";
    };
    rawText = "Defaults syslog=notafacility\n";
  })
  (mkCase {
    name = "invalid-syslog-priority";
    config = {
      defaults.syslog_goodpri = "notapri";
    };
    rawText = "Defaults syslog_goodpri=notapri\n";
  })
  (mkCase {
    name = "invalid-tuple-value";
    config = {
      defaults.lecture = "sometimes";
    };
    rawText = "Defaults lecture=sometimes\n";
  })
  (mkCase {
    name = "invalid-timespec";
    config = {
      defaults.timestamp_timeout = "abc";
    };
    rawText = "Defaults timestamp_timeout=abc\n";
  })
  (mkCase {
    name = "invalid-timeout";
    config = {
      defaults.command_timeout = "5x";
    };
    rawText = "Defaults command_timeout=5x\n";
  })
  (mkCase {
    name = "invalid-rlimit";
    config = {
      defaults.rlimit_nofile = "unlimited";
    };
    rawText = "Defaults rlimit_nofile=unlimited\n";
  })
  (mkCase {
    name = "invalid-empty-string";
    config = {
      defaults.badpass_message = "";
    };
    rawText = ''Defaults badpass_message=""'' + "\n";
  })
  (mkCase {
    name = "invalid-relative-path";
    config = {
      defaults.logfile = "var/log/sudo.log";
    };
    rawText = "Defaults logfile=var/log/sudo.log\n";
  })
  (mkCase {
    name = "invalid-lowercase-alias";
    config = {
      aliases.users.admins = [ "alice" ];
    };
    rawText = "User_Alias admins = alice\n";
  })
  (mkCase {
    name = "invalid-undef-user-alias";
    config = {
      rules = [
        {
          users = [ "UNDEF_USER" ];
          commands = [ "ALL" ];
        }
      ];
    };
    rawText = "UNDEF_USER ALL = (ALL) ALL\n";
  })
  (mkCase {
    name = "invalid-undef-host-alias";
    config = {
      rules = [
        {
          users = [ "alice" ];
          hosts = [ "UNDEF_HOST" ];
          commands = [ "ALL" ];
        }
      ];
    };
    rawText = "alice UNDEF_HOST = (ALL) ALL\n";
  })
  (mkCase {
    name = "invalid-undef-runas-alias";
    config = {
      rules = [
        {
          users = [ "alice" ];
          runAs = "UNDEF_RUNAS";
          commands = [ "ALL" ];
        }
      ];
    };
    rawText = "alice ALL = (UNDEF_RUNAS) ALL\n";
  })
  (mkCase {
    name = "invalid-undef-cmnd-alias";
    config = {
      rules = [
        {
          users = [ "alice" ];
          commands = [ "UNDEF_CMND" ];
        }
      ];
    };
    rawText = "alice ALL = (ALL) UNDEF_CMND\n";
  })
  (mkCase {
    name = "invalid-alias-cycle";
    config = {
      aliases.users = {
        A = [ "B" ];
        B = [ "A" ];
      };
      rules = [
        {
          users = [ "A" ];
          commands = [ "ALL" ];
        }
      ];
    };
    rawText = ''
      User_Alias A = B
      User_Alias B = A
      A ALL = (ALL) ALL
    '';
  })
  (mkCase {
    name = "invalid-unknown-tag";
    config = {
      rules = [
        {
          users = [ "alice" ];
          tags = [ "BOGUSTAG" ];
          commands = [ "/bin/true" ];
        }
      ];
    };
    rawText = "alice ALL = (ALL) BOGUSTAG: /bin/true\n";
  })
]
