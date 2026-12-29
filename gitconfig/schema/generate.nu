#!/usr/bin/env nu
# Extract a Git configuration schema (`schema/git-<major>.<minor>.json`) from a
# Git source tree or tarball (`Documentation/config/*.adoc` or `*.txt`).

# Curated type, enum, range, multi-value, and deprecation overrides for common
# and nuanced Git configuration keys. Keys not listed here fall back to
# conservative heuristic inference from the AsciiDoc documentation.
def curated-keys []: nothing -> record {
  {
    # --- core ---
    "core.autocrlf": { type: "bool-or-enum", values: [ "input" ] }
    "core.bare": { type: "bool" }
    "core.bigFileThreshold": { type: "size" }
    "core.checkRoundtripEncoding": { type: "string" }
    "core.checkStat": { type: "enum", values: [ "default", "minimal" ] }
    "core.commentChar": { type: "string" }
    "core.commentString": { type: "string" }
    "core.commitGraph": { type: "bool" }
    "core.compression": { type: "int", min: -1, max: 9 }
    "core.createObject": { type: "enum", values: [ "link", "rename" ] }
    "core.deltaBaseCacheLimit": { type: "size" }
    "core.editor": { type: "command" }
    "core.eol": { type: "enum", values: [ "lf", "crlf", "native" ] }
    "core.excludesFile": { type: "path" }
    "core.fileMode": { type: "bool" }
    "core.fsmonitor": { type: "bool-or-string" }
    "core.fsmonitorHookVersion": { type: "int", min: 1, max: 2 }
    "core.fsync": { type: "string" }
    "core.fsyncMethod": { type: "enum", values: [ "fsync", "writeout-only", "batch" ] }
    "core.fsyncObjectFiles": { type: "bool-or-enum", values: [ "batch" ], deprecated: "use `core.fsync` instead" }
    "core.hideDotFiles": { type: "bool-or-enum", values: [ "dotGitOnly" ] }
    "core.hooksPath": { type: "path" }
    "core.ignoreCase": { type: "bool" }
    "core.logAllRefUpdates": { type: "bool-or-enum", values: [ "always" ] }
    "core.longpaths": { type: "bool" }
    "core.looseCompression": { type: "int", min: -1, max: 9 }
    "core.multiPackIndex": { type: "bool" }
    "core.packedGitLimit": { type: "size" }
    "core.packedGitWindowSize": { type: "size" }
    "core.pager": { type: "bool-or-string" }
    "core.precomposeUnicode": { type: "bool" }
    "core.preloadIndex": { type: "bool" }
    "core.protectHFS": { type: "bool" }
    "core.protectNTFS": { type: "bool" }
    "core.quotePath": { type: "bool" }
    "core.repositoryFormatVersion": { type: "int", min: 0 }
    "core.safecrlf": { type: "bool-or-enum", values: [ "warn" ] }
    "core.sharedRepository": { type: "bool-or-string" }
    "core.sparseCheckout": { type: "bool" }
    "core.sparseCheckoutCone": { type: "bool" }
    "core.splitIndex": { type: "bool" }
    "core.sshCommand": { type: "command" }
    "core.symlinks": { type: "bool" }
    "core.trustctime": { type: "bool" }
    "core.untrackedCache": { type: "bool-or-enum", values: [ "keep" ] }
    "core.warnAmbiguousRefs": { type: "bool" }
    "core.whitespace": { type: "string" }
    "core.worktree": { type: "path" }

    # --- user / author / committer ---
    "user.name": { type: "string" }
    "user.email": { type: "string" }
    "user.signingKey": { type: "string" }
    "user.useConfigOnly": { type: "bool" }

    # --- init ---
    "init.defaultBranch": { type: "string" }
    "init.defaultObjectFormat": { type: "enum", values: [ "sha1", "sha256" ] }
    "init.defaultRefFormat": { type: "enum", values: [ "files", "reftable" ] }
    "init.templateDir": { type: "path" }

    # --- commit / tag / gpg ---
    "commit.cleanup": { type: "enum", values: [ "strip", "whitespace", "verbatim", "scissors", "default" ] }
    "commit.gpgSign": { type: "bool" }
    "commit.status": { type: "bool" }
    "commit.template": { type: "path" }
    "commit.verbose": { type: "bool-or-int" }
    "tag.forceSignAnnotated": { type: "bool" }
    "tag.gpgSign": { type: "bool" }
    "tag.sort": { type: "string" }
    "gpg.format": { type: "enum", values: [ "openpgp", "x509", "ssh" ] }
    "gpg.minTrustLevel": { type: "enum", values: [ "undefined", "never", "marginal", "fully", "ultimate" ] }
    "gpg.program": { type: "command" }
    "gpg.ssh.allowedSignersFile": { type: "path" }
    "gpg.ssh.defaultKeyCommand": { type: "command" }
    "gpg.ssh.program": { type: "command" }
    "gpg.ssh.revocationFile": { type: "path" }

    # --- branch / checkout / status ---
    "branch.autoSetupMerge": { type: "bool-or-enum", values: [ "always", "inherit", "simple" ] }
    "branch.autoSetupRebase": { type: "enum", values: [ "never", "local", "remote", "always" ] }
    "branch.sort": { type: "string" }
    "checkout.defaultRemote": { type: "string" }
    "checkout.guess": { type: "bool" }
    "checkout.workers": { type: "int" }
    "status.aheadBehind": { type: "bool" }
    "status.branch": { type: "bool" }
    "status.relativePaths": { type: "bool" }
    "status.renames": { type: "bool-or-enum", values: [ "copies", "copy" ] }
    "status.short": { type: "bool" }
    "status.showStash": { type: "bool" }
    "status.showUntrackedFiles": { type: "enum", values: [ "no", "normal", "all" ] }
    "status.submoduleSummary": { type: "bool-or-int" }

    # --- push / pull / fetch / remote ---
    "push.autoSetupRemote": { type: "bool" }
    "push.default": { type: "enum", values: [ "nothing", "current", "upstream", "tracking", "simple", "matching" ] }
    "push.followTags": { type: "bool" }
    "push.gpgSign": { type: "bool-or-enum", values: [ "if-asked" ] }
    "push.negotiate": { type: "bool" }
    "push.recurseSubmodules": { type: "enum", values: [ "check", "on-demand", "only", "no" ] }
    "push.useForceIfIncludes": { type: "bool" }
    "pull.ff": { type: "bool-or-enum", values: [ "only" ] }
    "pull.rebase": { type: "bool-or-enum", values: [ "merges", "m", "interactive", "i" ] }
    "pull.twohead": { type: "string" }
    "fetch.all": { type: "bool" }
    "fetch.fsckObjects": { type: "bool" }
    "fetch.parallel": { type: "int", min: 0 }
    "fetch.prune": { type: "bool" }
    "fetch.pruneTags": { type: "bool" }
    "fetch.recurseSubmodules": { type: "bool-or-enum", values: [ "on-demand" ] }
    "fetch.showForcedUpdates": { type: "bool" }
    "fetch.writeCommitGraph": { type: "bool" }
    "receive.fsckObjects": { type: "bool" }
    "transfer.fsckObjects": { type: "bool" }

    # --- merge / rebase / rerere ---
    "merge.autoStash": { type: "bool" }
    "merge.conflictStyle": { type: "enum", values: [ "merge", "diff3", "zdiff3" ] }
    "merge.ff": { type: "bool-or-enum", values: [ "only" ] }
    "merge.guitool": { type: "string" }
    "merge.log": { type: "bool-or-int" }
    "merge.renames": { type: "bool-or-enum", values: [ "copies", "copy" ] }
    "merge.stat": { type: "bool" }
    "merge.tool": { type: "string" }
    "merge.verifySignatures": { type: "bool" }
    "rebase.abbreviateCommands": { type: "bool" }
    "rebase.autoSquash": { type: "bool" }
    "rebase.autoStash": { type: "bool" }
    "rebase.forkPoint": { type: "bool" }
    "rebase.missingCommitsCheck": { type: "enum", values: [ "ignore", "warn", "error" ] }
    "rebase.rebaseMerges": { type: "bool-or-enum", values: [ "rebase-cousins", "no-rebase-cousins" ] }
    "rebase.rescheduleFailedExec": { type: "bool" }
    "rebase.stat": { type: "bool" }
    "rebase.updateRefs": { type: "bool" }
    "rerere.autoUpdate": { type: "bool" }
    "rerere.enabled": { type: "bool" }

    # --- diff / difftool / log / column ---
    "diff.algorithm": { type: "enum", values: [ "myers", "default", "minimal", "patience", "histogram" ] }
    "diff.colorMoved": { type: "bool-or-enum", values: [ "no", "default", "plain", "blocks", "zebra", "dimmed-zebra", "dimmed_zebra" ] }
    "diff.colorMovedWS": { type: "string" }
    "diff.context": { type: "int", min: 0 }
    "diff.external": { type: "command" }
    "diff.guitool": { type: "string" }
    "diff.indentHeuristic": { type: "bool" }
    "diff.interHunkContext": { type: "int", min: 0 }
    "diff.mnemonicPrefix": { type: "bool" }
    "diff.noprefix": { type: "bool" }
    "diff.renames": { type: "bool-or-enum", values: [ "copies", "copy" ] }
    "diff.statGraphWidth": { type: "int", min: 1 }
    "diff.submodule": { type: "enum", values: [ "short", "log", "diff" ] }
    "diff.tool": { type: "string" }
    "diff.wsErrorHighlight": { type: "string" }
    "difftool.guiDefault": { type: "bool-or-enum", values: [ "auto" ] }
    "difftool.prompt": { type: "bool" }
    "difftool.trustExitCode": { type: "bool" }
    "log.abbrevCommit": { type: "bool" }
    "log.date": { type: "string" }
    "log.decorate": { type: "bool-or-enum", values: [ "short", "full", "auto", "no" ] }
    "log.follow": { type: "bool" }
    "log.graphColors": { type: "string" }
    "log.mailmap": { type: "bool" }
    "log.showRoot": { type: "bool" }
    "log.showSignature": { type: "bool" }
    "column.ui": { type: "string" }

    # --- color ---
    "color.advice": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }
    "color.advice.hint": { type: "color" }
    "color.blame.highlightRecent": { type: "string" }
    "color.blame.repeatedLines": { type: "color" }
    "color.branch": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }
    "color.diff": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }
    "color.grep": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }
    "color.interactive": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }
    "color.pager": { type: "bool" }
    "color.push": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }
    "color.remote": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }
    "color.showBranch": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }
    "color.status": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }
    "color.transport": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }
    "color.ui": { type: "bool-or-enum", values: [ "always", "never", "auto" ] }

    # --- http / credential / protocol / safe ---
    "http.cookieFile": { type: "path" }
    "http.delegation": { type: "enum", values: [ "none", "policy", "always" ] }
    "http.emptyAuth": { type: "bool-or-enum", values: [ "auto" ] }
    "http.extraHeader": { type: "string", multi: true }
    "http.followRedirects": { type: "bool-or-enum", values: [ "initial" ] }
    "http.lowSpeedLimit": { type: "int", min: 0 }
    "http.lowSpeedTime": { type: "int", min: 0 }
    "http.maxRequests": { type: "int", min: 1 }
    "http.postBuffer": { type: "size" }
    "http.proactiveAuth": { type: "enum", values: [ "basic", "auto", "none" ] }
    "http.proxy": { type: "string" }
    "http.proxyAuthMethod": { type: "enum", values: [ "anyauth", "basic", "digest", "negotiate", "ntlm" ] }
    "http.sslBackend": { type: "enum", values: [ "openssl", "schannel" ] }
    "http.sslCAInfo": { type: "path" }
    "http.sslCAPath": { type: "path" }
    "http.sslCert": { type: "path" }
    "http.sslCertPasswordProtected": { type: "bool" }
    "http.sslKey": { type: "path" }
    "http.sslTry": { type: "bool" }
    "http.sslVerify": { type: "bool" }
    "http.version": { type: "enum", values: [ "HTTP/2", "HTTP/1.1" ] }
    "credential.helper": { type: "string", multi: true }
    "credential.interactive": { type: "bool-or-enum", values: [ "never", "auto" ] }
    "credential.protectProtocol": { type: "bool" }
    "credential.sanitizePrompt": { type: "bool" }
    "credential.useHttpPath": { type: "bool" }
    "credential.username": { type: "string" }
    "credentialCache.ignoreSIGHUP": { type: "bool" }
    "credentialStore.lockTimeoutMS": { type: "int", min: -1 }
    "protocol.allow": { type: "enum", values: [ "always", "never", "user" ] }
    "protocol.version": { type: "enum", values: [ "0", "1", "2" ] }
    "safe.bareRepository": { type: "enum", values: [ "all", "explicit" ] }
    "safe.directory": { type: "path", multi: true }

    # --- gc / pack / maintenance / help / include ---
    "gc.auto": { type: "int", min: 0 }
    "gc.autoDetach": { type: "bool" }
    "gc.autoPackLimit": { type: "int", min: 0 }
    "gc.writeCommitGraph": { type: "bool" }
    "pack.compression": { type: "int", min: -1, max: 9 }
    "pack.depth": { type: "int", min: 0 }
    "pack.threads": { type: "int", min: 0 }
    "pack.window": { type: "int", min: 0 }
    "pack.windowMemory": { type: "size" }
    "pack.writeBitmaps": { type: "bool", deprecated: "use `repack.writeBitmaps` instead" }
    "repack.writeBitmaps": { type: "bool" }
    "help.autoCorrect": { type: "bool-or-string" }
    "help.format": { type: "enum", values: [ "man", "info", "web", "html" ] }
    "include.path": { type: "path", multi: true }
    "add.ignore-errors": { type: "bool", deprecated: "use `add.ignoreErrors` instead" }
    "add.ignoreErrors": { type: "bool" }
    "commitGraph.readChangedPaths": { type: "bool", deprecated: "use `commitGraph.changedPathsVersion` instead" }
    "sendemail.signedOffCc": { type: "bool", deprecated: "use `sendemail.signedOffByCc` instead" }
    "versionsort.prereleaseSuffix": { type: "string", multi: true, deprecated: "use `versionsort.suffix` instead" }
    "versionsort.suffix": { type: "string", multi: true }
    "extensions.objectFormat": { type: "enum", values: [ "sha1", "sha256" ] }
    "extensions.compatObjectFormat": { type: "enum", values: [ "sha1", "sha256" ] }
    "extensions.worktreeConfig": { type: "bool" }
    "extensions.preciousObjects": { type: "bool" }
    "extensions.relativeWorktrees": { type: "bool" }
  }
}

