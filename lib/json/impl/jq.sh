#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/json/impl/jq.sh - JSON through jq
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# One of three interchangeable backends behind `lib/json.sh`, which dispatches
# on `_JSON_IMPL`. Nothing here is called directly; the module's public
# functions pick a backend and forward.
#
# Sourced by json.sh when jq is present. All available backends are loaded
# rather than only the selected one, so a caller (or a test) can move
# `_JSON_IMPL` and get the implementation it named.
#
# `-c` and `-S` on everything that returns a document. Without `-c` jq formats
# where python and perl print compact, and `-S` sorts object keys, which is the
# only order all three can produce: a perl hash does not preserve insertion
# order and JSON::PP cannot invent one.
# =============================================================================

# A guard of its own rather than `nut_once`, which reads `BASH_SOURCE` and uses
# `printf -v`. A file on the floor cannot ask a bash-only function whether it
# has been loaded: under a POSIX shell `nut_once` is not found, the `|| return
# 0` returns from the whole file, and the module then defines nothing while
# reporting success.
[ -n "${_NUTSHELL_JSON_IMPL_JQ_SH:-}" ] && return 0
_NUTSHELL_JSON_IMPL_JQ_SH=1

use deps string super::json::utf8

# _jq_lit <segment> -> `_jq_e`, the segment as a jq string literal
# Backslash first, or the quote's backslash is escaped again.
_jq_lit() {
    _jq_e="$1"
    str_replace "$_jq_e" '\' '\\' _jq_e
    str_replace "$_jq_e" '"' '\"' _jq_e
    _jq_e="\"${_jq_e}\""
}

# _jq_path <segments> -> a jq path expression
#
# The segments of a path joined by the unit separator, split by the caller
# (`json.sh`), so a key that holds a dot is one segment. Every function here
# used to build its own by putting a dot in front of the whole path, which is
# wrong for any segment that is a number: `.1` is not the second element of an
# array, it is the number 0.1, so `json_get '[10,20]' 1` answered `0.1`.
# Bracket form for both kinds, and a name is quoted so a key holding a dash or
# a space stays one segment.
_jq_path() {
    local rest="${1:-}" expr="." seg
    while [ -n "$rest" ]; do
        case "$rest" in
            *"$_JSON_US"*) seg="${rest%%"$_JSON_US"*}"; rest="${rest#*"$_JSON_US"}" ;;
            *)             seg="$rest"; rest="" ;;
        esac
        [ -z "$seg" ] && continue
        case "$seg" in
            *[!0-9]*) _jq_lit "$seg"; expr="${expr}[${_jq_e}]" ;;
            *)        expr="${expr}[${seg}]" ;;
        esac
    done
    printf '%s' "$expr"
}

# One jq run per call, and one program that every call reads its document with.
#
# The document goes in twice. jq reads it as JSON, and it is one value and no
# more: trailing text, a second value and nothing at all are all "not JSON". And
# it stands as text in `$raw`, which only the checks look at: read as text, a
# character that falls across jq's read buffer comes out as U+FFFD, in jq 1.7 with
# `-R` past about 8 KB, so nothing a caller gets is ever taken from there.
# jq's own reader is more generous than JSON is (`01`, `.5`, `1.`, `+1`, `NaN`
# and `Infinity` are all numbers to it), so the text is checked first against
# what JSON allows, by one anchored pattern with no backtracking. A `gsub` and
# a `scan` over the text did the same and are quadratic in jq 1.7: a megabyte of
# small tokens took minutes.
#
# jq reads a byte that is not UTF-8 as U+FFFD and says nothing, and a document
# with one is not JSON. A text that comes to hold U+FFFD may have had one of those
# or the character itself, which only the bytes tell, so the run ends with 8 and
# `_jq_doc` looks at them, then runs again with `$sure`. It is the text that is
# asked and not the value, which has lost what stood under a key given twice.
#
# A path is walked here, in jq, by what each node is: a segment of digits
# indexes an array and is just a key on an object, `"0"` included, and any other
# segment on an array is not there. Building the walk as `.a[0]` made a digit
# key on an object an error, and a path that leads nowhere an exit of 5, which
# is jq's own and outside the status this module gives. `halt_error` ends the
# run with the status chosen, 1 for "not there".
#
# A number comes out as the document wrote it, which jq does not do for every
# one: 1.7 spells `1e3` as `1E+3` and `0.00000001` as `1E-8`, and 1.6 prints the
# double it made. A run whose answer holds a number and whose text holds one of
# those ends with 7 or 9, and `_jq_doc` runs again over the document with each number
# in a string behind a mark no string in it begins with (`_jq_marked`). A number
# is then text like any other, and `put` writes it without its quotes.
_JQ_READ_DEFS='
def strict:
    test("\\A(?:\"(?:[^\"\\\\\\x00-\\x1f]|\\\\.)*+\"|[ \\t\\r\\n\\[\\]{},:]++|-?(?:0|[1-9][0-9]*+)(?:\\.[0-9]++)?(?:[eE][+-]?[0-9]++)?(?![0-9.eE+\\-])|true|false|null)*+\\z");
