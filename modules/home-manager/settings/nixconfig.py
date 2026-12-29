"""The Configuration page of the Settings app: a form over the host's nix file.

frogix-config list                    every frogix option and what the file says
frogix-config set ID --value JSON     write a plain value
frogix-config set ID --nix EXPR       write an expression as it is
frogix-config set ID --packages JSON  write package names, as pkgs.<name>
frogix-config unset ID                take it out, so the default applies

ID is "system:git.email" or "home:git.email". Nothing is kept anywhere else: the
text of hosts/<name>/configuration.nix is the setting. Comments and layout stay.

FROGIX_SCHEMA names the option list made by config-editor.nix, FROGIX_GRAMMAR
the compiled tree-sitter grammar for Nix.
"""

import ctypes
import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path

from tree_sitter import Language, Parser


def grammar():
    library = ctypes.CDLL(os.environ["FROGIX_GRAMMAR"])
    library.tree_sitter_nix.restype = ctypes.c_void_p
    capsule = ctypes.pythonapi.PyCapsule_New
    capsule.restype, capsule.argtypes = ctypes.py_object, [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p]
    return Language(capsule(library.tree_sitter_nix(), b"tree_sitter.Language", None))


PARSER = Parser(grammar())


class Refused(Exception):
    pass


# ----------------------------------------------------------------- reading
def parse(source):
    tree = PARSER.parse(source)
    if tree.root_node.has_error:
        raise Refused("The file has a syntax error, so it was left alone.")
    return tree


def text(node):
    return node.text.decode()


def inner(node):
    while node is not None and node.type == "parenthesized_expression":
        node = node.child_by_field_name("expression")
    return node


def module_body(tree):
    """The attribute set a module returns, past its arguments and lets."""
    node = tree.root_node.child_by_field_name("expression")
    while node is not None:
        node = inner(node)
        if node.type in ("attrset_expression", "rec_attrset_expression"):
            return node
        if node.type not in ("function_expression", "let_expression", "with_expression", "assert_expression"):
            break
        node = node.child_by_field_name("body")
    raise Refused("The file is not a plain module, so it cannot be edited here.")


def bindings(attrset):
    for child in attrset.named_children:
        if child.type == "binding_set":
            yield from (b for b in child.named_children if b.type == "binding")


def name_of(part, user):
    if part.type == "identifier":
        return text(part)
    raw = text(part)
    if re.fullmatch(r"\$\{\s*config\.frogix\.user\s*\}", raw):
        return user
    if part.type == "string_expression" and "${" not in raw:
        return json.loads(raw)
    return raw  # something computed: never matches


def path_of(binding, user):
    return [name_of(p, user) for p in binding.child_by_field_name("attrpath").named_children]


def unwrap(node):
    """The value inside lib.mkDefault / lib.mkForce, which keep their place."""
    node = inner(node)
    if node.type == "apply_expression":
        function = text(node.child_by_field_name("function"))
        if re.fullmatch(r"(lib\.)?(mkDefault|mkForce)", function):
            return inner(node.child_by_field_name("argument"))
    return node


class Found:
    def __init__(self):
        self.exact = []  # bindings that are the option
        self.parts = []  # (binding, rest of the path) defining pieces of it
        self.hidden = None  # something computed that may define it
        self.holder = (None, [])  # deepest set that could take it, and its path


def find(tree, target, user):
    found = Found()

    def walk(attrset, prefix):
        if len(prefix) >= len(found.holder[1]):
            found.holder = (attrset, prefix)
        for binding in bindings(attrset):
            full = prefix + path_of(binding, user)
            value = binding.child_by_field_name("expression")
            if full == target:
                found.exact.append(binding)
            elif full == target[: len(full)]:
                if inner(value).type == "attrset_expression":
                    walk(inner(value), full)
                else:
                    found.hidden = ".".join(full)
            elif target == full[: len(target)]:
                found.parts.append((binding, full[len(target) :]))

    body = module_body(tree)
    walk(body, [])
    for binding in bindings(body):  # the long form: { options...; config = { }; }
        if path_of(binding, user) == ["config"] and inner(binding.child_by_field_name("expression")).type == "attrset_expression":
            walk(inner(binding.child_by_field_name("expression")), [])
    return found


