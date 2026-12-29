# Example developer gitconfig with aliases, URL rewrites, colors, and conditional includes.
{
  settings = {
    user = {
      name = "Jane Doe";
      email = "jane@example.com";
      signingKey = "~/.ssh/id_ed25519";
    };

    init.defaultBranch = "main";

    core = {
      editor = "hx";
      compression = 9;
      preloadIndex = true;
      bigFileThreshold = "512m";
    };

    commit = {
      verbose = true;
      gpgSign = true;
    };

    tag = {
      gpgSign = true;
      sort = "-taggerdate";
    };

    gpg.format = "ssh";

    branch.sort = "-committerdate";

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

    diff = {
      algorithm = "histogram";
      colorMoved = "default";
    };

    merge.conflictStyle = "zdiff3";

    fetch.fsckObjects = true;
    receive.fsckObjects = true;
    transfer.fsckObjects = true;

    color = {
      ui = "auto";
      diff = {
        meta = "yellow bold";
        frag = "magenta bold";
        old = "red";
        new = "green";
      };
    };

    alias = {
      st = "status -sb";
      co = "checkout";
      lg = "log --graph --oneline --decorate";
    };

    url."ssh://git@github.com/".insteadOf = [
      "gh:"
      "https://github.com/"
    ];

    credential = {
      helper = [
        "cache --timeout 21600"
        "oauth"
      ];
    };
  };

  includes = [ "~/.gitconfig.local" ];

  includeIf = [
    {
      condition = "gitdir:~/work/";
      path = "~/.gitconfig-work";
    }
    {
      condition = "onbranch:release/*";
      path = "~/.gitconfig-release";
    }
  ];
}