# Curated overrides and supplemental entries for `section.<subsec>.key` patterns.
def curated-subsection-patterns []: nothing -> record {
  {
    "alias.*.command": { type: "command" }
    "branch.*.deleteMerged": { type: "bool" }
    "branch.*.description": { type: "string" }
    "branch.*.merge": { type: "string", multi: true }
    "branch.*.mergeOptions": { type: "string" }
    "branch.*.pushRemote": { type: "string" }
    "branch.*.rebase": { type: "bool-or-enum", values: [ "merges", "m", "interactive", "i" ] }
    "branch.*.remote": { type: "string" }
    "diff.*.binary": { type: "bool" }
    "diff.*.cachetextconv": { type: "bool" }
    "diff.*.command": { type: "command" }
    "diff.*.textconv": { type: "command" }
    "diff.*.trustExitCode": { type: "bool" }
    "diff.*.wordRegex": { type: "string" }
    "diff.*.xfuncname": { type: "string" }
    "difftool.*.cmd": { type: "command" }
    "difftool.*.path": { type: "path" }
    "filter.*.clean": { type: "command" }
    "filter.*.process": { type: "command" }
    "filter.*.required": { type: "bool" }
    "filter.*.smudge": { type: "command" }
    "gpg.*.program": { type: "command" }
    "includeIf.*.path": { type: "path", multi: true }
    "maintenance.*.enabled": { type: "bool" }
    "maintenance.*.schedule": { type: "enum", values: [ "hourly", "daily", "weekly" ] }
    "merge.*.driver": { type: "command" }
    "merge.*.name": { type: "string" }
    "merge.*.recursive": { type: "string" }
    "mergetool.*.cmd": { type: "command" }
    "mergetool.*.hideResolved": { type: "bool" }
    "mergetool.*.path": { type: "path" }
    "mergetool.*.trustExitCode": { type: "bool" }
    "protocol.*.allow": { type: "enum", values: [ "always", "never", "user" ] }
    "remote.*.fetch": { type: "string", multi: true }
    "remote.*.followRemoteHEAD": { type: "string" }
    "remote.*.mirror": { type: "bool" }
    "remote.*.promisor": { type: "bool" }
    "remote.*.proxy": { type: "string" }
    "remote.*.proxyAuthMethod": { type: "enum", values: [ "anyauth", "basic", "digest", "negotiate", "ntlm" ] }
    "remote.*.prune": { type: "bool" }
    "remote.*.pruneTags": { type: "bool" }
    "remote.*.push": { type: "string", multi: true }
    "remote.*.pushurl": { type: "string", multi: true }
    "remote.*.receivepack": { type: "command" }
    "remote.*.serverOption": { type: "string", multi: true }
    "remote.*.skipDefaultUpdate": { type: "bool", deprecated: "use `remote.<name>.skipFetchAll` instead" }
    "remote.*.skipFetchAll": { type: "bool" }
    "remote.*.tagOpt": { type: "enum", values: [ "--tags", "--no-tags" ] }
    "remote.*.uploadpack": { type: "command" }
    "remote.*.url": { type: "string", multi: true }
    "submodule.*.active": { type: "bool" }
    "submodule.*.branch": { type: "string" }
    "submodule.*.fetchRecurseSubmodules": { type: "bool-or-enum", values: [ "on-demand" ] }
    "submodule.*.gitdir": { type: "path" }
    "submodule.*.ignore": { type: "enum", values: [ "all", "dirty", "untracked", "none" ] }
    "submodule.*.update": { type: "enum", values: [ "checkout", "rebase", "merge", "none" ] }
    "submodule.*.url": { type: "string" }
    "trailer.*.cmd": { type: "command" }
    "trailer.*.command": { type: "command", deprecated: "use `trailer.<key-alias>.cmd` instead" }
    "uploadpackfilter.*.allow": { type: "bool" }
    "url.*.insteadOf": { type: "string", multi: true }
    "url.*.pushInsteadOf": { type: "string", multi: true }
  }
}

