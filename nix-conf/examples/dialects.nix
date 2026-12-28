# Multi-dialect example: validate configs targeting CppNix, Lix, and Determinate Nix.
{ lib, nixConf }:
let
  cppNix = nixConf.forImpl "nix" "2.37";
  lix = nixConf.forImpl "lix" "2.93";
  determinate = nixConf.forImpl "determinate" "3.0";
in
{
  cppNixConfig = cppNix.mkConfig {
    experimental-features = [
      "nix-command"
      "flakes"
      "pipe-operators"
    ];
    eval-profiler = "flamegraph";
    lint-url-literals = "warn";
    use-cgroups = true;
  };

  lixConfig = lix.mkConfig {
    experimental-features = [
      "nix-command"
      "flakes"
      "pipe-operator"
      "lix-custom-sub-commands"
    ];
    repl-overlays = [ "/etc/nix/repl-overlay.nix" ];
    log-format = "bar-with-logs";
  };

  determinateConfig = determinate.mkConfig {
    experimental-features = [
      "nix-command"
      "flakes"
      "lazy-trees"
      "parallel-eval"
    ];
    lazy-trees = true;
    parallel-eval = true;
    eval-cores = 8;
    flakehub-cache-server = "https://cache.flakehub.com";
  };
}
