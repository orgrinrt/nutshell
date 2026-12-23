#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/toml/impl/strict.sh - the files a tool may answer for
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# A tool that reads what TOML 1.0 refuses would give a file one answer where it
# is installed and another where it is not. So the text is looked at before the
# tool's reading of it is taken, and what the tool may be lax on goes to the
# reader in bash, which reads it or refuses it by its line. Each may be sent
# there for nothing, which is only slower.
#
# mikefarah yq 4.44 takes a key or a table defined twice, `1__0`, `.5`, `5.` and
# `\e` among others, so it answers only for a file every line of which is known
# to be good: a header or a key of bare words, and a scalar or an array of them on
# the one line. taplo 0.10 refuses all of those, and takes one thing: a table
# whose header stands twice where one of a table under it came first, as in
# `[a.b]`, `[a]`, `[a]`.

[ -n "${_NUTSHELL_TOML_IMPL_STRICT_SH:-}" ] && return 0
_NUTSHELL_TOML_IMPL_STRICT_SH=1

use deps

# A header under an array of tables is that of the array's last element, so the
# paths here carry the number of the element: `[[p]]`, `[p.q]`, `[[p]]`, `[p.q]`
# names `p` twice and no table twice.
_TOML_STRICT_AWK='
function path_of(name, own,   i, n, seg, p) {
    n = split(name, seg, "."); p = ""; parent = ""
    for (i = 1; i <= n; i++) {
        p = p "." seg[i]
        if (i < n || own) {
            if (p in count) p = p "#" count[p]
            if (i < n) { parent = p; if (plain) { if (p in key) bad(); if (!(p in kind)) kind[p] = "above" } }
        }
    }
    return p
}
function bad() { refused = 1; exit 1 }
BEGIN {
    bare = "[A-Za-z0-9_-]+"
    dec = "[+-]?(0|[1-9](_?[0-9])*)"; digits = "[0-9](_?[0-9])*"
    number = dec "(\\." digits ")?([eE][+-]?" digits ")?|0x[0-9A-Fa-f](_?[0-9A-Fa-f])*|0o[0-7](_?[0-7])*|0b[01](_?[01])*"
    text = "\"([^\"\\\\]|\\\\[btnfr\"\\\\uU])*\"|\047[^\047]*\047"
    date = "[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9](\\.[0-9]+)?(Z|[+-][0-9][0-9]:[0-9][0-9])"
    scalar = "(" text "|true|false|" number "|" date ")"
    array = "\\[[ \t]*(" scalar "([ \t]*,[ \t]*" scalar ")*[ \t]*,?)?[ \t]*\\]"
    after = "[ \t]*(#.*)?$"
    header = "^[ \t]*(\\[" bare "(\\." bare ")*\\]|\\[\\[" bare "(\\." bare ")*\\]\\])" after
    pair = "^[ \t]*" bare "[ \t]*=[ \t]*(" scalar "|" array ")" after
}
{ sub(/\r$/, "") }
/^[ \t]*(#.*)?$/ { next }
/^[ \t]*\[/ {
    if (plain && $0 !~ header) bad()
    name = $0; sub(/^[ \t]*\[/, "", name)
    rows = sub(/^[ \t]*\[/, "", name)
    # As far as the first bracket, spaces and quotes out: two that are one table
    # come out as one, and a row of an array over several lines is taken for one.
    sub(/\].*$/, "", name); gsub(/[ \t"\047]/, "", name)
    if (name ~ /\\/) bad()
    if (name ~ /,/) next
    if (rows) {
        p = path_of(name, 0)
        if (plain && ((p in key) || kind[p] == "table" || kind[p] == "above")) bad()
        kind[p] = "rows"; count[p]++
        at = p "#" count[p]
        next
    }
    p = path_of(name, 1)
    if (p in table) bad()
    table[p] = 1
    if (plain && ((p in key) || p ~ /#[0-9]+$/)) bad()
    kind[p] = "table"; at = p
    next
}
plain {
    if ($0 !~ pair) bad()
    name = $0; sub(/^[ \t]*/, "", name); sub(/[ \t]*=.*$/, "", name)
    p = at "." name
    if ((p in key) || (p in kind)) bad()
    key[p] = 1
}
END { exit refused }
'

# Usage: _toml_strict <tool> <text> -> returns 0 where what the tool reads in the text can be taken
#[pub(super)]
_toml_strict() {
    local plain=0
    [[ "$1" != yq ]] || plain=1
    printf '%s\n' "$2" | LC_ALL=C deps_run awk -v plain="$plain" "$_TOML_STRICT_AWK" >/dev/null 2>&1
}
