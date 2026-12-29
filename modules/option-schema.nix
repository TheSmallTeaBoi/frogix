# The options of one frogix tree as data, for the Configuration page of the
# Settings app. Both trees use it: system/config-schema.nix and
# home-manager/config-editor.nix.
lib:
{
  scope,
  options,
}:
let
  # which control the page draws. anything without one is edited as Nix
  scalar =
    t:
    if t.name == "bool" then
      "bool"
    else if t.name == "enum" then
      "enum"
    else if t.name == "path" then
      "file"
    else if t.name == "separatedString" then
      "text"
    else if
      builtins.elem t.name [
        "str"
        "singleLineStr"
        "nonEmptyStr"
      ]
      || lib.hasPrefix "strMatching" t.name
    then
      "str"
    else if
      lib.hasInfix "int" (lib.toLower t.name)
      || builtins.elem t.name [
        "float"
        "number"
        "numberBetween"
        "numberNonnegative"
        "numberPositive"
      ]
    then
      "number"
    else if t.name == "either" then
      # written as a string where a string will do, such as a path
      let
        sides = map scalar [
          t.nestedTypes.left
          t.nestedTypes.right
        ];
      in
      lib.findFirst (side: builtins.elem side sides) null [
        "text"
        "str"
      ]
    else
      null;

  # the limits of a number are only to be had from the words for its type
  bounds =
    t:
    let
      found = builtins.match ".*between (-?[0-9.]+) and (-?[0-9.]+).*" t.description;
    in
    {
      float = lib.hasInfix "float" t.description;
    }
    // lib.optionalAttrs (found != null) {
      min = builtins.fromJSON (builtins.elemAt found 0);
      max = builtins.fromJSON (builtins.elemAt found 1);
    }
    // lib.optionalAttrs (lib.hasInfix "unsigned" t.description && found == null) { min = 0; };

  kindOf =
    type:
    let
      inner = type.nestedTypes.elemType or null;
      plain = scalar type;
      isAttrs = type.name == "attrsOf" || type.name == "lazyAttrsOf";
    in
    if plain != null then
      {
        kind = plain;
      }
      // lib.optionalAttrs (plain == "enum") { choices = type.functor.payload.values; }
      // lib.optionalAttrs (plain == "number") (bounds type)
    else if type.name == "package" then
      { kind = "package"; }
    else if type.name == "nullOr" && inner != null && (kindOf inner).kind != "nix" then
      (kindOf inner) // { nullable = true; }
    else if type.name == "listOf" && inner != null && inner.name == "enum" then
      {
        kind = "choices";
        choices = inner.functor.payload.values;
      }
    else if type.name == "listOf" && inner != null && inner.name == "package" then
      { kind = "packages"; }
    else if
      type.name == "listOf"
      && inner != null
      && builtins.elem (scalar inner) [
        "str"
        "file"
      ]
    then
      { kind = "list"; } // lib.optionalAttrs (scalar inner == "file") { input = "file"; }
    else if isAttrs && inner != null && scalar inner == "str" then
      { kind = "attrs"; }
    else
      { kind = "nix"; };

  # whether a value can be written back into a file as it is. a path or a
  # package cannot: it would turn into one fixed store path
  literal =
    value:
    if builtins.isList value then
      lib.all literal value
    else if builtins.isAttrs value then
      !(lib.isDerivation value) && lib.all literal (builtins.attrValues value)
    else
      value == null
      || builtins.isBool value
      || builtins.isString value
      || builtins.isInt value
      || builtins.isFloat value;

  # a value that can be shown, or nothing
  attempt =
    value:
    let
      tried = builtins.tryEval (builtins.deepSeq value value);
    in
    if tried.success then tried.value else null;

  # where an option sits below `frogix`, wherever the tree itself is mounted
  pathOf =
    option: lib.drop (lib.lists.findFirstIndex (part: part == "frogix") 0 option.loc + 1) option.loc;

  # a submodule is a group of settings, so list what is in it
  flatten =
    tree:
    lib.concatMap (
      option:
      if option.type.name == "submodule" then
        flatten (option.type.getSubOptions option.loc)
      else
        [ option ]
    ) (builtins.filter offered (lib.collect lib.isOption tree));

  offered =
    option:
    (option.visible or true) == true
    && !(option.internal or false)
    && !(option.readOnly or false)
    && !(option.ui.hidden or false);

  describe =
    option:
    let
      # a list of submodules has a control only where one is made for it
      shape = if (option.ui.input or "") == "icons" then { kind = "icons"; } else kindOf option.type;
      path = pathOf option;
      plain =
        !(builtins.elem shape.kind [
          "nix"
          "package"
          "packages"
        ]);
    in
    shape
    // {
      inherit scope path;
      type = option.type.description;
      # displayName, summary, area and category, see AGENTS.md
      ui = option.ui or { };
      description = toString (option.description.text or option.description or "");
      default =
        if plain && option ? default && attempt (literal option.default) == true then
          attempt option.default
        else
          null;
      shown =
        if option ? defaultText || option ? default then
          attempt (lib.options.renderOptionValue (option.defaultText or option.default)).text
        else
          null;
    };
in
map describe (flatten options)
