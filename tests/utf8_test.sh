#!/usr/bin/env bash
# Tests for `is_utf8`, whether a value is UTF-8.
#
# A value is UTF-8 where every byte past ASCII is in a well-formed sequence:
# the shortest form of its code point, no surrogate half, nothing past U+10FFFF
# and nothing cut short. The answer is asked of the shell over the value's
# bytes, with no conversion tool, so it is the same under bash 5, under an old
# bash and under a POSIX shell, and the same with nothing on PATH.

use validate test

_U8_ROOT="$(CDPATH= cd "${BASH_SOURCE[0]%/*}/.." && pwd)"

# Every shell to ask, by path: this bash, the old one where one is named, dash.
_u8_shells() {
    printf '%s\n' "$BASH"
    [[ -n "${NUT_TEST_OLD_BASH:-}" ]] && printf '%s\n' "$NUT_TEST_OLD_BASH"
    command -v dash 2>/dev/null
    return 0
}

# The answer of one shell, with nothing on PATH: 0 or 1, or what went wrong.
_u8_ask() {
    PATH="" "$1" -c '. "$1" && is_utf8 "$2"; printf "%s" "$?"' x "$_U8_ROOT/lib/validate/utf8.sh" "$2" 2>&1
}

# Runs of `a` that put the next character across byte 64 and byte 128, so
# a sequence lies over the edge of any piece of 64 bytes the value is read in.
_U8_A61="$(printf "%61s" "")"; _U8_A61="${_U8_A61// /a}"
_U8_A62="${_U8_A61}a" _U8_A63="${_U8_A61}aa" _U8_A127="${_U8_A63}${_U8_A63}a"

# Each value as `printf` escapes, then the answer it is owed.
_U8_CASES=(
    ''                          0 'empty'
    'plain ascii, ~ \177'       0 'ascii up to DEL'
    'caf\303\251'               0 'U+00E9, two bytes'
    '\302\200'                  0 'U+0080, the first two-byte one'
    '\337\277'                  0 'U+07FF, the last two-byte one'
    '\340\240\200'              0 'U+0800, the first three-byte one'
    '\342\202\254'              0 'U+20AC'
    '\355\237\277'              0 'U+D7FF, just below the surrogates'
    '\356\200\200'              0 'U+E000, just above them'
    '\357\277\277'              0 'U+FFFF'
    '\360\220\200\200'          0 'U+10000, the first four-byte one'
    '\360\235\204\236'          0 'U+1D11E'
    '\364\217\277\277'          0 'U+10FFFF, the last code point'
    'a\303\251b\342\202\254c'   0 'mixed'
    '\200'                      1 'a continuation byte alone'
    'a\277b'                    1 'a continuation byte between ascii'
    '\300\200'                  1 'overlong U+0000'
    '\301\277'                  1 'overlong U+007F'
    '\340\200\200'              1 'overlong three-byte U+0000'
    '\340\237\277'              1 'overlong U+07FF'
    '\360\200\200\200'          1 'overlong four-byte U+0000'
    '\360\217\277\277'          1 'overlong U+FFFF'
    '\355\240\200'              1 'surrogate U+D800'
    '\355\277\277'              1 'surrogate U+DFFF'
    '\364\220\200\200'          1 'U+110000, past the last'
    '\365\200\200\200'          1 'F5, a lead byte for nothing'
    '\370\210\200\200\200'      1 'a five-byte form'
    '\376'                      1 'FE'
    '\377'                      1 'FF'
    '\303'                      1 'two-byte cut after its lead'
    '\342\202'                  1 'three-byte cut short'
    '\360\235\204'              1 'four-byte cut short'
    'a\303b'                    1 'a lead byte followed by ascii'
    '\342\202\254\342'          1 'cut short at the end of good ones'
    'caf\351'                   1 'latin-1'
    "${_U8_A63}\\303\\251"            0 'two bytes over byte 64'
    "${_U8_A62}\\342\\202\\254"       0 'three bytes over byte 64'
    "${_U8_A61}\\360\\235\\204\\236"  0 'four bytes over byte 64'
    "${_U8_A127}\\303\\251\\303\\251" 0 'two over byte 128'
    "${_U8_A63}\\303b"                1 'a lead at byte 64 and ascii after it'
    "${_U8_A62}\\342\\202b"           1 'three bytes cut after byte 64'
    "${_U8_A61}\\360\\235\\204"       1 'four bytes cut at the end, past byte 64'
    "${_U8_A62}\\303\\251\\251"      1 'a stray continuation byte after byte 64'
)

#[test]
it_answers_each_case_alike_under_every_shell() {
    local sh i v want got
    while IFS= read -r sh; do
        for (( i = 0; i < ${#_U8_CASES[@]}; i += 3 )); do
            v="$(printf "${_U8_CASES[i]}x")"; v="${v%x}"
            want="${_U8_CASES[i+1]}"
            got="$(_u8_ask "$sh" "$v")"
            assert_eq "$got" "$want" "${_U8_CASES[i+2]} under $sh"
        done
    done < <(_u8_shells)
}

#[test]
it_answers_in_this_shell_and_leaves_its_locale_as_it_was() {
    local v loc
    loc="$(locale -a 2>/dev/null | grep -i -m 1 -e 'utf-*8$')"
    [[ -n "$loc" ]] || { skip "no UTF-8 locale in locale -a here"; return 0; }
    v="$(printf 'caf\303\251')"
    LC_ALL="$loc"
    assert_ok is_utf8 "$v"
    assert_eq "$LC_ALL" "$loc"
    assert_eq "${#v}" "4" "the locale this shell reads characters in"
    unset LC_ALL
    assert_fails is_utf8 "$(printf 'caf\351')"
    assert_eq "${LC_ALL-unset}" "unset"
    assert_eq "$(compgen -v _u8_ | tr '\n' ' ')" "" "names left in this shell"
}

#[test]
# The answer costs time in proportion to the length. 30 000 bytes of ASCII with
# one character past it, and a long run of three-byte characters, are each a
# fixed number of passes over the value, well under a second's work in any of
# these shells; 20 seconds a call is the bound. A cost that grows with the
# square of the length, or faster, takes minutes here.
it_answers_a_long_value_in_time_that_grows_with_its_length() {
    local sh t0 got
    while IFS= read -r sh; do
        t0=$SECONDS
        got="$(PATH="" "$sh" -c '. "$1"
            v=aaaaaaaaaa; v="$v$v$v$v$v$v$v$v$v$v"; v="$v$v$v$v$v$v$v$v$v$v"; v="$v$v$v$v$v$v$v$v$v$v"
            v="$v$v$v"
            is_utf8 "$v$(printf "\303\251")"; a=$?
            is_utf8 "$v$(printf "\303")"; b=$?
            w=$(printf "\342\202\254"); w="$w$w$w$w$w$w$w$w$w$w"; w="$w$w$w$w$w$w$w$w$w$w"; w="$w$w$w$w$w$w$w$w$w$w"
            is_utf8 "$w"; c=$?
            printf "%s%s%s %s" "$a" "$b" "$c" "${#v}"' x "$_U8_ROOT/lib/validate/utf8.sh" 2>&1)"
        assert_eq "$got" "010 30000" "under $sh"
        (( SECONDS - t0 < 20 )); assert_eq "$?" "0" "under $sh: took $(( SECONDS - t0 ))s"
    done < <(_u8_shells)
}

#[test]
it_leaves_a_caller_the_separators_it_made_its_own() {
    # Under bash `unset` takes away the local of whoever called, and shows the
    # one behind it, so a function with separators of its own lost them.
    _u8t_inner() { local IFS=","; is_utf8 $'a\xc3\xa9b'; printf '[%s]' "$IFS"; }
    _u8t_outer() { local IFS=":"; _u8t_inner; printf '[%s]' "$IFS"; }
    local IFS=";" got
    got="$(_u8t_outer; printf '[%s]' "$IFS")"
    assert_eq "$got" "[,][:][;]"
    unset -f _u8t_inner _u8t_outer
}
