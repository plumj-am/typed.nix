# typed-gitconfig.nix

Eval-time validator and generator for Git configuration (`gitconfig`), backed by a schema extracted
from Git's `Documentation/config/` and verified at build time with
`git config --file <file> --list`.

## Features

- **Nested Nix attrsets & multi-valued keys**: supports 2-level (`core.editor = "hx"`), 3-level
  subsections (`url."ssh://git@github.com/".insteadOf = "gh:"`), and repeated list values
  (`credential.helper = [ "cache" "oauth" ]`).
- **Case-insensitive key lookup & spelling suggestions**: validates keys against Git's schema with
  did-you-mean suggestions and flags duplicate sections/keys differing only by case.
- **Type & syntax validation**: booleans, integers and `k`/`m`/`g` size suffixes (with min/max
  bounds), enums, Git color specs, paths, `includeIf` condition prefixes (`gitdir:`, `onbranch:`,
  `hasconfig:remote.*.url:`, `worktree:`), and section/key name syntax.
- **Wildcards & subsection inheritance**: handles `branch.<name>.*`, `remote.<name>.*`,
  `url.<base>.*`, `difftool.<tool>.*`, `filter.<driver>.*`, `alias.*`, `color.<section>.<slot>`,
  `http.<url>.*`, `credential.<url>.*`, and `includeIf.<cond>.path`.
- **High-signal warnings**: flags deprecated Git keys, `http.sslVerify = false`, and legacy
  `push.default = "matching"`.

## Usage

### NixOS

```nix
{
  imports = [ inputs.typed.nixosModules.gitconfig ];

  programs.git.enable = true;

  typed.gitconfig = {
    settings = {
      init.defaultBranch = "main";
      core.editor = "hx";
      pull.rebase = true;
      merge.conflictStyle = "zdiff3";
      url."ssh://git@github.com/".insteadOf = "gh:";
    };

    includeIf = [
      {
        condition = "gitdir:~/work/";
        path = "~/.gitconfig-work";
      }
    ];
  };
}
```

When `programs.git.enable = true`, validated settings are forwarded to `programs.git.config`.
Otherwise they are written directly to `environment.etc.gitconfig`.

### nix-darwin

```nix
{
  imports = [ inputs.typed.darwinModules.gitconfig ];

  typed.gitconfig.settings = {
    init.defaultBranch = "main";
    core.editor = "hx";
  };
}
```

### Standalone library

```nix
let
  gitconfig = inputs.typed.lib.gitconfig;
in
gitconfig.buildConfig {
  inherit pkgs;
  config = {
    settings.core.editor = "hx";
    settings.diff.algorithm = "histogram";
    includes = [ "~/.gitconfig.local" ];
  };
}
```

## Updating the schema

```sh
nu gitconfig/schema/update.nu --dry-run
nu gitconfig/schema/update.nu
```