class NotPlain(Exception):
    pass


def literal(node):
    """A node as JSON, if it is written out and not computed."""
    node = unwrap(node)
    kind = node.type
    if kind == "variable_expression" and text(node) in ("true", "false", "null"):
        return {"true": True, "false": False, "null": None}[text(node)]
    if kind == "integer_expression":
        return int(text(node))
    if kind == "float_expression":
        return float(text(node))
    if kind == "unary_expression" and text(node).startswith("-"):
        return -literal(node.child_by_field_name("argument"))
    if kind == "string_expression":
        if any(c.type == "interpolation" for c in node.named_children):
            raise NotPlain
        escapes = {"n": "\n", "t": "\t", "r": "\r"}
        return re.sub(r"\\(.)", lambda m: escapes.get(m[1], m[1]), text(node)[1:-1], flags=re.S)
    if kind == "list_expression":
        return [literal(c) for c in node.named_children if c.type != "comment"]
    if kind == "attrset_expression":
        out = {}
        for binding in bindings(node):
            path = path_of(binding, "")
            if len(path) != 1:
                raise NotPlain
            out[path[0]] = literal(binding.child_by_field_name("expression"))
        if any(c.type == "inherit" for s in node.named_children for c in s.named_children):
            raise NotPlain
        return out
    raise NotPlain


def what_is_there(found):
    """{source, value?} for an option the file defines, else None."""
    if found.exact:
        node = found.exact[-1].child_by_field_name("expression")
        there = {"source": dedent(node)}
        try:
            there["value"] = literal(node)
        except NotPlain:
            pass
        return there
    if not found.parts:
        return None
    lines = [f"  {attr_path(rest)} = {dedent(b.child_by_field_name('expression'))};" for b, rest in found.parts]
    there = {"source": "{\n" + "\n".join(lines) + "\n}"}
    try:
        value = {}
        for binding, rest in found.parts:
            if len(rest) != 1:
                raise NotPlain
            value[rest[0]] = literal(binding.child_by_field_name("expression"))
        there["value"] = value
    except NotPlain:
        pass
    return there


def dedent(node):
    lines = text(node).split("\n")
    cut = min((len(l) - len(l.lstrip()) for l in lines[1:] if l.strip()), default=0)
    return "\n".join([lines[0], *(l[cut:] for l in lines[1:])])


PACKAGE = re.compile(r"[A-Za-z_][A-Za-z0-9_'-]*(\.[A-Za-z_][A-Za-z0-9_'+-]*)*")


def package_names(node):
    """Attribute names below pkgs, if that is all the node holds, else None."""
    node, scoped = unwrap(node), False
    if node.type == "with_expression" and text(node.child_by_field_name("environment")) == "pkgs":
        node, scoped = unwrap(node.child_by_field_name("body")), True

    def one(item):
        code = text(item)
        if code.startswith("pkgs."):
            code = code.removeprefix("pkgs.")
        elif not scoped:
            return None
        return code if PACKAGE.fullmatch(code) else None

    if node.type != "list_expression":
        return one(node)
    names = [one(c) for c in node.named_children if c.type != "comment"]
    return None if None in names else names


def package_code(value):
    names = value if isinstance(value, list) else [value]
    bad = next((n for n in names if not PACKAGE.fullmatch(n)), None)
    if bad is not None:
        raise Refused(f"{bad} is not a package name, as in pkgs.<name>")
    if not isinstance(value, list):
        return f"pkgs.{value}"
    return "with pkgs; [ ]" if not value else "with pkgs; [\n" + "".join(f"  {n}\n" for n in value) + "]"


