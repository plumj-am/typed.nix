#!/usr/bin/env nu
# Differential verification for typed-podman.nix:
# Compares typed-podman.nix's eval-time verdict against Nushell's TOML parser
# and real `podman --version` (which parses CONTAINERS_CONF_OVERRIDE and
# CONTAINERS_STORAGE_CONF).
#
# Usage:
#   nu podman/tests/differential.nu <cases.json> <report-out>

def run-podman-check [
  work_dir: path
  containers_text: string
  storage_text: string
  registries_text: string
]: nothing -> record<ok: bool, output: string> {
  let home_dir = ($work_dir | path join "home")
  let run_dir = ($work_dir | path join "run")
  mkdir $home_dir $run_dir

  let c_path = ($work_dir | path join "containers.conf")
  let s_path = ($work_dir | path join "storage.conf")
  let r_path = ($work_dir | path join "registries.conf")

  $containers_text | save --force $c_path
  $storage_text | save --force $s_path
  $registries_text | save --force $r_path

  # Check TOML syntax for any non-empty generated files
  for f in [$c_path $s_path $r_path] {
    let raw = (open --raw $f)
    if ($raw | str trim | is-not-empty) {
      let parsed = (try { $raw | from toml | ignore; { ok: true, err: "" } } catch {|e| { ok: false, err: $e.msg } })
      if not $parsed.ok {
        return { ok: false, output: $"TOML parse error in ($f | path basename): ($parsed.err)" }
      }
    }
  }

  mut env_vars = {
    HOME: $home_dir
    XDG_RUNTIME_DIR: $run_dir
  }
  if ($containers_text | str trim | is-not-empty) {
    $env_vars = ($env_vars | insert CONTAINERS_CONF_OVERRIDE $c_path)
  }
  if ($storage_text | str trim | is-not-empty) {
    $env_vars = ($env_vars | insert CONTAINERS_STORAGE_CONF $s_path)
  }
  if ($registries_text | str trim | is-not-empty) {
    $env_vars = ($env_vars | insert CONTAINERS_REGISTRIES_CONF $r_path)
  }

  let proc = (with-env $env_vars { ^podman --version | complete })
  if $proc.exit_code == 0 {
    { ok: true, output: ($proc.stdout | str trim) }
  } else {
    { ok: false, output: ($proc.stderr | str trim) }
  }
}

def main [
  cases_json: path
  report_out: path
]: nothing -> nothing {
  let cases = (open $cases_json)
  let tmp_root = (mktemp --directory)
  mut errors = []
  mut passed = 0

  for c in $cases {
    let case_dir = ($tmp_root | path join $c.name)
    mkdir $case_dir

    if $c.typedValid != $c.expectValid {
      $errors ++= [ $"($c.name): typed-podman.nix returned valid=($c.typedValid), expected ($c.expectValid) \(errors: ($c.typedErrors | str join '; ')\)" ]
      continue
    }

    let real = (run-podman-check $case_dir $c.containersText $c.storageText $c.registriesText)
    if $c.expectValid and (not $real.ok) {
      $errors ++= [ $"($c.name): typed-podman.nix accepted config, but podman rejected it: ($real.output)" ]
    } else if ($c.expectPodmanReject == true) and $real.ok {
      $errors ++= [ $"($c.name): expected podman to reject invalid config, but it succeeded: ($real.output)" ]
    } else {
      $passed += 1
    }
  }

  rm --recursive --force $tmp_root

  let summary = $"typed-podman.nix differential check: ($passed)/($cases | length) cases passed, ($errors | length) errors"
  let report = (($errors ++ [$summary]) | str join "\n") + "\n"
  $report | save --force $report_out
  print --no-newline $report

  if ($errors | is-not-empty) {
    exit 1
  }
}
