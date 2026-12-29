# NixOS module example using `typed.gitconfig`.
{
  programs.git.enable = true;

  typed.gitconfig = {
    settings = {
      init.defaultBranch = "main";
      core.editor = "hx";
      pull.rebase = true;
      merge.conflictStyle = "zdiff3";
      diff.algorithm = "histogram";
      transfer.fsckObjects = true;
      fetch.fsckObjects = true;
      receive.fsckObjects = true;
    };

    includeIf = [
      {
        condition = "gitdir:/srv/repos/";
        path = "/etc/gitconfig-srv";
      }
    ];
  };
}
