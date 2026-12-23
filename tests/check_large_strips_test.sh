#!/usr/bin/env bash
# Tests for the check that names a strip of a value as long as a file.
#
# Each case is a file of its own and the lines of it the check has to name, so one
# that names too much fails as one that names too little does.

use test

NUT_CHECK_LOAD_ONLY=1 . "${BASH_SOURCE[0]%/*}/../examples/checks/check_large_strips.sh"

# _cls_named <text> [<another file>] -> the numbers of the lines named, of the first
_cls_named() {
    local d; d="$(mktemp -d)"
    printf '%s\n' "$1" > "$d/a.sh"
    printf '%s\n' "${2:-}" > "$d/b.sh"
    LC_ALL=C awk "$_LS_AWK" "$d/a.sh" "$d/b.sh" | sed -n 's/^[^:]*a\.sh:\([0-9]*\).*/\1/p' | tr '\n' ' ' | sed 's/ $//'
    rm -rf "$d"
}

#[test]
it_names_a_strip_of_what_was_read_whole() {
    assert_eq "$(_cls_named 'f() {
    local c n="$2"
    IFS= read -r -d "" c < "$1"
    c="${c#x}"
    n="${n%x}"
    c="${c%%$n*}"
}')" "4 6"
    assert_eq "$(_cls_named 'f() {
    local a b
    a="$(cat "$1")" || return 1
    b=$(<"$1")
    printf "%s" "${a##*/}" "${b%/*}"
}')" "5" "one line is named once for each"
    assert_eq "$(_cls_named 'f() {
    local c e
    IFS= read -rd "" c < "$1"
    e="$( cat "$1" )"
    printf "%s" "${c#x}"
    printf "%s" "${e%x}"
}')" "5 6" "however the read is spelled"
    assert_eq "$(_cls_named 'f() {
    local n
    while IFS= read -r -d "" n; do printf "%s" "${n#./}"; done < "$1"
}')" "" "an item of many is no file"
    assert_eq "$(_cls_named 'f() {
    local b c
    while shift; do IFS= read -r -d "" b < "$1"; done
    printf "%s" "${b#x}"
    IFS= read -r -d "" c < "$1" || true   # once, while it is there
    printf "%s" "${c#x}"
}')" "4 6" "a read that is not what the loop goes by is of a whole file"
}

#[test]
it_follows_a_value_through_what_it_is_given_to() {
    assert_eq "$(_cls_named 'f() {
    local a b c d
    a="$(cat "$1")"
    b="$a"; c="${b//x/y}"; d="${c:0:3}"
    c="${c#x}"
    d="${d#x}"
}')" "5" "a copy is as long, and three characters are three"
    # Into another function, in another file, by its place.
    assert_eq "$(_cls_named 'g() {
    local one="$1" two="${2:-}"
    one="${one#x}"
    two="${two#x}"
}' 'f() {
    local t; t="$(cat "$1")"
    g name "$t"
}')" "4"
    # Handed on whole, and to a name made at run time.
    assert_eq "$(_cls_named '_run_one() {
    local v="$2"
    v="${v%x}"
}
_go() { local how="$1"; shift 0; "_run_${how}" "$@"; }' 'f() { local t; t="$(cat "$1")"; _go x "$t"; }')" "3"
}

#[test]
it_follows_a_value_left_in_a_name_nobody_declares() {
    assert_eq "$(_cls_named '_load() { _TEXT="$(cat "$1")"; }
_use() {
    local _MINE="x"
    _TEXT="${_TEXT#x}"
    _MINE="${_MINE#x}"
}')" "4"
}

#[test]
it_takes_a_function_at_its_word_on_what_it_is_given() {
    assert_eq "$(_cls_named '#[pub]
#[large(2)]
# Usage: f name text
f() {
    local a="$1" b="$2"
    a="${a#x}"
    b="${b#x}"
}')" "7"
}

#[test]
it_leaves_a_strip_that_is_marked_or_matches_whatever_it_meets() {
    assert_eq "$(_cls_named 'f() {
    local a; a="$(cat "$1")"
    a="${a#?}"
    a="${a%??}"
    #[allow(large_strip)]
    a="${a%.}"
    a="${a%.}"
    # a="${a%.}"
    printf %s "${#a}" "${a:1}" "${a/x}"
}
#[allow(large_strip)]
g() {
    local a; a="$(cat "$1")"
    a="${a%.}"
}')" "7"
}

#[test]
it_finds_none_in_the_library_itself() {
    # The gate, here as well as in `./check`, so a strip put in is red with the suite.
    local out
    out="$(find "$NUTSHELL_ROOT/lib" -name '*.sh' -exec env LC_ALL=C awk "$_LS_AWK" {} +)"
    assert_empty "$out"
}
