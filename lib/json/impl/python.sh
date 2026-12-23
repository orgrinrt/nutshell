#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/json/impl/python.sh - JSON through python3 or python
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# One of three interchangeable backends behind `lib/json.sh`, which dispatches
# on `_JSON_IMPL`. Nothing here is called directly; the module's public
# functions pick a backend and forward.
#
# Sourced by json.sh when python3 or python is present. All available backends
# are loaded rather than only the selected one, so a caller (or a test) can
# move `_JSON_IMPL` and get the implementation it named.
#
# One program, read from stdin, taking the operation and its arguments on argv.
#
# Every function here used to build its own program by interpolating the
# document into the source text between triple quotes. That is code injection,
# and it was also simply broken: a document containing a quote produced a
# python syntax error, so `json_get '{"a":"he said \"hi\""}' a` returned
# nothing at all. Arguments on argv cannot be read as source.
#
# Output follows the contract at the top of json.sh: documents compact with
# sorted keys, text left as UTF-8, scalars spelled as JSON rather than as
# python. The last is not a detail. `print(value)` gave `True` where jq gave
# `true` and `None` where the others gave `null`, so what a caller had to
# compare against depended on which tool happened to be installed.
# =============================================================================

# A guard of its own rather than `nut_once`, which reads `BASH_SOURCE` and uses
# `printf -v`. A file on the floor cannot ask a bash-only function whether it
# has been loaded: under a POSIX shell `nut_once` is not found, the `|| return
# 0` returns from the whole file, and the module then defines nothing while
# reporting success.
[ -n "${_NUTSHELL_JSON_IMPL_PYTHON_SH:-}" ] && return 0
_NUTSHELL_JSON_IMPL_PYTHON_SH=1

use deps

# Get python command (python3 preferred)
_json_python_cmd() { deps_path python3 || deps_path python; }

