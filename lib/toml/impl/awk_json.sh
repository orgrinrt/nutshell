#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/toml/impl/awk_json.sh - TOML written as JSON by awk, with no tree in bash
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# The way a large file takes to its JSON. The reader in bash keeps a file as a tree
# every question is answered from, and pays for each key of it; a file that is only
# to be JSON needs none, and awk reads a megabyte in the time bash reads a fifteenth
# of one. The text is the one the reader in bash and `lib/toml/emit.sh` write, to
# the byte: a number as it was spelled, a date in RFC 3339, the keys in the order
# they came to be.
#
# It answers for what it can write so, and leaves the rest to that reader: what is
# no TOML, since only the reader names the line and the reason.
#
# An awk that takes a text for characters and not for bytes, as the one of a recent
# macOS does whatever the locale, cannot say whether the bytes are UTF-8, so it is
# told, and leaves a character past ASCII given by its number as well.

[ -n "${_NUTSHELL_TOML_IMPL_AWK_JSON_SH:-}" ] && return 0
_NUTSHELL_TOML_IMPL_AWK_JSON_SH=1

use deps super::toml::impl::awk_tables

# Every value is a node: `type` of it, `text` the JSON of a scalar, `name` the JSON
# of its key, and `first`, `last` and `next_of` the nodes in it in their order.
# `node_of` is the node a key path leads to.
_TOML_JSON_AWK='
function node(up, key, what) {
    type[++nodes] = what; name[nodes] = key
    if (up in last) next_of[last[up]] = nodes; else first[up] = nodes
    last[up] = nodes
    return nodes
}
function made(p, above, i, what,   key) {
    key = ""
    if (i) {
        key = "\"" (quote_of[i] == "\"" ? escaped(spelt[i]) : plain(spelt[i])) "\":"
    }
    node_of[p] = node(node_of[above], key, what)
}