def step($s):
    if type == "object" then (if has($s) then .[$s] else empty end)
    elif type == "array" then
        (if ($s | test("^[0-9]+\\z")) then
            (($s | tonumber) as $i | if $i < length then .[$i] else empty end)
         else empty end)
    else empty end;
def at($p): if ($p | length) == 0 then . else (step($p[0]) | at($p[1:])) end;
def nope: "" | halt_error(1);
# Whether a text has, outside its strings, a number this jq would respell. One
# linear pass, over the text of the document and not what jq prints.
def keeps: (1.50 | tojson) == "1.50";
def respelt:
    (if keeps then "[0-9][eE]|0\\.0{6}[0-9]" else "[0-9][.eE]|[0-9]{16}|-0" end) as $n
    | test("\\A(?:\"(?:[^\"\\\\]|\\\\.)*+\"|(?!" + $n + ")[^\"])*+(?:" + $n + ")");
def odd: $m == "" and ([.. | numbers] | length > 0) and (($raw | respelt) or ($v | respelt));
def blank: test("[^ \\t\\r\\n]") | not;
def doc:
    if $m != "" then input
    elif $raw | (strict | not) or blank then nope
    else ([try limit(2; inputs) catch nope]) as $all
        | if ($all | length) != 1 then nope else $all[0] end
        | if ($sure | not) and ($raw | contains("\ufffd")) then "" | halt_error(8) else . end
    end;
# Whether a text is one JSON value.
def parses: strict and (blank | not) and (try (fromjson | true) catch false);
# A value given to a write: the JSON it is, and a string where it is none. Of a
# marked document it is what follows on stdin, so it is asked for after `doc`, and
# is not there where it was none, which ends the run before with 9 and not 7.
def value: . as $t
    | if $m != "" then (if $json then input else $t end)
      elif parses then fromjson
      else $t end;
# The text of a marked value, `$ind` a level of its indentation, or none.
def text($pad; $ind):
    ($pad + $ind) as $in
    | (if $ind == "" then ["", "", ":"] else ["\n" + $in, "\n" + $pad, ": "] end) as [$open, $close, $colon]
    | if type == "object" and . != {} then
        "{" + ([keys[] as $k | $open + ($k | tojson) + $colon + (.[$k] | text($in; $ind))] | join(",")) + $close + "}"
      elif type == "array" and . != [] then
        "[" + (map($open + text($in; $ind)) | join(",")) + $close + "]"
      elif type == "string" and startswith($m) then ltrimstr($m)
      else tojson end;