# Fixed-subsection wildcards (e.g. `color.diff.<slot>`, `fetch.fsck.<msg-id>`).
def curated-fixed-subsection-wildcards []: nothing -> record {
  {
    "color.branch": {
      type: "color"
      slots: [ "current", "local", "remote", "upstream", "plain" ]
    }
    "color.decorate": {
      type: "color"
      slots: [ "branch", "remoteBranch", "tag", "stash", "HEAD", "grafted" ]
    }
    "color.diff": {
      type: "color"
      slots: [
        "context", "plain", "meta", "frag", "func", "old", "new", "commit",
        "whitespace", "oldMoved", "newMoved", "oldMovedDimmed",
        "oldMovedAlternative", "oldMovedAlternativeDimmed", "newMovedDimmed",
        "newMovedAlternative", "newMovedAlternativeDimmed",
        "contextDimmed", "oldDimmed", "newDimmed", "contextBold", "oldBold", "newBold"
      ]
    }
    "color.grep": {
      type: "color"
      slots: [
        "context", "filename", "function", "lineNumber", "column",
        "match", "matchContext", "matchSelected", "selected", "separator"
      ]
    }
    "color.interactive": {
      type: "color"
      slots: [ "prompt", "header", "help", "error" ]
    }
    "color.remote": {
      type: "color"
      slots: [ "hint", "warning", "success", "error" ]
    }
    "color.status": {
      type: "color"
      slots: [
        "header", "added", "updated", "changed", "untracked",
        "branch", "nobranch", "localBranch", "remoteBranch", "unmerged"
      ]
    }
    "fetch.fsck": { type: "enum", values: [ "ignore", "info", "warn", "error" ] }
    "receive.fsck": { type: "enum", values: [ "ignore", "info", "warn", "error" ] }
    "notes.rewrite": { type: "bool" }
  }
}

