#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/toml/impl/strict.sh - the files a tool may answer for
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# A tool that reads what TOML 1.0 refuses would give a file one answer where it
# is installed and another where it is not. So the text is looked at before the
# tool's reading of it is taken, and what the tool may be lax on goes to the
# reader in bash, which reads it or refuses it by its line. A file may be sent
# there for nothing, which is only slower.
#
# taplo 0.10 refuses a value TOML does not have, and lets some tables be made
# twice: `[a.b]`, `[a]`, `[a]`, and inside an element of an array of tables one
# that a dotted key, an inline table or an array has made already, and an inline
# table with a key twice. So what makes each table is followed through the file, by
# the rules TOML gives, and taplo answers where nothing is made twice.
#
# mikefarah yq 4.44 takes any table and any key twice, `1__0`, `.5`, `5.` and `\e`
# among others, and reads a header with no key of its own as something else:
# `[a]` and then `[c]` loses `a`, `[[a]]` and then `[b.c]` puts the keys of `b.c`
# in `a`. So it answers only for a plain file: every header and key of bare
# words, each header with a key under it, and each value a scalar or an array of
# them on the one line.

[ -n "${_NUTSHELL_TOML_IMPL_STRICT_SH:-}" ] && return 0
_NUTSHELL_TOML_IMPL_STRICT_SH=1

use deps

# `kind` holds what made each path: `table` its own header, `above` the header of
# one under it, `dotted` a dotted key, `rows` an array of tables, `value` a key. A
# path through an array of tables carries the number of its last element, so a
# table under one element is another than its namesake under the next.
_TOML_STRICT_AWK='
function bad() { refused = 1; exit 1 }
function blanks() { sub(/^[ \t]+/, "", s) }

# A quoted key without its escapes, so two spellings of a key are one. One with a
# character by its number is not read here.
function plainly(key,   out, i, c) {
    if (key ~ /\\[uU]/) bad()
    out = ""
    while (i = index(key, "\\")) {
        c = substr(key, i + 1, 1)
        out = out substr(key, 1, i - 1) (c == "\"" || c == "\\" ? c : "\\" c)
        key = substr(key, i + 2)
    }
    return out key
}

# The key path `s` begins with, into `part` and `parts`.
function keys(   seg) {
    parts = 0
    while (1) {
        blanks()
        if (match(s, /^[A-Za-z0-9_-]+/)) seg = substr(s, 1, RLENGTH)
        else if (match(s, /^\047[^\047]*\047/)) seg = substr(s, 2, RLENGTH - 2)
        else if (match(s, /^"([^"\\]|\\.)*"/)) seg = substr(s, 2, RLENGTH - 2)
        else bad()
        quoted = (substr(s, 1, 1) == "\"")
        s = substr(s, RLENGTH + 1)
        part[++parts] = (quoted ? plainly(seg) : seg)
        blanks()
        if (substr(s, 1, 1) != ".") return
        s = substr(s, 2)
    }
}