# What a run prints of a value, or 7 where jq would respell a number of it, 9 where
# the value it was given is no JSON besides.
def put($ind): if odd then "" | halt_error(if $v | parses then 7 else 9 end) elif $m == "" then . else text(""; $ind) end;
def put: put("");
def segs: $segs | split("\u001f") | map(select(. != ""));
# The document without what the path leads to, and as it was where it leads
# nowhere: a missing parent, a scalar on the way, an index past the end.
def without($p):
    if [step($p[0])] == [] then .
    elif ($p | length) == 1 then
        (if type == "array" then del(.[$p[0] | tonumber]) else del(.[$p[0]]) end)
    elif type == "array" then .[$p[0] | tonumber] |= without($p[1:])
    else .[$p[0]] |= without($p[1:]) end;
def read(f):
    ([doc | at(segs)]) as $r
    | if ($r | length) == 0 then nope else $r[0] | f end;
'

# _jq_marked <text> -> the text with every number outside a string in one, behind
# the mark `$_jq_m`: `[1e3]` as `["<mark>1e3"]`. The two controls that carry a
# number between the passes stand in no JSON text. Bytes, so what a character is
# does not matter to it, and linear in the text.
_jq_marked() {
    local n e
    n="$(printf '\001')"; e="$(printf '\002')"
    printf '%s\n' "$1" | { LC_ALL=C; export LC_ALL; deps_run sed -E \
        "s/(\"[^\"\\\\]*(\\\\.[^\"\\\\]*)*\")|(-?[0-9][0-9.eE+-]*)/\\1$n\\3$e/g; s/$n$e//g; s/$n/\"$_jq_m/g; s/$e/\"/g"; }
}

# _jq_mark_for <text> -> `_jq_m`, a mark that no string of the text begins with:
# a character of the private use area, repeated until the text has no such run,
# with one written as an escape counted as the character.
_jq_mark_for() {
    local t="$1" ch
    ch="$(printf '\356\200\200')"
    case "$t" in *'\ue000'* | *'\uE000'*)
        str_replace "$t" '\ue000' "$ch" t
        str_replace "$t" '\uE000' "$ch" t ;;
    esac
    _jq_m="$ch"
    while :; do
        case "$t" in *"$_jq_m"*) _jq_m="$_jq_m$_jq_m" ;; *) return 0 ;; esac
    done
}

# _jq_doc <json> <segments> <value> <program> [<jq option>...] -> what the program
# prints, `$v` in it a value to read as JSON; status 1 where the document is not one JSON value
# or the program ends the run or fails, 2 where jq could not be given it. jq's own
# statuses never get out.
_jq_doc() {
    local json="$1" segs="${2:-}" value="$3" program="$4" sure=false parses=true rc=0 _jq_m=""
    shift 4
    while :; do
        # The text on fd 3 and the document on stdin, each from a pipe: a
        # here-document is a file in a temporary directory, which may not be there
        # and is no place for what a caller holds. jq reads the text whole first.
        { printf '%s\n' "$json" | {
            if [ -n "$_jq_m" ]; then _jq_marked "$json"; [ "$parses" = false ] || _jq_marked "$value"; else printf '%s\n' "$json"; fi \
                | deps_run jq -n -S --rawfile raw /dev/fd/3 \
                --arg segs "$segs" --argjson sure "$sure" --argjson json "$parses" --arg v "$value" --arg m "$_jq_m" \
                "$@" ${_jq_m:+-r} "${_JQ_READ_DEFS} $program" 3<&4 4<&-
        } 4<&0; } 2>/dev/null || rc=$?
        if [ "$rc" -eq 8 ] && [ "$sure" = false ]; then
            _json_utf8 "$json" || return 1
            sure=true rc=0
        elif { [ "$rc" -eq 7 ] || [ "$rc" -eq 9 ]; } && [ -z "$_jq_m" ]; then
            [ "$rc" -eq 7 ] || parses=false
            _jq_mark_for "$json$value$*"
            rc=0
        else break
        fi
    done
    case "$rc" in
        0) ;;
        # jq could not read a file it was given or could not write its answer. The
        # first is no word on the document, and is told by trying it with none.
        2)
            if deps_run jq -n --rawfile raw /dev/fd/3 '""' 3</dev/null >/dev/null 2>&1; then rc=1
            else echo "json: jq cannot read what it is given here, which takes /dev/fd and jq 1.6" >&2
            fi ;;
        *) rc=1 ;;
    esac
    return "$rc"
}

