# What is wrong with the Settings app frontmatter of the frogix options, one
# line per problem. The flake's `frontmatter` check and .githooks/pre-commit
# fail on any of them; the convention is in AGENTS.md.
lib:
# trees: [ { scope = "system" or "home"; options = options.frogix; } ]
trees:
let
  options = lib.concatMap (import ./option-schema.nix lib) trees;
  name = option: "${option.scope}: frogix.${lib.concatStringsSep "." option.path}";
  filled = option: key: builtins.isString (option.ui.${key} or null) && option.ui.${key} != "";
  known = [
    "displayName"
    "summary"
    "area"
    "category"
    "hidden"
    "input"
    "unit"
  ];
  # the controls a type cannot ask for by itself
  inputs = [
    "dir"
    "file"
    "monitor"
    "font"
    "timezone"
    "app"
    "time"
    "icons"
  ];

  perOption =
    option:
    map (key: "${name option} has no ui.${key}") (
      builtins.filter (key: !(filled option key)) [
        "displayName"
        "summary"
      ]
    )
    # a misspelt key would otherwise be ignored without a word
    ++ map (key: "${name option} has an unknown ui.${key}") (
      lib.subtractLists known (builtins.attrNames option.ui)
    )
    ++ lib.optional (
      option.ui ? input && !(builtins.elem option.ui.input inputs)
    ) "${name option} asks for an unknown ui.input";

  # one of an area's options names it for all of them, on either side
  perArea =
    area: members:
    map (key: "frogix.${area} has no ui.${key} on any of its options") (
      builtins.filter (key: !(lib.any (option: filled option key) members)) [
        "area"
        "category"
      ]
    );
in
lib.concatMap perOption options
++ lib.concatLists (
  lib.mapAttrsToList perArea (builtins.groupBy (option: builtins.head option.path) options)
)
