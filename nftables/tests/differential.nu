#!/usr/bin/env nu
# Differential test runner: compare typed-nftables.nix verdicts against real
# `nft --check --file` (invoked with LD_PRELOAD=liblkl-hijack.so when set in
# the environment so kernel netlink checks run inside the Nix sandbox).

def main [
  cases_path: path    # Path to JSON file of differential test cases
  report_path?: path  # Optional path to write summary report
  --ld-preload: string = ""  # Optional LD_PRELOAD (e.g. libredirect + liblkl-hijack) applied only to `nft`
]: nothing -> nothing {
  let cases = (open $cases_path)
  let tmp = (mktemp --directory)

  let disagreements = try {
    mut found = []
    for case in $cases {
      let rules_path = ($tmp | path join $"($case.name).nft")
      ($case.text + "\n") | save --force $rules_path

      let proc = if ($ld_preload | is-not-empty) {
        with-env { LD_PRELOAD: $ld_preload } {
          ^nft --check --file $rules_path | complete
        }
      } else {
        ^nft --check --file $rules_path | complete
      }
      let nft_valid = ($proc.exit_code == 0)
      let our_valid = $case.ourValid

      if $nft_valid != $our_valid {
        let kind = if (not $our_valid) and $nft_valid { "TOO STRICT " } else { "TOO LENIENT" }
        let detail = if (not $our_valid) {
          $case.ourErrors | str join "; "
        } else {
          $proc.stderr | str trim | str replace --all "\n" " | "
        }
        $found ++= [$"($kind) [($case.name)]: ($detail)"]
      }
    }
    $found
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }

  rm --recursive --force $tmp

  let summary = $"($cases | length) differential cases: ($disagreements | length) disagreements"
  let output = (($disagreements ++ [$summary] | str join "\n") + "\n")

  if $report_path != null {
    $output | save --force $report_path
  }
  print --no-newline $output

  if ($disagreements | is-not-empty) {
    exit 1
  }
}