# The rest of a value on this line, to where it ends or the line does. `quote` is
# the string over several lines it is in, `depth` how many brackets are open.
function value(   c) {
    while (s != "") {
        if (quote == "\"") {
            if (match(s, /^[^"\\]+/)) s = substr(s, RLENGTH + 1)
            else if (substr(s, 1, 1) == "\\") s = substr(s, 3)
            else if (substr(s, 1, 3) == "\"\"\"") { sub(/^"""("?"?)/, "", s); quote = "" }
            else s = substr(s, 2)
            continue
        }
        if (quote != "") {
            c = index(s, "\047\047\047")
            if (!c) { s = ""; break }
            s = substr(s, c + 3); sub(/^\047\047?/, "", s); quote = ""
            continue
        }
        c = substr(s, 1, 1)
        if (c == "#") s = ""
        else if (substr(s, 1, 3) == "\"\"\"" || substr(s, 1, 3) == "\047\047\047") { quote = c; s = substr(s, 4) }
        else if (c == "\"") { if (!match(s, /^"([^"\\]|\\.)*"/)) bad(); s = substr(s, RLENGTH + 1) }
        else if (c == "\047") { if (!match(s, /^\047[^\047]*\047/)) bad(); s = substr(s, RLENGTH + 1) }
        else if (c == "[") { depth++; scope[depth] = ""; s = substr(s, 2) }
        else if (c == "{") { depth++; scope[depth] = "\035" (++scopes); s = substr(s, 2); inline() }
        else if (c == ",") { s = substr(s, 2); if (depth && scope[depth] != "") inline() }
        else if (c == "]" || c == "}") { depth--; s = substr(s, 2) }
        else { match(s, /^[^][{},"\047#]+/); s = substr(s, RLENGTH + 1) }
    }
    open = (quote != "" || depth > 0)
}

function header(rows,   i, p) {
    p = ""
    for (i = 1; i < parts; i++) {
        p = p "\037" part[i]
        if (!(p in kind)) kind[p] = "above"
        else if (kind[p] == "value") bad()
        else if (kind[p] == "rows") p = p "\036" count[p]
    }
    p = p "\037" part[parts]
    if (rows) {
        if ((p in kind) && kind[p] != "rows") bad()
        kind[p] = "rows"
        at = p "\036" (++count[p])
        return
    }
    if ((p in kind) && kind[p] != "above") bad()
    kind[p] = "table"; at = p
}

# The next key of the inline table that is open, which is a table of its own.
function inline() {
    blanks()
    if (substr(s, 1, 1) == "}") return
    keys()
    if (substr(s, 1, 1) != "=") bad()
    pair(scope[depth])
}

# What the key path just read makes, in the table `p`.
function pair(p,   i) {
    for (i = 1; i < parts; i++) {
        p = p "\037" part[i]
        if ((p in kind) && kind[p] != "dotted") bad()
        kind[p] = "dotted"
    }
    p = p "\037" part[parts]
    if (p in kind) bad()
    kind[p] = "value"
}

BEGIN {
    keyed = 1
    bare = "[A-Za-z0-9_-]+"
    dec = "[+-]?(0|[1-9](_?[0-9])*)"; digits = "[0-9](_?[0-9])*"
    number = dec "(\\." digits ")?([eE][+-]?" digits ")?|0x[0-9A-Fa-f](_?[0-9A-Fa-f])*|0o[0-7](_?[0-7])*|0b[01](_?[01])*"
    text = "\"([^\"\\\\]|\\\\[btnfr\"\\\\uU])*\"|\047[^\047]*\047"
    date = "[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\\.[0-9]+)?(Z|[+-][0-9][0-9]:[0-9][0-9])"
    scalar = "(" text "|true|false|" number "|" date ")"
    array = "\\[[ \t]*(" scalar "([ \t]*,[ \t]*" scalar ")*[ \t]*,?)?[ \t]*\\]"
    after = "[ \t]*(#.*)?$"
    plain_header = "^[ \t]*(\\[" bare "(\\." bare ")*\\]|\\[\\[" bare "(\\." bare ")*\\]\\])" after
    plain_pair = "^[ \t]*" bare "[ \t]*=[ \t]*(" scalar "|" array ")" after
}

{ sub(/\r$/, ""); s = $0 }
open { value(); next }
{ blanks() }
s == "" || s ~ /^#/ { next }
s ~ /^\[/ {
    if (plain && ($0 !~ plain_header || !keyed)) bad()
    keyed = 0
    rows = (substr(s, 1, 2) == "[[")
    s = substr(s, rows ? 3 : 2)
    keys()
    if (substr(s, 1, 1) != "]") bad()
    header(rows)
    next
}
{
    if (plain && $0 !~ plain_pair) bad()
    keyed = 1
    keys()
    if (substr(s, 1, 1) != "=") bad()
    pair(at)
    s = substr(s, 2); depth = 0; quote = ""
    value()
}
END { if (plain && !keyed) refused = 1; exit refused }
'

# Usage: _toml_strict <tool> <text> -> returns 0 where what the tool reads in the text can be taken
#[pub(super)]
_toml_strict() {
    local plain=0
    [[ "$1" != yq ]] || plain=1
    printf '%s\n' "$2" | LC_ALL=C deps_run awk -v plain="$plain" "$_TOML_STRICT_AWK" >/dev/null 2>&1
}
