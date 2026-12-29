# Pure Nix evaluation tests for typed-gitconfig.nix.
# Returns a list of failed test names; empty list means all tests passed.
{ lib, pkgs }:
let
  gc = import ../lib { inherit lib; };

  hasError = substr: res: lib.any (e: lib.hasInfix substr e) res.errors;
  hasWarning = substr: res: lib.any (w: lib.hasInfix substr w) res.warnings;

  tests = {
    # --- Schema completeness ------------------------------------------------
    schema-versions-nonempty = gc.supportedVersions != [ ];
    schema-missing-empty = gc.schema.missing == [ ];
    for-git-resolves = (gc.forGit pkgs.git).version == gc.version;
    for-git-future-clamps =
      (gc.forGit { version = "9.99.0"; }).version == lib.last gc.supportedVersions;

    # --- Basic nested attrsets & rendering ----------------------------------
    basic-valid =
      let
        r = gc.checkConfig {
          settings = {
            user = {
              name = "Jane Doe";
              email = "jane@example.com";
            };
            core = {
              editor = "hx";
              compression = 9;
              preloadIndex = true;
              bigFileThreshold = "512m";
            };
            init.defaultBranch = "main";
            diff.algorithm = "histogram";
            merge.conflictStyle = "zdiff3";
            url."ssh://git@github.com/".insteadOf = "https://github.com/";
            alias.st = "status -sb";
          };
        };
      in
      r.errors == [ ]
      && r.warnings == [ ]
      && lib.hasInfix "[core]\n" r.text
      && lib.hasInfix "\teditor = hx\n" r.text
      && lib.hasInfix "\tcompression = 9\n" r.text
      && lib.hasInfix "\tpreloadIndex = true\n" r.text
      && lib.hasInfix "[url \"ssh://git@github.com/\"]\n" r.text
      && lib.hasInfix "\tinsteadOf = https://github.com/\n" r.text
      && lib.hasInfix "[alias]\n\tst = status -sb\n" r.text;

    raw-attrset-input =
      let
        r = gc.checkConfig {
          core.editor = "hx";
          init.defaultBranch = "main";
        };
      in
      r.errors == [ ] && lib.hasInfix "\teditor = hx\n" r.text;

    # --- Multi-valued keys (lists) ------------------------------------------
    multi-valued-lists =
      let
        r = gc.checkConfig {
          settings = {
            credential.helper = [
              "cache --timeout 21600"
              "oauth"
              "!gh auth git-credential"
            ];
            url."ssh://git@github.com/".insteadOf = [
              "gh:"
              "https://github.com/"
            ];
          };
        };
      in
      r.errors == [ ]
      && lib.hasInfix "\thelper = cache --timeout 21600\n" r.text
      && lib.hasInfix "\thelper = oauth\n" r.text
      && lib.hasInfix "\thelper = !gh auth git-credential\n" r.text
      && lib.hasInfix "\tinsteadOf = gh:\n" r.text
      && lib.hasInfix "\tinsteadOf = https://github.com/\n" r.text;

    # --- Case-insensitive lookup & duplicate detection ----------------------
    case-insensitive-lookup =
      let
        r = gc.checkConfig {
          Core.preloadindex = true;
          DIFF.ALGORITHM = "Histogram";
        };
      in
      r.errors == [ ];

    case-duplicate-section = hasError "duplicate section names differing only by case" (
      gc.checkConfig {
        core.editor = "hx";
        Core.fileMode = true;
      }
    );

    case-duplicate-key = hasError "duplicate keys in `core` differing only by case" (
      gc.checkConfig {
        core = {
          fileMode = true;
          filemode = false;
        };
      }
    );

    # --- Unknown keys & did-you-mean suggestions ----------------------------
    unknown-key-did-you-mean = hasError "did you mean `core.editor`" (
      gc.checkConfig {
        core.editr = "hx";
      }
    );

    unknown-subsection-key-did-you-mean = hasError "did you mean `url.*.insteadOf`" (
      gc.checkConfig {
        url."ssh://git@github.com/".insteadOff = "gh:";
      }
    );

    unknown-color-slot = hasError "unknown slot `metaa` for `color.diff`" (
      gc.checkConfig {
        color.diff.metaa = "yellow bold";
      }
    );

    # --- Syntax errors (section/key names, depth, newlines) -----------------
    invalid-section-underscore = hasError "invalid section name" (
      gc.checkConfig {
        my_section.foo = "bar";
      }
    );

    invalid-key-digit-start = hasError "invalid key name" (
      gc.checkConfig {
        alias."1st" = "status";
      }
    );

    four-level-nesting-rejected = hasError "only supports 2 or 3 levels" (
      gc.checkConfig {
        url."ssh://git@github.com/".nested.insteadOf = "gh:";
      }
    );

    newline-smuggling-value = hasError "contains a newline" (
      gc.checkConfig {
        core.editor = "hx\n[alias]\n\tpwn = !id";
      }
    );

    newline-smuggling-subsection = hasError "contains a newline" (
      gc.checkConfig {
        url."ssh://example.com\n[core]".insteadOf = "ex:";
      }
    );

    # --- Value type validation ----------------------------------------------
    bool-valid-variants =
      (gc.checkConfig {
        core = {
          fileMode = true;
          bare = "false";
          ignoreCase = "yes";
          symlinks = "off";
          trustctime = "1";
        };
      }).errors == [ ];

    bool-invalid = hasError "expected a boolean" (
      gc.checkConfig {
        core.fileMode = "maybe";
      }
    );

    int-and-size-suffixes =
      (gc.checkConfig {
        core = {
          compression = -1;
          bigFileThreshold = "512m";
          deltaBaseCacheLimit = "1G";
          packedGitWindowSize = "64k";
        };
        http.postBuffer = "100M";
      }).errors == [ ];

    int-out-of-range-high = hasError "exceeds maximum 9" (
      gc.checkConfig {
        core.compression = 10;
      }
    );

    int-out-of-range-low = hasError "below minimum -1" (
      gc.checkConfig {
        core.compression = -2;
      }
    );

    size-negative-rejected = hasError "size must not be negative" (
      gc.checkConfig {
        http.postBuffer = "-10m";
      }
    );

    int-invalid-suffix = hasError "expected an integer" (
      gc.checkConfig {
        core.compression = "5x";
      }
    );

    enum-invalid-did-you-mean = hasError "did you mean `histogram`" (
      gc.checkConfig {
        diff.algorithm = "histogrm";
      }
    );

    bool-or-enum-valid =
      (gc.checkConfig {
        color.ui = "auto";
        pull.rebase = "merges";
        branch.autoSetupMerge = "simple";
        core.autocrlf = "input";
      }).errors == [ ];

    bool-or-enum-invalid = hasError "expected a boolean or one of" (
      gc.checkConfig {
        pull.rebase = "bogus";
      }
    );

    color-valid =
      (gc.checkConfig {
        color.diff = {
          meta = "yellow bold";
          frag = "magenta ul";
          old = "#ff0000 black dim";
          new = "231 22 nobold";
          context = "normal";
          whitespace = "reset";
        };
      }).errors == [ ];

    color-invalid-token = hasError "invalid color token" (
      gc.checkConfig {
        color.diff.meta = "chartreuse";
      }
    );

    color-too-many-colors = hasError "at most 2 colors" (
      gc.checkConfig {
        color.diff.meta = "red green blue";
      }
    );

    path-empty-rejected = hasError "path must not be empty" (
      gc.checkConfig {
        include.path = "";
      }
    );

    # --- Subsection wildcards & inheritance ---------------------------------
    subsection-wildcards-valid =
      (gc.checkConfig {
        branch.main = {
          remote = "origin";
          merge = "refs/heads/main";
          rebase = "merges";
        };
        remote.origin = {
          url = "ssh://git@github.com/org/repo.git";
          prune = true;
        };
        difftool.difftastic.cmd = "difft $LOCAL $REMOTE";
        filter.lfs = {
          clean = "git-lfs clean -- %f";
          smudge = "git-lfs smudge -- %f";
          process = "git-lfs filter-process";
          required = true;
        };
        alias."my alias".command = "status";
        http."https://example.com".postBuffer = "64m";
        credential."https://git.example.com" = {
          helper = "oauth";
          oauthClientId = "abc-123";
        };
      }).errors == [ ];

    http-subsection-unknown-key-rejected = hasError "unknown key `bogusKey`" (
      gc.checkConfig {
        http."https://example.com".bogusKey = "1";
      }
    );

    http-subsection-type-checked = hasError "expected a boolean" (
      gc.checkConfig {
        http."https://example.com".sslVerify = "notabool";
      }
    );

    # --- includes & includeIf -----------------------------------------------
    includes-and-includeif-valid =
      let
        r = gc.checkConfig {
          settings.core.editor = "hx";
          includes = [ "~/.gitconfig.local" ];
          includeIf = [
            {
              condition = "gitdir:~/work/";
              path = "~/.gitconfig-work";
            }
            {
              condition = "onbranch:main";
              path = "~/.gitconfig-main";
            }
            {
              condition = "hasconfig:remote.*.url:https://example.com/**";
              path = "~/.gitconfig-ex";
            }
          ];
        };
      in
      r.errors == [ ]
      && lib.hasInfix "[include]\n\tpath = ~/.gitconfig.local\n" r.text
      && lib.hasInfix "[includeIf \"gitdir:~/work/\"]\n\tpath = ~/.gitconfig-work\n" r.text
      && lib.hasInfix "[includeIf \"onbranch:main\"]\n\tpath = ~/.gitconfig-main\n" r.text;

    includeif-invalid-condition = hasError "invalid includeIf condition" (
      gc.checkConfig {
        includeIf = [
          {
            condition = "bogus:foo";
            path = "~/.gitconfig-foo";
          }
        ];
      }
    );

    includeif-in-settings-validated = hasError "invalid includeIf condition" (
      gc.checkConfig {
        includeIf."badcond:foo".path = "~/.gitconfig-foo";
      }
    );

    # --- Warnings (deprecated keys, http.sslVerify = false) -----------------
    deprecated-key-warns = hasWarning "is deprecated" (
      gc.checkConfig {
        add.ignore-errors = true;
      }
    );

    http-sslverify-false-warns = hasWarning "disables TLS certificate verification" (
      gc.checkConfig {
        http.sslVerify = false;
      }
    );

    http-url-sslverify-false-warns = hasWarning "disables TLS certificate verification" (
      gc.checkConfig {
        http."https://internal.example".sslVerify = false;
      }
    );

    push-default-matching-warns = hasWarning "legacy Git 1.x behavior" (
      gc.checkConfig {
        push.default = "matching";
      }
    );

    # --- Value & subsection quoting -----------------------------------------
    quoting-special-chars =
      let
        r = gc.checkConfig {
          alias.lg = "log --oneline # comment";
          user.name = "Jane \"J\" Doe";
        };
      in
      r.errors == [ ]
      && lib.hasInfix "\tlg = \"log --oneline # comment\"\n" r.text
      && lib.hasInfix "\tname = \"Jane \\\"J\\\" Doe\"\n" r.text;

    # --- Module system & file location tracking -----------------------------
    module-file-location-tracking =
      let
        eval = lib.evalModules {
          modules = [
            gc.module
            {
              _file = "/fake/git.nix";
              settings.core.compression = 99;
            }
          ];
        };
      in
      lib.length eval.config.problems.errors == 1
      && (lib.head eval.config.problems.errors).files == [ "/fake/git.nix" ];

    # --- NixOS module (`typed.gitconfig`) -----------------------------------
    nixos-module-with-programs-git =
      let
        stubNixos = {
          options.programs.git = {
            enable = lib.mkEnableOption "git";
            package = lib.mkOption {
              type = lib.types.raw;
              default = pkgs.git;
            };
            config = lib.mkOption {
              type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
              default = [ ];
            };
          };
          options.environment.etc = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
          };
        };
        eval = lib.evalModules {
          specialArgs = { inherit pkgs; };
          modules = [
            stubNixos
            ../nixos/module.nix
            {
              programs.git.enable = true;
              typed.gitconfig = {
                settings.core.editor = "hx";
                includes = [ "/etc/gitconfig.local" ];
              };
            }
          ];
        };
      in
      lib.length eval.config.programs.git.config == 2
      && (lib.head eval.config.programs.git.config).core.editor == "hx"
      && !(eval.config.environment.etc ? gitconfig);

    nixos-module-without-programs-git =
      let
        stubNixos = {
          options.programs.git = {
            enable = lib.mkEnableOption "git";
            package = lib.mkOption {
              type = lib.types.raw;
              default = pkgs.git;
            };
            config = lib.mkOption {
              type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
              default = [ ];
            };
          };
          options.environment.etc = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
          };
        };
        eval = lib.evalModules {
          specialArgs = { inherit pkgs; };
          modules = [
            stubNixos
            ../nixos/module.nix
            {
              typed.gitconfig.settings.core.editor = "hx";
            }
          ];
        };
      in
      eval.config.programs.git.config == [ ]
      && lib.hasInfix "\teditor = hx\n" eval.config.environment.etc.gitconfig.text;

    darwin-module-typed-gitconfig =
      let
        stubDarwin = {
          options.environment.etc = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
          };
        };
        eval = lib.evalModules {
          specialArgs = { inherit pkgs; };
          modules = [
            stubDarwin
            ../darwin/module.nix
            {
              typed.gitconfig.settings.init.defaultBranch = "main";
            }
          ];
        };
      in
      lib.hasInfix "\tdefaultBranch = main\n" eval.config.environment.etc.gitconfig.text;

    # --- Multi-module merging & mkDefault -----------------------------------
    module-merge-and-mkdefault =
      let
        e = gc.evalConfig {
          modules = [
            {
              settings = {
                core.editor = lib.mkDefault "vim";
                credential.helper = [ "cache" ];
                url."ssh://git@github.com/".insteadOf = [ "gh:" ];
              };
            }
            {
              settings = {
                core.editor = "hx";
                credential.helper = [ "oauth" ];
                url."ssh://git@github.com/".insteadOf = [ "https://github.com/" ];
              };
            }
          ];
        };
      in
      e.settings.core.editor == "hx"
      && lib.elem "cache" e.settings.credential.helper
      && lib.elem "oauth" e.settings.credential.helper
      && lib.elem "gh:" e.settings.url."ssh://git@github.com/".insteadOf
      && lib.elem "https://github.com/" e.settings.url."ssh://git@github.com/".insteadOf;

    # --- Real-world git/config + git/credentials shape ----------------------
    real-world-gitconfig-and-credentials =
      let
        mainRes = gc.checkConfig {
          user = {
            name = "jam";
            email = "git@example.com";
            signingkey = "~/.ssh/id_ed25519";
          };
          init.defaultBranch = "master";
          log.date = "iso";
          column.ui = "auto";
          alias.patch = "push rad HEAD:refs/patches";
          commit = {
            verbose = true;
            gpgSign = true;
          };
          status = {
            branch = true;
            showStash = true;
            showUntrackedFiles = "all";
          };
          push.autoSetupRemote = true;
          pull.rebase = true;
          rebase = {
            autoStash = true;
            missingCommitsCheck = "warn";
            updateRefs = true;
          };
          rerere.enabled = true;
          fetch.fsckObjects = true;
          receive.fsckObjects = true;
          transfer.fsckObjects = true;
          branch.sort = "-committerdate";
          tag = {
            sort = "-taggerdate";
            gpgSign = true;
          };
          core = {
            compression = 9;
            preloadindex = true;
            editor = "hx";
            longpaths = true;
            sshCommand = "ssh -i ~/.ssh/id_ed25519";
          };
          diff = {
            algorithm = "histogram";
            colorMoved = "default";
            external = "/nix/store/fake-difftastic/bin/difft";
            tool = "difftastic";
          };
          difftool.difftastic.cmd = "/nix/store/fake-difftastic/bin/difft $LOCAL $REMOTE";
          merge.conflictStyle = "zdiff3";
          gpg.format = "ssh";
          url."ssh://git@github.com/".insteadOf = "gh:";
          include.path = "credentials";
        };
        credsRes = gc.checkConfig {
          credential = {
            helper = [
              "cache --timeout 21600"
              "oauth"
              "oauth -device"
              "!gh auth git-credential"
            ];
            "https://git.example.com" = {
              oauthClientId = "a4792ccc-144e-407e-86c9-5e7d8d9c3269";
              oauthAuthURL = "/login/oauth/authorize";
              oauthTokenURL = "/login/oauth/access_token";
            };
          };
        };
      in
      mainRes.errors == [ ]
      && mainRes.warnings == [ ]
      && credsRes.errors == [ ]
      && credsRes.warnings == [ ];
  };
in
lib.attrNames (lib.filterAttrs (_: ok: !ok) tests)
