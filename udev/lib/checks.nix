# Whole-ruleset semantic checks for typed-udev.nix:
# - Duplicate LABEL definitions (error)
# - GOTO referencing an undefined LABEL (error, with did-you-mean)
# - GOTO jumping backwards to an earlier LABEL (error)
# - Unused LABEL (warning)
# - Empty rule / rule with only matches and no actions (warning)
{
  lib,
  schema,
}:
let
  str = import ./strings.nix { inherit lib; };

  inherit (builtins)
    attrNames
    elem
    foldl'
    ;
  inherit (lib)
    concatMap
    imap1
    optional
    ;

  # A clause has an effect if it is an assignment (=, +=, -=, :=),
  # a control directive (GOTO, LABEL), or an IMPORT (which imports properties
  # even when written with == or !=).
  clauseHasEffect =
    c:
    elem c.op [
      "="
      "+="
      "-="
      ":="
    ]
    || c.key == "GOTO"
    || c.key == "LABEL"
    || c.key == "IMPORT";

  checkWhole =
    rules:
    let
      # Pass 1: collect LABEL definitions (detecting duplicates) and GOTO refs,
      # plus empty / match-only rule warnings.
      initState = {
        labels = { }; # labelName -> first rule index (1-based)
        gotos = [ ]; # [ { target, ruleIndex } ]
        errors = [ ];
        warnings = [ ];
      };

      pass1 = foldl' (
        st: item:
        let
          idx = item.index;
          clauses = item.clauses;

          # Collect LABELs and GOTOs within this rule.
          stClauses = foldl' (
            s: c:
            if c.key == "LABEL" then
              if s.labels ? ${c.value} then
                s
                // {
                  errors = s.errors ++ [
                    "rule #${toString idx}: duplicate LABEL `${c.value}` (already defined in rule #${toString s.labels.${c.value}})"
                  ];
                }
              else
                s
                // {
                  labels = s.labels // {
                    ${c.value} = idx;
                  };
                }
            else if c.key == "GOTO" then
              s
              // {
                gotos = s.gotos ++ [
                  {
                    target = c.value;
                    ruleIndex = idx;
                  }
                ];
              }
            else
              s
          ) st clauses;

          emptyWarn = optional (clauses == [ ]) "rule #${toString idx}: empty rule (no clauses)";
          matchOnlyWarn =
            optional (clauses != [ ] && !(lib.any clauseHasEffect clauses))
              "rule #${toString idx}: rule has only match clauses and no actions/assignments (no effect in udev)";
        in
        stClauses
        // {
          warnings = stClauses.warnings ++ emptyWarn ++ matchOnlyWarn;
        }
      ) initState (imap1 (index: clauses: { inherit index clauses; }) rules);

      definedLabels = attrNames pass1.labels;

      # Pass 2: validate all GOTO targets and track which LABELs are referenced.
      gotoPass =
        foldl'
          (
            acc: g:
            if !(pass1.labels ? ${g.target}) then
              acc
              // {
                errors = acc.errors ++ [
                  "rule #${toString g.ruleIndex}: GOTO `${g.target}` references undefined LABEL${str.didYouMean definedLabels g.target}"
                ];
              }
            else if pass1.labels.${g.target} <= g.ruleIndex then
              acc
              // {
                errors = acc.errors ++ [
                  "rule #${toString g.ruleIndex}: GOTO `${g.target}` jumps backwards to LABEL in rule #${
                    toString pass1.labels.${g.target}
                  } (udev only jumps forward)"
                ];
              }
            else
              acc
              // {
                usedLabels = acc.usedLabels // {
                  ${g.target} = true;
                };
              }
          )
          {
            errors = [ ];
            usedLabels = { };
          }
          pass1.gotos;

      unusedWarnings = concatMap (
        lbl:
        optional (
          !(gotoPass.usedLabels ? ${lbl})
        ) "rule #${toString pass1.labels.${lbl}}: unused LABEL `${lbl}`"
      ) definedLabels;
    in
    {
      errors = pass1.errors ++ gotoPass.errors;
      warnings = pass1.warnings ++ unusedWarnings;
    };
in
{
  inherit checkWhole;
}
