# Pure Nix evaluation tests for typed-openssh.nix.
{
  lib,
  pkgs ? null,
}:
let
  ssh = import ../lib { inherit lib; };
  ssh96 = ssh.forVersion "9.6";
  ssh98 = ssh.forVersion "9.8";
  ssh99 = ssh.forVersion "9.9";
  ssh100 = ssh.forVersion "10.0";
  ssh102 = ssh.forVersion "10.2";

  errorsOf = cfg: (ssh.checkConfig cfg).errors;
  warningsOf = cfg: (ssh.checkConfig cfg).warnings;

  tests = {
    testEveryParserHasAValidator = {
      expr = lib.genAttrs ssh.supportedVersions (v: (ssh.forVersion v).schema.missing);
      expected = lib.genAttrs ssh.supportedVersions (_: [ ]);
    };

    testRenderingAndCanonicalization = {
      expr =
        (ssh.mkConfig {
          settings = {
            port = [
              22
              2222
            ];
            permitrootlogin = "no";
            passwordauthentication = false;
            Banner = null;
            Ciphers = [
              "chacha20-poly1305@openssh.com"
              "aes256-gcm@openssh.com"
            ];
            Subsystem.sftp = "internal-sftp";
          };
          matchBlocks = [
            {
              match = {
                user = [
                  "alice"
                  "bob"
                ];
                address = "10.0.0.0/8";
              };
              settings = {
                allowtcpforwarding = "local";
                x11forwarding = false;
              };
            }
          ];
        }).text;
      expected = ''
        Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com
        PasswordAuthentication no
        PermitRootLogin no
        Port 22
        Port 2222
        Subsystem sftp internal-sftp

        Match Address 10.0.0.0/8 User alice,bob
          AllowTcpForwarding local
          X11Forwarding no
      '';
    };

    testCaseCollisionRejected = {
      expr = errorsOf {
        Port = 22;
        port = 2222;
      };
      expected = [ "port: duplicates `Port` (OpenSSH directives are case-insensitive)" ];
    };

    testTyposDidYouMean = {
      expr = errorsOf {
        PermitRotLogin = "no";
        PasswrodAuthentication = false;
        LogLevel = "VERBOS";
        PermitRootLogin = "prohibit-pasword";
      };
      expected = [
        "LogLevel: `VERBOS`: expected one of QUIET, FATAL, ERROR, INFO, VERBOSE, DEBUG, DEBUG1, DEBUG2, DEBUG3; did you mean `VERBOSE`?"
        "PasswrodAuthentication: unknown directive; did you mean `PasswordAuthentication`?"
        "PermitRootLogin: `prohibit-pasword`: expected one of yes, prohibit-password, without-password, forced-commands-only, no; did you mean `prohibit-password`?"
        "PermitRotLogin: unknown directive; did you mean `PermitRootLogin`?"
      ];
    };

    testInvalidValues = {
      expr = errorsOf {
        Port = 70000;
        PasswordAuthentication = "maybe";
        LoginGraceTime = "5x";
        MaxStartups = "50:30:10";
        PerSourceNetBlockSize = "33:128";
        PerSourcePenalties = "bogus:5s";
        ListenAddress = "[::1]:99999";
        RequiredRSASize = -1;
        ChannelTimeout = "session=5x";
        Subsystem = "sftp relative/sftp-server";
        Banner = "line1\nPermitRootLogin yes";
      };
      expected = [
        "Banner: `line1\nPermitRootLogin yes`: contains a newline, which would end the directive"
        "ChannelTimeout: `session=5x`: expected a duration such as 60, 5m, 1h30m, or 2d"
        "ListenAddress: `[::1]:99999`: invalid port `99999` (expected 1..65535)"
        "LoginGraceTime: `5x`: expected a duration such as 60, 5m, 1h30m, or 2d"
        "MaxStartups: `50:30:10`: full threshold (10) must be >= start (50)"
        "PasswordAuthentication: `maybe`: expected `yes` or `no`"
        "PerSourceNetBlockSize: `33:128`: expected an integer from 0 to 32"
        "PerSourcePenalties: `bogus:5s`: unknown penalty key `bogus`"
        "Port: `70000`: expected an integer from 1 to 65535"
        "RequiredRSASize: `-1`: expected an integer from 0 to 16384"
        "Subsystem: `sftp relative/sftp-server`: subsystem command must be `internal-sftp` or an absolute path, got `relative/sftp-server`"
      ];
    };

    testSingleValueRejectsList = {
      expr = errorsOf {
        PermitRootLogin = [
          "no"
          "yes"
        ];
      };
      expected = [
        "PermitRootLogin: takes a single value, but got a list of 2 (OpenSSH uses first-wins)"
      ];
    };

    testAlgorithmModifiers = {
      expr = errorsOf {
        Ciphers = "-*cbc";
        MACs = "+hmac-sha2-256-etm@openssh.com";
        KexAlgorithms = "^mlkem768x25519-sha256,curve25519-sha256";
        HostKeyAlgorithms = "ssh-ed25519,ssh-mldsa44-ed25519";
      };
      expected = [ ];
    };

    testAlgorithmInvalidSuggestion = {
      expr = errorsOf {
        Ciphers = "aes256-gcm@openssh.co";
      };
      expected = [
        "Ciphers: `aes256-gcm@openssh.co`: unknown cipher `aes256-gcm@openssh.co`; did you mean `aes256-gcm@openssh.com`?"
      ];
    };

    testMatchBlockValidConditions = {
      expr = errorsOf {
        settings.PermitRootLogin = "no";
        matchBlocks = [
          {
            match = "User !root Group wheel Address 10.0.0.0/8,!10.0.0.1 LocalPort 22,2222";
            settings.AllowTcpForwarding = "yes";
          }
          {
            match = "Invalid-User";
            settings.RefuseConnection = true;
          }
          {
            match = "Version OpenSSH_*";
            settings.LogLevel = "VERBOSE";
          }
          {
            match = "All";
            settings.X11Forwarding = false;
          }
        ];
      };
      expected = [ ];
    };

    testMatchBlockInvalidConditions = {
      expr = errorsOf {
        matchBlocks = [
          {
            match = "All User alice";
            settings.X11Forwarding = false;
          }
          {
            match = "!All";
            settings.X11Forwarding = false;
          }
          {
            match = "Usre alice";
            settings.X11Forwarding = false;
          }
          {
            match = "LocalPort 99999";
            settings.X11Forwarding = false;
          }
        ];
      };
      expected = [
        "Match #1: `Match All` cannot be combined with other criteria"
        "Match #2: negation `!` belongs on the pattern argument, not the Match criterion `!All` (e.g. write `User !root`, not `!User root`)"
        "Match #3: unknown Match criterion `Usre`; did you mean `User`?"
        "Match #4: invalid port `99999` in `Match LocalPort` (expected 1..65535 or `*`)"
      ];
    };

    testMatchDisallowedDirectives = {
      expr = errorsOf {
        matchBlocks = [
          {
            match = "User alice";
            settings = {
              Port = 2222;
              ListenAddress = "0.0.0.0";
              HostKey = "/etc/ssh/ssh_host_ed25519_key";
              PidFile = "/run/sshd.pid";
              UsePAM = true;
              Ciphers = "aes256-gcm@openssh.com";
            };
          }
        ];
      };
      expected = [
        "Match User alice: Ciphers: not allowed within a Match block"
        "Match User alice: HostKey: not allowed within a Match block"
        "Match User alice: ListenAddress: not allowed within a Match block"
        "Match User alice: PidFile: not allowed within a Match block"
        "Match User alice: Port: not allowed within a Match block"
        "Match User alice: UsePAM: not allowed within a Match block"
      ];
    };

    testVersionIntroducedIn = {
      expr = {
        penalties96 = (ssh96.checkConfig { PerSourcePenalties = "no"; }).errors;
        refuse98 = (ssh98.checkConfig { RefuseConnection = true; }).errors;
        invalidUser98 =
          (ssh98.checkConfig {
            matchBlocks = [
              {
                match = "Invalid-User";
                settings.PermitTTY = false;
              }
            ];
          }).errors;
        authPath99 = (ssh99.checkConfig { SshdAuthPath = "/usr/libexec/sshd-auth"; }).errors;
        matchVersion99 =
          (ssh99.checkConfig {
            matchBlocks = [
              {
                match = "Version OpenSSH_*";
                settings.LogLevel = "INFO";
              }
            ];
          }).errors;
        warnWeak100 = (ssh100.checkConfig { WarnWeakCrypto = true; }).errors;
        agentSocket102 = (ssh102.checkConfig { AgentSocketPath = "user:.ssh/agent"; }).errors;
        subsystemMatch96 =
          (ssh96.checkConfig {
            matchBlocks = [
              {
                match = "User alice";
                settings.Subsystem = "sftp internal-sftp";
              }
            ];
          }).errors;
      };
      expected = {
        penalties96 = [
          "PerSourcePenalties: needs OpenSSH 9.8 or later (validating against 9.6)"
        ];
        refuse98 = [
          "RefuseConnection: needs OpenSSH 9.9 or later (validating against 9.8)"
        ];
        invalidUser98 = [
          "Match #1: Match criterion `Invalid-User` needs OpenSSH 9.9 or later (validating against 9.8)"
        ];
        authPath99 = [
          "SshdAuthPath: needs OpenSSH 10.0 or later (validating against 9.9)"
        ];
        matchVersion99 = [
          "Match #1: Match criterion `Version` needs OpenSSH 10.0 or later (validating against 9.9)"
        ];
        warnWeak100 = [
          "WarnWeakCrypto: needs OpenSSH 10.2 or later (validating against 10.0)"
        ];
        agentSocket102 = [
          "AgentSocketPath: needs OpenSSH 10.6 or later (validating against 10.2)"
        ];
        subsystemMatch96 = [
          "Match User alice: Subsystem: not allowed within a Match block"
        ];
      };
    };

    testVersionAlgorithmDifferences = {
      expr = {
        dsaIn99 = (ssh99.checkConfig { HostKeyAlgorithms = "ssh-dss"; }).errors;
        dsaIn100 = (ssh100.checkConfig { HostKeyAlgorithms = "ssh-dss"; }).errors != [ ];
        mldsaIn102 = (ssh102.checkConfig { HostKeyAlgorithms = "ssh-mldsa44-ed25519"; }).errors != [ ];
        mldsaIn106 = (ssh.checkConfig { HostKeyAlgorithms = "ssh-mldsa44-ed25519"; }).errors;
      };
      expected = {
        dsaIn99 = [ ];
        dsaIn100 = true;
        mldsaIn102 = true;
        mldsaIn106 = [ ];
      };
    };

    testWholeConfigErrors = {
      expr = errorsOf {
        Port = [
          22
          22
        ];
        ListenAddress = [
          "0.0.0.0:22"
          "0.0.0.0:22"
        ];
        AuthorizedKeysCommand = "/usr/bin/fetch-keys";
      };
      expected = [
        "duplicate Port `22`"
        "duplicate ListenAddress `0.0.0.0:22`"
        "AuthorizedKeysCommand is set without AuthorizedKeysCommandUser"
      ];
    };

    testWholeConfigWarnings = {
      expr = warningsOf {
        settings = {
          PermitRootLogin = "yes";
          PasswordAuthentication = true;
          PermitEmptyPasswords = true;
          ChrootDirectory = "/srv/sftp";
          Subsystem = "sftp /usr/libexec/sftp-server";
        };
        matchBlocks = [
          {
            match = "All";
            settings.X11Forwarding = false;
          }
          {
            match = "User alice";
            settings.X11Forwarding = true;
          }
        ];
      };
      expected = [
        "Match `User alice` appears after `Match All`; directives already set in `Match All` will shadow it (first-match-wins)"
        "ChrootDirectory is configured while `Subsystem sftp` does not use `internal-sftp`; chrooted SFTP sessions may fail"
        "PermitRootLogin is `yes` with PasswordAuthentication enabled; consider `prohibit-password` or `no`"
        "PermitEmptyPasswords is enabled alongside password authentication"
      ];
    };

    testModuleSystemMergeAndAssertions = {
      expr =
        let
          ev = ssh.evalConfig {
            modules = [
              {
                settings.Port = 22;
                settings.PermitRootLogin = "no";
              }
              {
                settings.PasswordAuthentication = false;
                matchBlocks = [
                  {
                    match = "User deploy";
                    settings.AllowTcpForwarding = "no";
                  }
                ];
              }
            ];
          };
          failed =
            (lib.evalModules {
              modules = [
                ssh.module
                {
                  settings.Port = 22;
                  assertions = [
                    {
                      assertion = false;
                      message = "must disable password auth";
                    }
                  ];
                }
              ];
            }).config.problems.assertions;
        in
        {
          inherit (ev) text;
          inherit failed;
        };
      expected = {
        text = ''
          PasswordAuthentication no
          PermitRootLogin no
          Port 22

          Match User deploy
            AllowTcpForwarding no
        '';
        failed = [ "must disable password auth" ];
      };
    };

    testQuotingPathsAndSetEnv = {
      expr =
        let
          r = ssh.checkConfig {
            ChrootDirectory = "/srv/my chroot";
            AuthorizedKeysFile = [
              "/etc/ssh/my keys/%u"
              ".ssh/authorized_keys"
            ];
            SetEnv = {
              FOO = "bar";
              GREETING = "hello world";
            };
          };
          rList = ssh.checkConfig {
            SetEnv = [ "FOO=hello world" ];
          };
          merged = ssh.evalConfig {
            modules = [
              {
                settings.AllowUsers = [
                  "root"
                  "alice"
                ];
              }
              {
                settings.AllowUsers = [
                  "bob"
                  "alice"
                ];
              }
            ];
          };
        in
        {
          errors = r.errors ++ rList.errors;
          inherit (r) text;
          listText = rList.text;
          mergedUsers = lib.sort lib.lessThan merged.settings.AllowUsers;
        };
      expected = {
        errors = [ ];
        text = ''
          AuthorizedKeysFile "/etc/ssh/my keys/%u" .ssh/authorized_keys
          ChrootDirectory "/srv/my chroot"
          SetEnv FOO=bar
          SetEnv "GREETING=hello world"
        '';
        listText = "SetEnv \"FOO=hello world\"\n";
        mergedUsers = [
          "alice"
          "bob"
          "root"
        ];
      };
    };

    testForOpenSSHVersionMapping = {
      expr = {
        exact = (ssh.forOpenSSH { version = "10.6p2"; }).version;
        older = (ssh.forOpenSSH { version = "9.9p1"; }).version;
        fallback = (ssh.forOpenSSH { version = "10.1p1"; }).version;
      };
      expected = {
        exact = "10.6";
        older = "9.9";
        fallback = "10.0";
      };
    };

    testExamplesValid = {
      expr =
        let
          h = ssh.checkConfig (import ../examples/hardened.nix);
          j = ssh.checkConfig (import ../examples/jumphost.nix);
        in
        {
          hardenedErrors = h.errors;
          hardenedWarnings = h.warnings;
          jumphostErrors = j.errors;
          jumphostWarnings = j.warnings;
        };
      expected = {
        hardenedErrors = [ ];
        hardenedWarnings = [ ];
        jumphostErrors = [ ];
        jumphostWarnings = [ ];
      };
    };

    testNixosModuleIntegration = {
      expr =
        let
          eval = lib.evalModules {
            modules = [
              # Minimal stub of NixOS services.openssh options.
              {
                options.services.openssh = {
                  enable = lib.mkOption {
                    type = lib.types.bool;
                    default = false;
                  };
                  package = lib.mkOption {
                    type = lib.types.raw;
                    default = {
                      version = "10.6p2";
                    };
                  };
                  settings = lib.mkOption {
                    type = lib.types.attrsOf (
                      lib.types.nullOr (
                        lib.types.oneOf [
                          lib.types.bool
                          lib.types.int
                          lib.types.str
                          (lib.types.listOf lib.types.str)
                        ]
                      )
                    );
                    default = { };
                  };
                  extraConfig = lib.mkOption {
                    type = lib.types.lines;
                    default = "";
                  };
                };
                config._module.args.pkgs = pkgs;
              }
              ../nixos/module.nix
              {
                typed.openssh = {
                  settings = {
                    PermitRootLogin = "no";
                    PasswordAuthentication = false;
                  };
                  matchBlocks = [
                    {
                      match = "Invalid-User";
                      settings.RefuseConnection = true;
                    }
                  ];
                };
              }
            ];
          };
        in
        {
          inherit (eval.config.services.openssh) settings extraConfig;
        };
      expected = {
        settings = {
          PermitRootLogin = "no";
          PasswordAuthentication = false;
        };
        extraConfig = ''
          Match Invalid-User
            RefuseConnection yes
        '';
      };
    };
  };
in
lib.debug.runTests tests