# _json_py <operation> <arguments...>
#
# `-` as the program path means "read the program from stdin", which keeps the
# program and the document on separate channels. The document is on a third, fd 3:
# an argument is capped at about 128 KB by the kernel, and a document past it
# came back as nothing. The arguments after it are the path and the value.
_json_py() {
    local python_cmd op="$1" doc="$2" rc=0
    python_cmd="$(_json_python_cmd)"
    shift 2
    "$python_cmd" - "$op" "$@" <<'PYTHON' 3<<NUTSHELL_JSON_DOCUMENT 2>/dev/null || rc=$?
import json
import os
import sys

# As deep as the parser goes, which the writer here has a frame a level for.
sys.setrecursionlimit(5000)

op = sys.argv[1]
# The heredoc that carries the document ends it with one newline of its own. A
# document that is not UTF-8 is not JSON.
with os.fdopen(3, "rb") as fd:
    try:
        document = fd.read().decode("utf-8")
    except UnicodeDecodeError:
        sys.exit(1)
if document.endswith("\n"):
    document = document[:-1]
args = [document] + sys.argv[2:]


# A number as the document spelled it. Python reads `1e3` as 1000.0 and `-0` as 0,
# so the text of each one parsed is kept, here, and `dump` and `emit` print it
# back as it came.
class Num:
    __slots__ = ("text",)

    def __init__(self, text):
        self.text = text


def quoted(text):
    """A string as JSON text: characters as themselves, a control character as an
    escape, and U+007F with them, which python leaves as it is."""
    return json.dumps(text, ensure_ascii=False).replace("\x7f", "\\u007f")


def dump(value, step="", pad=""):
    """The value as JSON text, keys sorted: compact, or indented by `step`."""
    inner = pad + step
    first, last, colon = ("\n" + inner, "\n" + pad, ": ") if step else ("", "", ":")
    if isinstance(value, dict) and value:
        return "{" + ",".join([
            first + quoted(k) + colon + dump(value[k], step, inner)
            for k in sorted(value)]) + last + "}"
    if isinstance(value, list) and value:
        return "[" + ",".join([first + dump(v, step, inner) for v in value]) + last + "]"
    if isinstance(value, Num):
        return value.text
    if isinstance(value, str):
        return quoted(value)
    return json.dumps(value)


def emit(value):
    # A string bare, the way jq -r gives it, so it is usable as a shell value
    # without stripping quotes off it first.
    print(value if isinstance(value, str) else dump(value))


def is_index(part):
    return part != "" and all(c in "0123456789" for c in part)


def walk(data, path):
    """Follow a path, its segments joined by the unit separator.

    A segment of digits indexes an array and is a plain key on an object; any
    other segment on an array is not there, which a signed or spaced number
    would otherwise be (`int("-1")` is the last element). Raises when the path
    does not lead anywhere, which the caller turns into a status of 1: an absent
    key is absent, and answering `null` cannot be told apart from a key that is
    present and holds null.
    """
    for part in path.split("\x1f"):
        if not part:
            continue
        if isinstance(data, list):
            if not is_index(part):
                raise KeyError(part)
            data = data[int(part)]
        elif isinstance(data, dict):
            data = data[part]
        else:
            raise KeyError(part)
    return data


def kind(value):
    if value is None:
        return "null"
    if value is True or value is False:
        return "boolean"
    if isinstance(value, dict):
        return "object"
    if isinstance(value, list):
        return "array"
    if isinstance(value, str):
        return "string"
    return "number"


def without(node, parts):
    """The node without what parts lead to, and as it was where they lead
    nowhere: a missing parent, a scalar on the way, an index past the end."""
    part, rest = parts[0], parts[1:]
    if isinstance(node, list) and is_index(part) and int(part) < len(node):
        part = int(part)
    elif not (isinstance(node, dict) and part in node):
        return node
    if rest:
        node[part] = without(node[part], rest)
    else:
        del node[part]
    return node


def container_for(part):
    """What a missing parent is made of, as jq makes it: an array when the
    next segment is a number, an object otherwise."""
    return [] if is_index(part) else {}


def assign(node, parts, value):
    """Set value at parts under node and return the node, making what is not
    there: a missing key or a null becomes a container, and an array grows,
    padded with null, the way jq's `.a[3] = x` does. A scalar in the way, or a
    number segment on an object, raises, which is status 1."""
    if not parts:
        return value
    part, rest = parts[0], parts[1:]
    if node is None:
        node = container_for(part)
    if isinstance(node, list):
        if not is_index(part):
            raise TypeError(part)
        i = int(part)
        if i >= len(node):
            node.extend([None] * (i + 1 - len(node)))
        node[i] = assign(node[i], rest, value)
    elif isinstance(node, dict):
        if is_index(part):
            raise TypeError(part)
        node[part] = assign(node.get(part), rest, value)
    else:
        raise TypeError(part)
    return node


def refuse(name):
    """`NaN` and `Infinity` are not JSON, which python reads unless told not to."""
    raise ValueError(name)


def load(text):
    return json.loads(text, parse_constant=refuse, parse_int=Num, parse_float=Num)


def main():
    if op == "valid":
        load(args[0])
        return 0

    data = load(args[0])
    path = args[1] if len(args) > 1 else ""

    if op == "get":
        emit(walk(data, path))
    elif op == "keys":
        target = walk(data, path)
        if isinstance(target, dict):
            for k in sorted(target.keys()):
                print(k)
        elif isinstance(target, list):
            for i in range(len(target)):
                print(i)
        else:
            return 1
    elif op == "type":
        print(kind(walk(data, path)))
    elif op == "length":
        target = walk(data, path)
        if target is None:
            print(0)
        elif isinstance(target, (dict, list, str)):
            print(len(target))
        else:
            return 1
    elif op == "pretty":
        print(dump(data, "  "))
    elif op == "compact":
        print(dump(data))
    elif op == "set":
        value = args[2]
        if args[3] == "json":
            try:
                value = load(value)
            except ValueError:
                pass
        data = assign(data, [p for p in path.split("\x1f") if p], value)
        print(dump(data))
    elif op == "delete":
        parts = [p for p in path.split("\x1f") if p]
        if not parts:
            return 1
        print(dump(without(data, parts)))
    elif op == "merge":
        # Shallow, and deliberately. jq's `*` recurses into objects where this
        # replaces them, so one call built a different document depending on
        # the tool; the contract is that the right operand replaces a key
        # rather than merging into it.
        other = load(args[1])
        if not (isinstance(data, dict) and isinstance(other, dict)):
            return 1
        data.update(other)
        print(dump(data))
    else:
        return 2
    return 0


try:
    sys.exit(main())
except (KeyError, IndexError, TypeError, ValueError):
    sys.exit(1)
PYTHON
${doc}
NUTSHELL_JSON_DOCUMENT
    # Not what a shell gives for a python that could not be started either.
    [ "$rc" -eq 0 ] || return 1
}

_json_get_python()     { _json_py get "$1" "${2:-}"; }
_json_set_python()     { _json_py set "$1" "$2" "$3" "$4"; }
_json_keys_python()    { _json_py keys "$1" "${2:-}"; }
_json_valid_python()   { _json_py valid "$1"; }
_json_pretty_python()  { _json_py pretty "$1"; }
_json_compact_python() { _json_py compact "$1"; }
_json_type_python()    { _json_py type "$1" "${2:-}"; }
_json_length_python()  { _json_py length "$1" "${2:-}"; }
_json_merge_python()   { _json_py merge "$1" "$2"; }
_json_delete_python()  { _json_py delete "$1" "$2"; }
