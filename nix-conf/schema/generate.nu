#!/usr/bin/env nu
# Extract a nix.conf schema JSON directly from a `nix` binary.
#
# Usage:
#   ./schema/generate.nu [--nix-bin nix] [--impl nix] [--version 2.37] [--output schema/nix-2.37.json]

# Comprehensive superset of experimental features across CppNix, Lix, and Determinate Nix.
# We probe the target binary to keep only the features it actually recognizes.
const KNOWN_EXPERIMENTAL_FEATURES = [
  "auto-allocate-uids"
  "blake3-hashes"
  "build-time-fetch-tree"
  "ca-derivations"
  "ca-references"
  "cgroups"
  "coerce-integers"
  "configurable-impure-env"
  "daemon-trust-override"
  "discard-references"
  "dynamic-derivations"
  "external-builders"
  "fetch-closure"
  "fetch-tree"
  "flakes"
  "git-hashing"
  "impure-derivations"
  "lazy-trees"
  "lix-custom-sub-commands"
  "local-overlay-store"
  "mounted-ssh-store"
  "nix-command"
  "no-url-literals"
  "parallel-eval"
  "parse-toml-timestamps"
  "pipe-operator"
  "pipe-operators"
  "read-only-local-store"
  "recursive-nix"
  "repl-flake"
  "verified-fetches"
  "wasm-builtin"
]

# Explicit parser overrides for settings whose semantics are richer than their JSON default type.
const PARSER_OVERRIDES = {
  sandbox: "sandbox"
  max-jobs: "max-jobs"
  trusted-public-keys: "public-keys"
  substituters: "substituters"
  trusted-substituters: "substituters"
  hashed-mirrors: "substituters"
  experimental-features: "experimental-features"
  system-features: "system-features"
  access-tokens: "access-tokens"
  builders: "builders"
  store: "store-uri"
  log-format: "log-format"
  eval-profiler: "eval-profiler"
  lint-absolute-path-literals: "lint-level"
  lint-short-path-literals: "lint-level"
  lint-url-literals: "lint-level"
  sandbox-dev-shm-size: "size-or-percent"
  sandbox-paths: "sandbox-paths"
  impure-env: "env-map"
  external-builders: "json-list"
  system: "system"
  eval-system: "optional-system"
  extra-platforms: "system-list"
  flake-registry: "optional-uri"
  upgrade-nix-store-path-url: "uri"
  allowed-uris: "string-list"
  nix-path: "string-list"
  build-hook: "string-list"
  plugin-files: "string-list"
  secret-key-files: "string-list"
  min-free: "size"
  max-free: "size"
  download-buffer-size: "size"
  nar-buffer-size: "size"
  gc-reserved-space: "size"
  max-build-log-size: "size"
  warn-large-path-threshold: "size"
  transient-store-size: "size"
  veneer-cache-size: "size"
  build-dir: "optional-path"
  diff-hook: "optional-path"
  json-log-path: "optional-path"
  veneer-helper: "optional-path"
  post-build-hook: "optional-path"
  pre-build-hook: "optional-path"
  netrc-file: "path"
  ssl-cert-file: "optional-path"
  sandbox-build-dir: "path"
  veneer-cache-dir: "path"
  eval-profile-file: "string"
}

def detect-version [nix_bin: string]: nothing -> record<impl: string, version: string> {
  let out = (^$nix_bin --version | str trim)
  let lower = ($out | str lowercase)
  let impl = if ($lower | str contains "lix") {
    "lix"
  } else if ($lower | str contains "determinate") {
    "determinate"
  } else {
    "nix"
  }
  let parsed = ($out | parse --regex '(?<ver>\d+\.\d+)')
  let version = if ($parsed | is-not-empty) { $parsed.0.ver } else { "0.0" }
  { impl: $impl, version: $version }
}

def run-config-show [nix_bin: string, extra_args: list<string>]: nothing -> record {
  let res = (
    ^$nix_bin ...$extra_args config show --json
    | complete
  )
  if $res.exit_code != 0 and ($res.stderr | str contains "is not a recognised command") {
    ^$nix_bin ...$extra_args show-config --json | complete
  } else {
    $res
  }
}

def query-show-config [nix_bin: string]: nothing -> record {
  with-env { NIX_CONF_DIR: "/nonexistent", NIX_USER_CONF_FILES: "" } {
    let res = (run-config-show $nix_bin [ "--extra-experimental-features", "nix-command" ])
    if $res.exit_code != 0 {
      error make { msg: $"($nix_bin) config show --json failed: ($res.stderr)" }
    }
    $res.stdout | from json
  }
}