# _jq_read <json> <segments> <program over the node, in `f`> -> what it prints,
# strings bare; the statuses of `_jq_doc`, and 1 where the path leads nowhere
_jq_read() { _jq_doc "$1" "${2:-}" "" "read($3)" -c -r; }

# A string is printed bare, one of a marked document too.
_json_get_jq() {
    _jq_read "${1:-}" "${2:-}" 'if type == "string" and ($m == "" or (startswith($m) | not)) then . else put end'
}

# _jq_long <value> -> status 0 where a value may be more than one argument holds,
# 128 KB on linux, at four bytes a character
_jq_long() { [ "${#1}" -gt 32000 ]; }

# _jq_pair <document> <value> <program> -> the program over the two, as `$d` and
# `$new`, read as one document `[<document>,<value>]`, so that the value comes on
# the pipe. Each is known for one JSON value before, since `1,2` would be two.
_jq_pair() { _jq_doc "[$1,$2]" "" "" "doc as [\$d, \$new] | $3" -c; }

_json_set_jq() {
    # The value goes in as an argument and never as part of the program, where
    # `[env]` would run. One shaped like JSON that is none is a string too. A long
    # one goes with the document, a string of it written as JSON.
    local expr new="$3"
    expr="$(_jq_path "${2:-}")"
    if _jq_long "$new"; then
        _json_valid_jq "$1" || return $?
        if [ "$4" != json ] || ! _json_valid_jq "$new"; then
            use super::json::build && _json_quote "$new" || return 1
            new="$_json_q"
        fi
        _jq_pair "$1" "$new" "\$d | $expr = \$new | put"
    elif [ "$4" = json ]; then
        _jq_doc "${1:-}" "" "$3" "doc as \$d | (\$v | value) as \$new | \$d | $expr = \$new | put" -c
    else
        _jq_doc "${1:-}" "" "" "doc | $expr = \$t | put" -c --arg t "$3"
    fi
}

_json_keys_jq() {
    # Status 1 where there is no such path or it holds a scalar, as the other
    # readers give.
    _jq_read "${1:-}" "${2:-}" 'if type == "array" then range(length) elif type == "object" then keys[] else nope end'
}

_json_valid_jq()   { _jq_doc "${1:-}" "" "" 'doc | empty'; }
_json_pretty_jq()  { _jq_doc "${1:-}" "" "" 'doc | put("  ")' --indent 2; }
_json_compact_jq() { _jq_doc "${1:-}" "" "" 'doc | put' -c; }

_json_type_jq() {
    _jq_read "${1:-}" "${2:-}" 'type'
}

# A string is counted in characters, null is empty, and a number or a boolean has
# no length: status 1, as the reader in bash gives. jq would count the size of a
# number and refuse a boolean.
_json_length_jq() {
    _jq_read "${1:-}" "${2:-}" 'if type == "array" or type == "object" or type == "string" then length elif type == "null" then 0 else nope end'
}

# `*` recurses into objects where python's `update` and perl's slice assignment
# replace them, so one call built a different document depending on the tool.
# `+` is the shallow one: the right operand replaces a key rather than merging
# into it. Two objects and nothing else, since `+` also joins arrays and takes a
# null for nothing.
_json_merge_jq() {
    local both='if ($d | type) == "object" and ($new | type) == "object" then $d + $new | put else nope end'
    if _jq_long "$2"; then
        _json_valid_jq "$1" && _json_valid_jq "$2" && _jq_pair "$1" "$2" "$both"
    else
        _jq_doc "$1" "" "$2" "doc as \$d | (\$v | value) as \$new | $both" -c
    fi
}

_json_delete_jq() {
    _jq_doc "$1" "${2:-}" "" 'if (segs | length) == 0 then nope else doc | without(segs) | put end' -c
}