def curated-section-wildcards []: nothing -> record {
  {
    "alias": { type: "command" }
    "pager": { type: "bool-or-string" }
    "pretty": { type: "string" }
    "remotes": { type: "string" }
    "advice": { type: "bool" }
    "extensions": { type: "string" }
    "feature": { type: "bool" }
    "bundle": { type: "string" }
    "fsck": { type: "enum", values: [ "ignore", "info", "warn", "error" ] }
  }
}

def curated-inherit-subsections []: nothing -> record {
  {
    "http": { allowExtraKeys: false }
    "credential": { allowExtraKeys: true }
    "sideband": { allowExtraKeys: false }
    "bundle": { allowExtraKeys: true }
    "sendemail": { allowExtraKeys: false }
  }
}

# Conservative type inference from a key's documentation body.
def infer-meta [key: string, body: string, header_deprecated: bool]: nothing -> record {
  let first_chunk = ($body | str substring 0..500)
  let lower = ($body | str lowercase)

  # Detect deprecation in header or opening paragraph.
  let is_deprecated = $header_deprecated or (
    $first_chunk =~ '(?i)(^|\n)\s*(this (setting|option|configuration|variable) is |a )?deprecated\b'
  )

  # Conservative boolean detection: only when clearly boolean and not mentioning
  # non-boolean alternatives like paths, commands, or custom strings.
  let looks_bool = (
    ($lower =~ '\bboolean\b' or $lower =~ r#'\bdefaults? to (`|')?(true|false)(`|')?'# or $lower =~ r#'\bif set to (`|')?(true|false)(`|')?'#)
    and not ($lower =~ '\b(pathname|path to|command|string|integer|number of|possible values|valid settings|otherwise|may be set to)\b')
  )

  let inferred_type = if $looks_bool {
    "bool"
  } else {
    "string"
  }

  if $is_deprecated {
    { type: $inferred_type, deprecated: "deprecated in Git" }
  } else {
    { type: $inferred_type }
  }
}

# Parse a single Documentation/config/*.adoc (or *.txt) file into raw entries.
def parse-doc-file [file_path: path]: nothing -> list<record<key: string, body: string, deprecated: bool>> {
  let stem = ($file_path | path parse | get stem)
  let lines = (open --raw $file_path | lines)

  mut entries = []
  mut pending_headers = []
  mut body_lines = []

  let flush = {|headers, body, acc|
    if ($headers | is-empty) {
      $acc
    } else {
      let text = ($body | str join "\n")
      let added = ($headers | each {|h| { key: $h.key, body: $text, deprecated: $h.deprecated } })
      $acc ++ $added
    }
  }

  for line in $lines {
    # Top-level config key header: `section.key::` or `section.key (deprecated)::`
    let top_match = ($line | parse --regex '^`?(?<key>[a-zA-Z0-9._<>*-]+)`?(?<dep>\s+\(deprecated\))?::$')
    if ($top_match | is-not-empty) {
      let m = ($top_match | first)
      if ($m.key | str contains ".") {
        if ($body_lines | is-not-empty) {
          $entries = (do $flush $pending_headers $body_lines $entries)
          $pending_headers = []
          $body_lines = []
        }
        $pending_headers ++= [ { key: $m.key, deprecated: (($m.dep | default "" | str trim) != "") } ]
        continue
      }
    }

    # Special case: advice.adoc lists advice.* subkeys as indented `\tsubkey::`.
    if $stem == "advice" {
      let adv_match = ($line | parse --regex '^\t(?<subkey>[a-zA-Z0-9-]+)::$')
      if ($adv_match | is-not-empty) {
        let sk = ($adv_match | first | get subkey)
        if ($body_lines | is-not-empty) {
          $entries = (do $flush $pending_headers $body_lines $entries)
          $pending_headers = []
          $body_lines = []
        }
        $pending_headers ++= [ { key: $"advice.($sk)", deprecated: false } ]
        continue
      }
    }

    # Special case: extensions.adoc lists extensions.* subkeys as `subkey:::`.
    if $stem == "extensions" {
      let ext_match = ($line | parse --regex '^(?<subkey>[a-zA-Z0-9-]+):::$')
      if ($ext_match | is-not-empty) {
        let sk = ($ext_match | first | get subkey)
        if ($body_lines | is-not-empty) {
          $entries = (do $flush $pending_headers $body_lines $entries)
          $pending_headers = []
          $body_lines = []
        }
        $pending_headers ++= [ { key: $"extensions.($sk)", deprecated: false } ]
        continue
      }
    }

    if ($pending_headers | is-not-empty) {
      $body_lines ++= [ $line ]
    }
  }

  $entries = (do $flush $pending_headers $body_lines $entries)
  $entries
}

# Locate `Documentation/config` inside a source directory or tarball.
def locate-config-docs [git_src: path]: nothing -> record<docs_dir: path, cleanup_dir: any> {
  if ($git_src | path type) == "dir" {
    let direct = ($git_src | path join "Documentation" "config")
    if ($direct | path exists) {
      return { docs_dir: $direct, cleanup_dir: null }
    }
    let nested = (glob ($git_src | path join "*" "Documentation" "config"))
    if ($nested | is-not-empty) {
      return { docs_dir: ($nested | first), cleanup_dir: null }
    }
    error make { msg: $"Could not find Documentation/config under ($git_src)" }
  }

  # Tarball: extract only Documentation/config into a temp directory.
  let tmp = (mktemp --directory)
  let name = ($git_src | path basename)
  let proc = if ($name | str ends-with ".tar.xz") {
    ^sh -c 'xz -dc "$1" | tar -xf - -C "$2" --wildcards "*/Documentation/config*" 2>/dev/null || (cd "$2" && xz -dc "$1" | tar -xf -)' -- ($git_src | into string) ($tmp | into string) | complete
  } else if ($name | str ends-with ".tar.gz") or ($name | str ends-with ".tgz") {
    ^sh -c 'gzip -dc "$1" | tar -xf - -C "$2" --wildcards "*/Documentation/config*" 2>/dev/null || (cd "$2" && gzip -dc "$1" | tar -xf -)' -- ($git_src | into string) ($tmp | into string) | complete
  } else {
    ^sh -c 'cd "$2" && tar -xf "$1"' -- ($git_src | into string) ($tmp | into string) | complete
  }

  if $proc.exit_code != 0 {
    rm --recursive --force $tmp
    error make { msg: $"Failed to extract ($git_src): ($proc.stderr | str trim)" }
  }

  let nested = (glob ($tmp | path join "*" "Documentation" "config"))
  let direct = ($tmp | path join "Documentation" "config")
  if ($nested | is-not-empty) {
    { docs_dir: ($nested | first), cleanup_dir: $tmp }
  } else if ($direct | path exists) {
    { docs_dir: $direct, cleanup_dir: $tmp }
  } else {
    rm --recursive --force $tmp
    error make { msg: $"Could not find Documentation/config inside ($git_src)" }
  }
}

def is-placeholder [part: string]: nothing -> bool {
  ($part == "*") or (($part | str starts-with "<") and ($part | str ends-with ">"))
}

def main [
  --git-src: path           # Path to Git source directory or tarball
  --version: string         # Git major.minor version (e.g. "2.56")
  --git-version: string     # Full Git version string (e.g. "2.56.1"), defaults to --version
  --output: path            # Output JSON schema path
]: nothing -> nothing {
  if $git_src == null {
    error make { msg: "missing required --git-src" }
  }
  if $output == null {
    error make { msg: "missing required --output" }
  }

  let located = (locate-config-docs $git_src)
  let docs_dir = $located.docs_dir

  let result = try {
    let adoc_files = (glob ($docs_dir | path join "*.adoc") | sort)
    let doc_files = if ($adoc_files | is-not-empty) {
      $adoc_files
    } else {
      glob ($docs_dir | path join "*.txt") | sort
    }

    if ($doc_files | is-empty) {
      error make { msg: $"No .adoc or .txt files found in ($docs_dir)" }
    }

    let raw_entries = ($doc_files | each {|f| parse-doc-file $f } | flatten)

    let curated_k = (curated-keys)
    let curated_sp = (curated-subsection-patterns)
    let curated_fsw = (curated-fixed-subsection-wildcards)
    let curated_sw = (curated-section-wildcards)
    let curated_is = (curated-inherit-subsections)

    mut keys = {}
    mut sub_patterns = {}

    for entry in $raw_entries {
      let k = $entry.key
      let parts = ($k | split row ".")
      let n = ($parts | length)

      if $n == 2 {
        let sec = ($parts | get 0)
        let var = ($parts | get 1)
        if not (is-placeholder $var) {
          let meta = if ($k in $curated_k) {
            $curated_k | get $k
          } else if $sec == "advice" {
            { type: "bool" }
          } else {
            infer-meta $k $entry.body $entry.deprecated
          }
          $keys = ($keys | upsert $k $meta)
        }
      } else if $n == 3 {
        let sec = ($parts | get 0)
        let sub = ($parts | get 1)
        let var = ($parts | get 2)
        if (is-placeholder $sub) and not (is-placeholder $var) {
          let pat = $"($sec).*.($var)"
          let meta = if ($pat in $curated_sp) {
            $curated_sp | get $pat
          } else {
            infer-meta $pat $entry.body $entry.deprecated
          }
          $sub_patterns = ($sub_patterns | upsert $pat $meta)
        } else if not (is-placeholder $sub) and not (is-placeholder $var) {
          let meta = if ($k in $curated_k) {
            $curated_k | get $k
          } else {
            infer-meta $k $entry.body $entry.deprecated
          }
          $keys = ($keys | upsert $k $meta)
        }
      }
    }

    # Ensure all curated keys and subsection patterns are present even if
    # documented outside Documentation/config/ (e.g. filter.<driver>.process/required).
    for item in ($curated_k | transpose key meta) {
      $keys = ($keys | upsert $item.key $item.meta)
    }
    for item in ($curated_sp | transpose key meta) {
      $sub_patterns = ($sub_patterns | upsert $item.key $item.meta)
    }

    # Sort keys deterministically for clean diffs.
    let sorted_keys = (
      $keys
      | transpose key meta
      | sort-by key
      | reduce --fold {} {|row, acc| $acc | insert $row.key $row.meta }
    )
    let sorted_sub = (
      $sub_patterns
      | transpose key meta
      | sort-by key
      | reduce --fold {} {|row, acc| $acc | insert $row.key $row.meta }
    )

    let ver = if $version != null { $version } else { "unknown" }
    let full_ver = if $git_version != null { $git_version } else { $ver }

    {
      version: $ver
      gitVersion: $full_ver
      keys: $sorted_keys
      subsectionPatterns: $sorted_sub
      sectionWildcards: $curated_sw
      fixedSubsectionWildcards: $curated_fsw
      inheritSubsections: $curated_is
    }
  } catch {|err|
    if $located.cleanup_dir != null {
      rm --recursive --force $located.cleanup_dir
    }
    error make $err
  }

  if $located.cleanup_dir != null {
    rm --recursive --force $located.cleanup_dir
  }

  $result | to json --indent 2 | save --force $output
  let key_count = ($result.keys | columns | length)
  let pat_count = ($result.subsectionPatterns | columns | length)
  print $"Wrote ($output): ($key_count) keys, ($pat_count) subsection patterns"
}
