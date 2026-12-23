#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/toml/impl/awk_tables.sh - TOML's keys and tables, for an awk program
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# The part two programs have in common: `strict.sh`, which asks whether a file may
# be read by a tool, and `awk_json.sh`, which writes one as JSON. Both have to know
# which key path a line names and what may be made of it when, by the rules TOML
# gives, and refuse what is made twice.
#
# A program put after this text gives `made`, called for each table, array of
# tables, element of one and key as it comes to be.

[ -n "${_NUTSHELL_TOML_IMPL_AWK_TABLES_SH:-}" ] && return 0
_NUTSHELL_TOML_IMPL_AWK_TABLES_SH=1

# `kind` holds what made each path: `table` its own header, `above` the header of
# one under it, `dotted` a dotted key, `rows` an array of tables, `value` a key. A
# path through an array of tables carries the number of its last element, so a
# table under one element is another than its namesake under the next.
# shellcheck disable=SC2034  # read by the programs that begin with it
_TOML_AWK_TABLES='
function bad() { refused = 1; exit 1 }
function trimmed(t) { sub(/^[ \t]+/, "", t); return t }

# `s` is what is next of the line, a piece of it at a time: cutting a token off the
# whole of a long line copies the line for each. A token that does not fit has the
# piece made longer.
function more(n) {
    if (pos > length(line)) return 0
    s = s substr(line, pos, n); pos += n
    return 1
}

# A quoted key without its escapes, so two spellings of a key are one. One with
# another escape than of a quote or a backslash is not read here: it may spell a key
# that is there already, or be none TOML has.
function plainly(key,   out, i, c) {
    out = ""
    while (i = index(key, "\\")) {
        c = substr(key, i + 1, 1)
        if (c != "\"" && c != "\\") bad()
        out = out substr(key, 1, i - 1) c
        key = substr(key, i + 2)
    }
    return out key
}

# The key path `s` begins with, taken off it into `part`, and how many it has.
# `spelt` is each as it was written, without its quotes, and `quote_of` the quote.
function keys(   seg, n, q) {
    n = 0
    while (1) {
        if (length(s) < 256) more(1024)
        s = trimmed(s)
        if (match(s, /^[A-Za-z0-9_-]+/)) seg = substr(s, 1, RLENGTH)
        else if (match(s, /^\047[^\047]*\047/)) seg = substr(s, 2, RLENGTH - 2)
        else if (match(s, /^"([^"\\]|\\.)*"/)) seg = substr(s, 2, RLENGTH - 2)
        else if (s ~ /^["\047]/ && more(length(s))) continue
        else bad()
        q = substr(s, 1, 1)
        s = substr(s, RLENGTH + 1)
        n++
        spelt[n] = seg; quote_of[n] = (q == "\"" || q == "\047") ? q : ""
        part[n] = (q == "\"" ? plainly(seg) : seg)
        s = trimmed(s)
        if (substr(s, 1, 1) != ".") return n
        s = substr(s, 2)
    }
}

# What the key path just read makes as a header, which leaves in `at` the table the
# keys under it are of.
function header(rows,   i, p, above) {
    p = ""
    for (i = 1; i <= parts; i++) {
        above = p
        p = p "\037" part[i]
        if (i == parts) break
        if (!(p in kind)) { kind[p] = "above"; made(p, above, i, "table") }
        else if (kind[p] == "value") bad()
        else if (kind[p] == "rows") p = p "\036" count[p]
    }
    if (rows) {
        if (!(p in kind)) { kind[p] = "rows"; made(p, above, i, "array") }
        else if (kind[p] != "rows") bad()
        at = p "\036" (++count[p])
        made(at, p, 0, "table")
        return
    }
    if (!(p in kind)) made(p, above, i, "table")
    else if (kind[p] != "above") bad()
    kind[p] = "table"; at = p
}

# What the key path just read makes in the table `p`, and the path of its value.
function pair(p,   i, above) {
    for (i = 1; i < parts; i++) {
        above = p
        p = p "\037" part[i]
        if (!(p in kind)) { kind[p] = "dotted"; made(p, above, i, "table") }
        else if (kind[p] != "dotted") bad()
    }
    above = p
    p = p "\037" part[parts]
    if (p in kind) bad()
    kind[p] = "value"; made(p, above, i, "value")
    return p
}
'
