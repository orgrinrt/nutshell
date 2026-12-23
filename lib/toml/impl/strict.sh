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
# table with a key twice. It keeps a carriage return at the end of a line of a
# string, which bash reads as the line end alone. So what makes each table is
# followed through the file, by the rules TOML gives, and taplo answers where
# nothing is made twice and no string goes over such a line.
#
# mikefarah yq 4.44 takes any table and any key twice, `1__0`, `.5`, `5.` and `\e`
# among others, an offset of a day or more, and reads a header with no key of its
# own as something else: `[a]` and then `[c]` loses `a`, `[[a]]` and then `[b.c]`
# puts the keys of `b.c` in `a`; and `[a.0]` under `[[a]]` is its first element to
# it. So it answers only for a plain file: every header and key of bare words, none
# in a header after the first beginning as a number, each header with a key under
# it, and each value a scalar or an array of them on the one line.

[ -n "${_NUTSHELL_TOML_IMPL_STRICT_SH:-}" ] && return 0
_NUTSHELL_TOML_IMPL_STRICT_SH=1

use deps super::toml::impl::awk_tables

_TOML_STRICT_AWK='
function made(p, above, i, what) {}

# The rest of a value on this line, taken off `s`, and whether it goes on after it.
# `quote` is the string over several lines it is in, `depth` how many brackets are
# open.
function value(   c) {
    while (1) {
        if (length(s) < 64) more(1024)
        if (s == "") break
        if (quote == "\"") {
            if (match(s, /^[^"\\]+/)) s = substr(s, RLENGTH + 1)
            else if (substr(s, 1, 1) == "\\") s = substr(s, 3)
            else if (substr(s, 1, 3) == "\"\"\"") closed()
            else s = substr(s, 2)
            continue
        }
        if (quote != "") {
            c = index(s, "\047\047\047")
            if (c) { s = substr(s, c); if (length(s) < 5) more(1024); closed() }
            else { s = substr(s, length(s) - 1); if (!more(1024)) s = "" }
            continue
        }
        c = substr(s, 1, 1)
        if (c == "#") { s = ""; pos = length(line) + 1 }
        else if (substr(s, 1, 3) == "\"\"\"" || substr(s, 1, 3) == "\047\047\047") { quote = c; s = substr(s, 4) }
        else if (c == "\"") { if (match(s, /^"([^"\\]|\\.)*"/)) s = substr(s, RLENGTH + 1); else if (!more(length(s))) bad() }
        else if (c == "\047") { if (match(s, /^\047[^\047]*\047/)) s = substr(s, RLENGTH + 1); else if (!more(length(s))) bad() }
        else if (c == "[") { depth++; scope[depth] = ""; s = substr(s, 2) }
        else if (c == "{") { depth++; scope[depth] = "\035" (++scopes); s = substr(s, 2); inline() }
        else if (c == ",") { s = substr(s, 2); if (depth && scope[depth] != "") inline() }
        else if (c == "]" || c == "}") { depth--; s = substr(s, 2) }
        else { match(s, /^[^][{},"\047#]+/); s = substr(s, RLENGTH + 1) }
    }
    # taplo keeps a carriage return before a line end in a string, and bash does not.
    if (cr && quote != "") bad()
    return (quote != "" || depth > 0)
}

# The three quotes that end a string, and the one or two before them that are its own.
function closed(   q) {
    q = substr(s, 1, 1); s = substr(s, 4); quote = ""
    if (substr(s, 1, 1) == q) s = substr(s, 2)
    if (substr(s, 1, 1) == q) s = substr(s, 2)
}

# The next key of the inline table that is open, which is a table of its own.
function inline() {
    s = trimmed(s)
    if (substr(s, 1, 1) == "}") return
    parts = keys()
    if (substr(s, 1, 1) != "=") bad()
    pair(scope[depth])
}

BEGIN {
    keyed = 1
    bare = "[A-Za-z0-9_-]+"
    dec = "[+-]?(0|[1-9](_?[0-9])*)"; digits = "[0-9](_?[0-9])*"
    number = dec "(\\." digits ")?([eE][+-]?" digits ")?|0x[0-9A-Fa-f](_?[0-9A-Fa-f])*|0o[0-7](_?[0-7])*|0b[01](_?[01])*"
    text = "\"([^\"\\\\]|\\\\[btnfr\"\\\\uU])*\"|\047[^\047]*\047"
    date = "[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\\.[0-9]+)?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])"
    scalar = "(" text "|true|false|" number "|" date ")"
    array = "\\[[ \t]*(" scalar "([ \t]*,[ \t]*" scalar ")*[ \t]*,?)?[ \t]*\\]"
    after = "[ \t]*(#.*)?$"
    # yq takes a name that begins as a number does for the index of an array.
    under = "(\\.(-?[A-Za-z_-][A-Za-z0-9_-]*|-))*"
    plain_header = "^[ \t]*(\\[" bare under "\\]|\\[\\[" bare under "\\]\\])" after
    plain_pair = "^[ \t]*" bare "[ \t]*=[ \t]*(" scalar "|" array ")" after
}

# A carriage return that ends no line is no part of a TOML text, and taplo takes
# one in a string over several lines.
{ cr = sub(/\r$/, ""); if (/\r/) bad(); line = open ? $0 : trimmed($0); s = substr(line, 1, 1024); pos = 1025 }
open { open = value(); next }
s == "" || s ~ /^#/ { next }
s ~ /^\[/ {
    if (plain && ($0 !~ plain_header || !keyed)) bad()
    keyed = 0
    rows = (substr(s, 1, 2) == "[[")
    s = substr(s, rows ? 3 : 2)
    parts = keys()
    if (substr(s, 1, 1) != "]") bad()
    header(rows)
    next
}
{
    if (plain && $0 !~ plain_pair) bad()
    keyed = 1
    parts = keys()
    if (substr(s, 1, 1) != "=") bad()
    pair(at)
    s = substr(s, 2); depth = 0; quote = ""
    open = value()
}
END { if (plain && !keyed) refused = 1; exit refused }
'

# Usage: _toml_strict <tool> <text> -> returns 0 where what the tool reads in the text can be taken
#[pub(super)]
_toml_strict() {
    local plain=0
    [[ "$1" != yq ]] || plain=1
    printf '%s\n' "$2" | LC_ALL=C deps_run awk -v plain="$plain" "$_TOML_AWK_TABLES$_TOML_STRICT_AWK" >/dev/null 2>&1
}