def with_pkgs(source):
    """The file, taking pkgs as an argument."""
    node = parse(source).root_node.named_children
    top = next((c for c in node if c.type != "comment"), None)
    if top is None or top.type != "function_expression":
        raise Refused("The file takes no arguments, so it has no pkgs. Add them by hand.")
    formals = top.child_by_field_name("formals")
    if formals is None:  # `args:` has everything already, under another name
        raise Refused("The file does not name its arguments. Add pkgs by hand.")
    if any(f.type == "formal" and text(f.child_by_field_name("name")) == "pkgs" for f in formals.named_children):
        return source
    at = formals.start_byte + 1
    return splice(source, [(at, at, " pkgs,")])


# ----------------------------------------------------------------- writing
def quote(value):
    escaped = value.replace("\\", "\\\\").replace('"', '\\"').replace("${", "\\${")
    return '"' + escaped.replace("\n", "\\n").replace("\t", "\\t") + '"'


KEYWORDS = {"assert", "else", "if", "in", "inherit", "let", "or", "rec", "then", "with"}


def attr_path(path):
    return ".".join(p if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_'-]*", p) and p not in KEYWORDS else quote(p) for p in path)


def nix(value):
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return repr(value)
    if isinstance(value, str):
        return quote(value)
    if isinstance(value, list):
        return "[ ]" if not value else "[\n" + "".join(f"  {indent(nix(v), '  ')}\n" for v in value) + "]"
    if not value:
        return "{ }"
    return "{\n" + "".join(f"  {attr_path([k])} = {indent(nix(v), '  ')};\n" for k, v in value.items()) + "}"


def indent(code, by):
    """Shifts the lines after the first. Not inside '' strings' meaning: they
    drop the common indentation, so shifting all of it changes nothing."""
    return code.replace("\n", "\n" + by).replace("\n" + by + "\n", "\n\n")


def line_indent(source, at):
    start = source.rfind(b"\n", 0, at) + 1
    return re.match(rb"[ \t]*", source[start:]).group().decode()


def cut(source, node):
    """The span to delete: the whole line when nothing else is on it."""
    start, end = node.start_byte, node.end_byte
    line = source.rfind(b"\n", 0, start) + 1
    after = source.find(b"\n", end)
    after = len(source) if after < 0 else after
    if not source[line:start].strip() and re.fullmatch(rb"\s*(#.*)?", source[end:after]):
        return line, after + 1
    return start, end


def splice(source, changes):
    for start, end, new in sorted(changes, reverse=True):
        source = source[:start] + new.encode() + source[end:]
    return source


def insert(source, attrset, path, code):
    closing = attrset.end_byte - 1
    line = source.rfind(b"\n", 0, closing) + 1
    outer = line_indent(source, closing)
    pad = outer + "  "
    entry = f"{pad}{attr_path(path)} = {indent(code, pad)};\n"
    if not source[line:closing].strip():
        return splice(source, [(line, line, entry)])
    # the closing brace shares its line with something
    end = closing
    while end > 0 and source[end - 1 : end] in (b" ", b"\t"):
        end -= 1
    return splice(source, [(end, closing, "\n" + entry + outer)])


def edit(source, target, user, code):
    """The file with target set to code, or taken out when code is None."""
    found = find(parse(source), target, user)
    if found.hidden:
        raise Refused(f"{found.hidden} is computed in the file. Change it there by hand.")
    defined = found.exact + [b for b, _ in found.parts]
    if code is None:
        return splice(source, [(*cut(source, b), "") for b in defined])
    if found.exact and len(defined) == 1:
        node = found.exact[0].child_by_field_name("expression")
        if unwrap(node) != inner(node):
            node = unwrap(node)
            code = code if re.fullmatch(r'[\w.\'-]+|"[^\n]*"|[\[{(].*[\]})]', code, re.S) else f"({code})"
        return splice(source, [(node.start_byte, node.end_byte, indent(code, line_indent(source, node.start_byte)))])
    if defined:  # written in pieces: one definition takes their place
        first, *others = sorted(defined, key=lambda b: b.start_byte)
        pad = line_indent(source, first.start_byte)
        path = path_of(first, user)
        if first in found.exact:
            own = path
        else:
            rest = next(r for b, r in found.parts if b == first)
            own = path[: len(path) - len(rest)]
        new = f"{attr_path(own)} = {indent(code, pad)};"
        return splice(source, [(first.start_byte, first.end_byte, new), *((*cut(source, b), "") for b in others)])
    holder, prefix = found.holder
    rest = target[len(prefix) :]
    if rest[:1] == ["home-manager"]:  # no block for the user yet: start one
        return insert(source, holder, rest[:3], "{\n  " + f"{attr_path(rest[3:])} = {indent(code, '  ')};" + "\n}")
    return insert(source, holder, rest, code)


def check(code):
    done = subprocess.run(["nix-instantiate", "--parse", "-"], input=code, capture_output=True)
    if done.returncode:
        lines = [l.strip() for l in done.stderr.decode().splitlines() if l.strip()]
        raise Refused(next((l.removeprefix("error: ") for l in lines if l.startswith("error:")), "That is not valid Nix."))


# ----------------------------------------------------------------- commands
class Config:
    def __init__(self):
        self.schema = json.loads(Path(os.environ["FROGIX_SCHEMA"]).read_text())
        self.user = self.schema["user"]
        host = Path(self.schema["repo"]) / "hosts" / self.schema["host"]
        self.file = next((p for p in (host / "configuration.nix", host / "default.nix") if p.is_file()), None)
        if self.file is None:
            raise Refused(f"No configuration found in {host}")
        self.source = self.file.read_bytes()

    def target(self, option):
        head = ["home-manager", "users", self.user] if option["scope"] == "home" else []
        return [*head, "frogix", *option["path"]]

    def listing(self):
        tree = parse(self.source)
        options = []
        for option in self.schema["options"]:
            found = find(tree, self.target(option), self.user)
            there = what_is_there(found)
            if there is not None and option["kind"] in ("package", "packages") and found.exact:
                names = package_names(found.exact[-1].child_by_field_name("expression"))
                if names is not None:
                    there["value"] = names
            options.append(dict(option, set=there, computed=found.hidden))
        # an area is named and filed by whichever of its options says so
        areas = {}
        for option in options:
            said = {k: v for k, v in option["ui"].items() if k in ("area", "category")}
            areas.setdefault(option["path"][0], {}).update(said)
        for option in options:
            ui, area = option.pop("ui"), option["path"][0]
            if "input" in ui:
                option["input"] = ui["input"]
            option["unit"] = ui.get("unit", "")
            option["name"] = ui.get("displayName") or ".".join(option["path"])
            option["summary"] = ui.get("summary") or " ".join(option["description"].split())
            option["area"] = ui.get("area") or areas[area].get("area") or area
            option["category"] = ui.get("category") or areas[area].get("category") or "Other"
        built = self.schema.get("built")
        return {
            "file": str(self.file),
            "pending": bool(built) and hashlib.sha256(self.source).hexdigest() != built,
            "options": options,
        }

    def change(self, ident, code, packages=False):
        option = next((o for o in self.schema["options"] if f"{o['scope']}:{'.'.join(o['path'])}" == ident), None)
        if option is None:
            raise Refused(f"There is no option {ident}")
        # package code is made here, and only parses where pkgs is in scope
        if code is not None and not packages:
            check(code.encode())
        new = edit(self.source, self.target(option), self.user, code)
        if packages and new != self.source:
            new = with_pkgs(new)
        if new == self.source:
            return
        parse(new)
        check(new)  # also catches the same thing defined twice
        tmp = self.file.with_name(self.file.name + ".tmp")
        tmp.write_bytes(new)
        tmp.chmod(self.file.stat().st_mode)
        tmp.replace(self.file)


def main(args):
    config = Config()
    match args:
        case ["list"]:
            pass
        case ["set", ident, "--value", value]:
            config.change(ident, nix(json.loads(value)))
        case ["set", ident, "--packages", value]:
            config.change(ident, package_code(json.loads(value)), packages=True)
        case ["set", ident, "--nix", code]:
            config.change(ident, code.strip())
        case ["unset", ident]:
            config.change(ident, None)
        case _:
            sys.exit(__doc__)
    print(json.dumps(Config().listing()))


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Refused as why:
        sys.exit(str(why))