def probe-experimental-features [nix_bin: string, extra_candidates: list<string>]: nothing -> list<string> {
  let candidates = ($KNOWN_EXPERIMENTAL_FEATURES ++ $extra_candidates | uniq | sort)
  let feat_arg = ("nix-command " + ($candidates | str join " "))
  let res = (
    with-env { NIX_CONF_DIR: "/nonexistent", NIX_USER_CONF_FILES: "" } {
      run-config-show $nix_bin [ "--extra-experimental-features", $feat_arg ]
    }
  )
  let unknown = (
    $res.stderr
    | parse --regex "unknown experimental feature '(?<feat>[^']+)'"
    | get feat
  )
  $candidates | where {|c| $c not-in $unknown }
}

def probe-appendable [nix_bin: string, setting_names: list<string>]: nothing -> list<string> {
  let conf_path = (mktemp --suffix .conf)
  let result = try {
    $setting_names
    | each {|name| $"extra-($name) =" }
    | str join "\n"
    | save --force $conf_path

    let res = (
      with-env { NIX_CONF_DIR: "/nonexistent", NIX_USER_CONF_FILES: $conf_path } {
        run-config-show $nix_bin [ "--extra-experimental-features", "nix-command" ]
      }
    )
    let unknown = (
      $res.stderr
      | parse --regex "unknown setting 'extra-(?<name>[^']+)'"
      | get name
    )
    $setting_names | where {|name| $name not-in $unknown }
  } catch {|err|
    rm --force $conf_path
    error make $err
  }
  rm --force $conf_path
  $result
}

def infer-parser [name: string, default_value: any]: nothing -> string {
  let override = ($PARSER_OVERRIDES | get --optional $name)
  if $override != null {
    return $override
  }
  let kind = ($default_value | describe)
  if $kind == "bool" {
    "bool"
  } else if $kind == "int" {
    "uint"
  } else if ($kind | str starts-with "list") or ($kind | str starts-with "table") {
    "string-set"
  } else if ($kind | str starts-with "record") {
    "string-map"
  } else if $kind == "nothing" {
    "optional-string"
  } else if $kind == "string" {
    if ($name | str ends-with "-file") or ($name | str ends-with "-dir") or ($name | str ends-with "-path") {
      "optional-path"
    } else {
      "string"
    }
  } else {
    "string"
  }
}

def build-schema [nix_bin: string, impl_opt?: string, version_opt?: string]: nothing -> record {
  let detected = (detect-version $nix_bin)
  let impl = ($impl_opt | default $detected.impl)
  let version = ($version_opt | default $detected.version)

  let raw_config = (query-show-config $nix_bin)
  let setting_names = ($raw_config | columns | sort)

  let referenced_features = (
    $raw_config
    | values
    | each {|v| $v | get --optional experimentalFeature }
    | compact
    | uniq
  )
  let experimental_features = (probe-experimental-features $nix_bin $referenced_features)
  let appendable_list = (probe-appendable $nix_bin $setting_names)

  let settings = (
    $setting_names
    | reduce --fold {} {|name, acc|
        let entry = ($raw_config | get $name)
        let default_val = ($entry | get --optional defaultValue)
        let aliases = ($entry | get --optional aliases | default [] | sort)
        let exp_feat = ($entry | get --optional experimentalFeature)
        $acc | insert $name {
          aliases: $aliases
          appendable: ($name in $appendable_list)
          experimentalFeature: $exp_feat
          parser: (infer-parser $name $default_val)
        }
      }
  )

  {
    experimentalFeatures: $experimental_features
    implementation: $impl
    settings: $settings
    version: $version
  }
}

# Generate a typed-nix-conf.nix schema JSON from a nix binary.
def main [
  --nix-bin: string = "nix" # Path to the nix executable
  --impl: string            # Implementation name (nix, lix, determinate)
  --version: string         # Major.minor version string (e.g. 2.37)
  --output: path            # Output JSON path (defaults to stdout)
]: nothing -> nothing {
  let schema = (build-schema $nix_bin $impl $version)
  let text = (($schema | to json --indent 2) + "\n")

  if $output != null {
    let parent = ($output | path dirname)
    if ($parent | is-not-empty) {
      mkdir $parent
    }
    $text | save --force $output
    let n_settings = ($schema.settings | columns | length)
    let n_features = ($schema.experimentalFeatures | length)
    print --stderr $"Wrote ($output) \(($schema.implementation) ($schema.version): ($n_settings) settings, ($n_features) experimental features\)"
  } else {
    print --no-newline $text
  }
}