# A text with nothing to undo, as the inside of a JSON string.
function plain(t) {
    if (t !~ /[\\"\t\n]/) return t
    gsub(/\\/, "&&", t); gsub(/"/, "\\\"", t); gsub(/\t/, "\\t", t); gsub(/\n/, "\\n", t)
    return t
}
# The inside of a string in double quotes as that of a JSON one. Over several lines
# a backslash at the end of one takes away what is blank up to the next text. The
# text is split at its backslashes, and what is made of it is put together in `o`
# and added to `out` a few KB at a time: cutting each escape off the whole, or adding
# each to the whole, copies all of a long string once an escape.
function escaped(t, lines,   out, o, part_at, n, i, c, code) {
    if (t !~ /[\\"\t\n]/) return t
    n = split(t, part_at, /\\/); out = ""; o = plain(part_at[1])
    for (i = 2; i <= n; i++) {
        if (length(o) > 4096) { out = out o; o = "" }
        t = part_at[i]; c = substr(t, 1, 1)
        # Nothing between two backslashes: the second is what the first escapes.
        if (c == "") { if (i == n) bad(); o = o "\\\\" plain(part_at[++i]) }
        else if (index("btnfr\"", c)) o = o "\\" c plain(substr(t, 2))
        else if (c == "u" || c == "U") {
            c = substr(t, 2, c == "u" ? 4 : 8)
            if (c !~ /^[0-9A-Fa-f]+$/ || length(c) != (substr(t, 1, 1) == "u" ? 4 : 8)) bad()
            code = number(c, 16)
            if (code < 1 || code > 1114111 || (code >= 55296 && code <= 57343)) bad()
            if (code == 34 || code == 92) o = o "\\"
            if (code in CONTROL) o = o CONTROL[code]
            else if (code < 32) o = o sprintf("\\u%04x", code)
            else o = o character(code)
            o = o plain(substr(t, length(c) + 2))
        }
        else if (lines && match(t, /^[ \t]*\n[ \t\n]*/)) o = o plain(substr(t, RLENGTH + 1))
        else bad()
    }
    return out o
}

function character(code) {
    if (code < 128) return sprintf("%c", code)
    if (utf8) bad()
    if (code < 2048) return sprintf("%c%c", 192 + int(code / 64), 128 + code % 64)
    if (code < 65536) return sprintf("%c%c%c", 224 + int(code / 4096), 128 + int(code / 64) % 64, 128 + code % 64)
    return sprintf("%c%c%c%c", 240 + int(code / 262144), 128 + int(code / 4096) % 64, 128 + int(code / 64) % 64, 128 + code % 64)
}

function number(digits, base,   i, n) {
    digits = toupper(digits); n = 0
    for (i = 1; i <= length(digits); i++) n = n * base + index("0123456789ABCDEF", substr(digits, i, 1)) - 1
    return n
}

# The next line of the text, or no more of it. Its bytes are UTF-8 where taking
# each whole sequence away leaves none past ASCII.
function next_line(   rest) {
    if ((getline line) <= 0) return 0
    sub(/\r$/, "", line)
    if (line ~ /[\001-\010\013-\037\177]/) bad()
    if (!utf8 && line ~ /[\200-\377]/) {
        rest = line
        gsub(/[\302-\337][\200-\277]|\340[\240-\277][\200-\277]|[\341-\354\356\357][\200-\277][\200-\277]|\355[\200-\237][\200-\277]|\360[\220-\277][\200-\277][\200-\277]|[\361-\363][\200-\277][\200-\277][\200-\277]|\364[\200-\217][\200-\277][\200-\277]/, "", rest)
        if (rest ~ /[\200-\377]/) bad()
    }
    s = substr(line, 1, 1024); pos = 1025
    return 1
}
function _blanks() {
    while (1) {
        sub(/^[ \t]+/, "", s)
        if (s != "" || !more(1024)) return
    }
}
# Blanks, comments and line ends, as an array has them between its values.
function _gap() {
    while (1) {
        _blanks()
        if (s != "" && substr(s, 1, 1) != "#") return
        if (!next_line()) bad()
    }
}
function _line_done() { _blanks(); if (s != "" && substr(s, 1, 1) != "#") bad() }

# A string over several lines, from after the quotes that open it. `b` is the end of
# `body`, which goes to it a few KB at a time as in `escaped`.
function long_text(q,   body, b, n) {
    body = b = ""
    if (length(s) < 8) more(1024)
    if (s == "" && !next_line()) bad()
    while (1) {
        if (length(s) < 8) more(1024)
        if (length(b) > 4096) { body = body b; b = "" }
        if (s == "") { b = b "\n"; if (!next_line()) bad(); continue }
        if (q == "\"" ? match(s, /^([^"\\]|\\.)+/) : match(s, /^[^\047]+/)) {
            b = b substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
            continue
        }
        # Alone at the end of the piece, a backslash waits for what it escapes, and at
        # the end of the line for the lines after it.
        if (substr(s, 1, 1) == "\\") { if (!more(1024)) { b = b "\\"; s = "" }; continue }
        n = 0
        while (substr(s, n + 1, 1) == q) n++
        s = substr(s, n + 1)
        if (n < 3) { b = b substr("\"\"\047\047", q == "\"" ? 1 : 3, n); continue }
        if (n > 5) bad()
        body = body b substr("\"\"\047\047", q == "\"" ? 1 : 3, n - 3)
        return q == "\"" ? escaped(body, 1) : plain(body)
    }
}

function value(id,   c, up, child, p, scope) {
    _blanks()
    if (length(s) < 8) more(1024)
    c = substr(s, 1, 1)
    if (c == "\"" || c == "\047") {
        type[id] = "text"
        if (substr(s, 1, 3) == c c c) { s = substr(s, 4); text[id] = "\"" long_text(c) "\""; return }
        while (!(c == "\"" ? match(s, /^"([^"\\]|\\.)*"/) : match(s, /^\047[^\047]*\047/))) if (!more(length(s))) bad()
        up = substr(s, 2, RLENGTH - 2); s = substr(s, RLENGTH + 1)
        text[id] = "\"" (c == "\"" ? escaped(up) : plain(up)) "\""
        return
    }
    if (c != "[" && c != "{") { type[id] = "text"; text[id] = scalar(); return }
    # The reader in bash calls itself for each level, and this does.
    if (++deep > 200) bad()
    s = substr(s, 2)
    if (c == "[") {
        type[id] = "array"
        while (1) {
            _gap()
            if (substr(s, 1, 1) == "]") break
            value(node(id, "", "value"))
            _gap()
            c = substr(s, 1, 1)
            if (c == "]") break
            if (c != ",") bad()
            s = substr(s, 2)
        }
        s = substr(s, 2); deep--
        return
    }
    type[id] = "table"; scope = "\035" (++scopes); node_of[scope] = id
    _blanks()
    if (substr(s, 1, 1) != "}") while (1) {
        _blanks()
        parts = keys()
        if (substr(s, 1, 1) != "=") bad()
        s = substr(s, 2)
        value(node_of[pair(scope)])
        _blanks()
        c = substr(s, 1, 1)
        if (c == "}") break
        if (c != ",") bad()
        s = substr(s, 2)
    }
    s = substr(s, 2); deep--
}

# A number, a boolean, a date or a time.
function scalar(   t, v) {
    if (length(s) < 128) more(1024)
    if (!match(s, /^[A-Za-z0-9_.:+-]+/)) bad()
    t = substr(s, 1, RLENGTH)
    if (RLENGTH > 100) bad()
    s = substr(s, RLENGTH + 1)
    if (t == "true" || t == "false") return t
    if (t ~ DATE && s ~ /^ [0-9][0-9]:/) {
        s = substr(s, 2); match(s, /^[A-Za-z0-9_.:+-]+/)
        t = t "T" substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
    }
    v = t; gsub(/_/, "", v); sub(/^[+]/, "", v)
    if (t ~ INTEGER) {
        # Of as many digits, the order of the texts is that of the numbers.
        sub(/^-/, "", t); gsub(/[_+]/, "", t)
        if (length(t) > 19 || (length(t) == 19 && (t "") > "9223372036854775807" && v != "-9223372036854775808")) bad()
        return v == "-0" ? "0" : v
    }
    if (t ~ /^0x[0-9A-Fa-f](_?[0-9A-Fa-f])*$/) return based(substr(v, 3), 16, 16)
    if (t ~ /^0o[0-7](_?[0-7])*$/) return based(substr(v, 3), 8, 21)
    if (t ~ /^0b[01](_?[01])*$/) return based(substr(v, 3), 2, 63)
    if (t ~ /[.eE]/ && t ~ FLOAT) return v
    t = toupper(t)
    if (t ~ MOMENT && there(t)) return "\"" t "\""
    return bad()
}
# The digits of a base in decimal, of 63 bits at most, seven digits a part, since a
# double holds no more than 53 bits whole.
function based(digits, base, most,   i, j, n, carry, part_of, out) {
    sub(/^0+/, "", digits)
    if (length(digits) > most || (base == 16 && length(digits) == 16 && digits !~ /^[1-7]/)) bad()
    n = 1; part_of[1] = 0
    for (i = 1; i <= length(digits); i++) {
        carry = number(substr(digits, i, 1), base)
        for (j = 1; j <= n; j++) {
            carry += part_of[j] * base
            part_of[j] = carry % 10000000; carry = int(carry / 10000000)
        }
        if (carry) part_of[++n] = carry
    }
    out = part_of[n]
    for (j = n - 1; j; j--) out = out sprintf("%07d", part_of[j])
    return out
}
# Whether the calendar and the clock have it, as `_tv_exists` in `bash_lex.sh` asks.
function there(t,   y, m, d) {
    if (substr(t, 5, 1) == "-") {
        y = substr(t, 1, 4) + 0; m = substr(t, 6, 2) + 0; d = substr(t, 9, 2) + 0
        if (m < 1 || m > 12 || d < 1) return 0
        if (d > (m == 2 ? (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) ? 29 : 28) : (m == 4 || m == 6 || m == 9 || m == 11) ? 30 : 31)) return 0
        t = substr(t, 12)
        if (t == "") return 1
    }
    if (substr(t, 1, 2) > 23 || substr(t, 4, 2) > 59 || substr(t, 7, 2) > 60) return 0
    if (!match(t, /[+-]/)) return 1
    return substr(t, RSTART + 1, 2) <= 23 && substr(t, RSTART + 4, 2) <= 59
}

function write(id,   c) {
    if (type[id] == "text") { printf "%s", text[id]; return }
    printf "%s", (type[id] == "array" ? "[" : "{")
    for (c = (id in first) ? first[id] : 0; c; c = (c in next_of) ? next_of[c] : 0) {
        if (c != first[id]) printf ","
        if (name[c] != "") printf "%s", name[c]
        write(c)
    }
    printf "%s", (type[id] == "array" ? "]" : "}")
}

BEGIN {
    if (!utf8 && length("\303\251") != 2) exit 3
    CONTROL[8] = "\\b"; CONTROL[9] = "\\t"; CONTROL[10] = "\\n"; CONTROL[12] = "\\f"; CONTROL[13] = "\\r"
    INTEGER = "^[+-]?(0|[1-9](_?[0-9])*)$"
    FLOAT = "^[+-]?(0|[1-9](_?[0-9])*)([.][0-9](_?[0-9])*)?([eE][+-]?[0-9](_?[0-9])*)?$"
    d = "[0-9][0-9]"; DATE = "^" d d "-" d "-" d "$"
    clock = d ":" d ":" d "([.][0-9]+)?"
    MOMENT = "^(" d d "-" d "-" d "(T" clock "(Z|[+-]" d ":" d ")?)?|" clock ")$"
    at = ""; nodes = 1; type[1] = "table"; node_of[""] = 1
    while (next_line()) {
        _blanks()
        if (s == "" || substr(s, 1, 1) == "#") continue
        if (substr(s, 1, 1) == "[") {
            rows = (substr(s, 1, 2) == "[[")
            s = substr(s, rows ? 3 : 2)
            parts = keys()
            if (rows ? substr(s, 1, 2) != "]]" : substr(s, 1, 1) != "]") bad()
            s = substr(s, rows ? 3 : 2)
            header(rows)
        } else {
            parts = keys()
            if (substr(s, 1, 1) != "=") bad()
            s = substr(s, 2)
            value(node_of[pair(at)])
        }
        _line_done()
    }
    write(1)
    exit 0
}
'

# Usage: _toml_awk_json <text> -> `_ta_json`, the text as compact JSON; returns 1
# where it is for the reader in bash
#[pub(lib)]
_toml_awk_json() {
    local LC_ALL=C rc=0
    _ta_json=""
    deps_has awk || return 1
    # A line cannot show the carriage return the last one ends with.
    [[ "$1" != *$'\r' ]] || return 1
    _ta_run "$1" 0 || rc=$?
    if (( rc == 3 )); then
        use super::validate::utf8
        is_utf8 "$1" && _ta_run "$1" 1 && rc=0
    fi
    (( rc == 0 )) && [[ -n "$_ta_json" ]]
}

# _ta_run <text> <1 where it is known for UTF-8> -> `_ta_json`; rc 3 where awk has
# to be told that
_ta_run() {
    _ta_json="$(printf '%s\n' "$1" | { LC_ALL=C; export LC_ALL; deps_run awk -v utf8="$2" "$_TOML_AWK_TABLES$_TOML_JSON_AWK"; } 2>/dev/null
        exit "${PIPESTATUS[1]}")"
}
