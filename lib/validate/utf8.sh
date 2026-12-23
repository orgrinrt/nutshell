#!/bin/sh
# =============================================================================
# nutshell/lib/validate/utf8.sh - Whether a value is UTF-8
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# POSIX, and read by `validate`, so `is_utf8` is there under bash 5, under bash
# 3 and under a POSIX shell alike. It runs no tool: the value's bytes are read
# by the shell itself, in the C locale for as long as it reads them.
#
# No byte is taken off the front of the value one at a time, since each such
# step copies what is left, and a match against a long piece of the value costs
# more again. The value is cut by field splitting instead, which is one pass:
# split at the lead bytes of one kind, every field after the first has to begin
# with the continuation bytes that kind of lead needs and no more. Seven kinds,
# a pass for each, a pass to find a byte no sequence may hold, and a pass to
# count the continuation bytes, which have to be exactly as many as the leads
# took. The cost grows with the length of the value.
#
# The sets of bytes each kind is made of are made at the first question and
# kept in `_U8_*`; nothing else is left set.
# =============================================================================

[ -n "${_NUTSHELL_VALIDATE_UTF8_SH:-}" ] && return 0
_NUTSHELL_VALIDATE_UTF8_SH=1

# The bytes from one octal value to another, as one string.
_u8_bytes() {
    _u8b_i=$(( $1 )) _u8b_f=""
    while [ "$_u8b_i" -le $(( $2 )) ]; do
        _u8b_f="$_u8b_f\\$(( _u8b_i / 64 ))$(( _u8b_i / 8 % 8 ))$(( _u8b_i % 8 ))"
        _u8b_i=$(( _u8b_i + 1 ))
    done
    # shellcheck disable=SC2059
    printf "$_u8b_f"
    unset _u8b_i _u8b_f
}

# The sets, made at the first question and kept, each for a bracket expression
# or for `IFS`, read in the C locale only.
_u8_sets() {
    [ -z "${_U8_C:-}" ] || return 0
    _U8_C="$(_u8_bytes 0200 0277)"
    _U8_809F="$(_u8_bytes 0200 0237)"
    _U8_808F="$(_u8_bytes 0200 0217)"
    _U8_A0BF="$(_u8_bytes 0240 0277)"
    _U8_90BF="$(_u8_bytes 0220 0277)"
    _U8_C2DF="$(_u8_bytes 0302 0337)"
    _U8_E0="$(_u8_bytes 0340 0340)"
    _U8_ED="$(_u8_bytes 0355 0355)"
    _U8_E1EF="$(_u8_bytes 0341 0354)$(_u8_bytes 0356 0357)"
    _U8_F0="$(_u8_bytes 0360 0360)"
    _U8_F1F3="$(_u8_bytes 0361 0363)"
    _U8_F4="$(_u8_bytes 0364 0364)"
    _U8_BAD="$(_u8_bytes 0300 0301)$(_u8_bytes 0365 0377)"
    _U8_HI="$(_u8_bytes 0200 0377)"
}

# One kind of lead: the value split at its leads, and every field after the
# first begins with the continuation bytes it needs, the first of them from
# the given set, and then with no continuation byte. Adds the continuation
# bytes the leads took to `_u8_need`.
# Usage: _u8_kind <leads> <first> <how many follow>
_u8_kind() {
    IFS="$1"
    # shellcheck disable=SC2086
    set -- $_u8_v
    # Set and never unset, which under bash would take away a caller's own local.
    IFS=" "
    shift
    _u8_need=$(( _u8_need + $# * _u8_n ))
    for _u8_f in "$@"; do
        case "$_u8_n" in
            1) case "$_u8_f" in
                   [$_u8_first]|[$_u8_first][!$_U8_C]*) ;;
                   *) return 1 ;;
               esac ;;
            2) case "$_u8_f" in
                   [$_u8_first][$_U8_C]|[$_u8_first][$_U8_C][!$_U8_C]*) ;;
                   *) return 1 ;;
               esac ;;
            3) case "$_u8_f" in
                   [$_u8_first][$_U8_C][$_U8_C]|[$_u8_first][$_U8_C][$_U8_C][!$_U8_C]*) ;;
                   *) return 1 ;;
               esac ;;
        esac
    done
    return 0
}

#[pub]
# Whether a value is UTF-8: every byte past ASCII in a well-formed sequence of
# RFC 3629, so no overlong form, no surrogate half, nothing past U+10FFFF and
# nothing cut short. The empty value and plain ASCII are.
# Usage: is_utf8 "$value" -> 0 or 1
is_utf8() {
    _u8_lc_set="${LC_ALL+x}" _u8_lc="${LC_ALL-}"
    _u8_ifs_set="${IFS+x}" _u8_ifs="${IFS-}"
    _u8_glob=""
    case "$-" in *f*) _u8_glob=1 ;; esac
    LC_ALL=C
    _u8_sets
    # A byte that ends the value, so a lead at its very end still has a field
    # after it, empty of what it needs: a split drops a last empty field.
    _u8_v="${1-}x" _u8_rc=0 _u8_need=0
    case "$_u8_v" in
        *[$_U8_HI]*)
            set -f
            case "$_u8_v" in *[$_U8_BAD]*) _u8_rc=1 ;; esac
            [ "$_u8_rc" = 1 ] || { _u8_first="$_U8_C"    _u8_n=1; _u8_kind "$_U8_C2DF" || _u8_rc=1; }
            [ "$_u8_rc" = 1 ] || { _u8_first="$_U8_A0BF" _u8_n=2; _u8_kind "$_U8_E0"   || _u8_rc=1; }
            [ "$_u8_rc" = 1 ] || { _u8_first="$_U8_C"    _u8_n=2; _u8_kind "$_U8_E1EF" || _u8_rc=1; }
            [ "$_u8_rc" = 1 ] || { _u8_first="$_U8_809F" _u8_n=2; _u8_kind "$_U8_ED"   || _u8_rc=1; }
            [ "$_u8_rc" = 1 ] || { _u8_first="$_U8_90BF" _u8_n=3; _u8_kind "$_U8_F0"   || _u8_rc=1; }
            [ "$_u8_rc" = 1 ] || { _u8_first="$_U8_C"    _u8_n=3; _u8_kind "$_U8_F1F3" || _u8_rc=1; }
            [ "$_u8_rc" = 1 ] || { _u8_first="$_U8_808F" _u8_n=3; _u8_kind "$_U8_F4"   || _u8_rc=1; }
            # Every continuation byte one a lead took, and none besides.
            [ "$_u8_rc" = 1 ] || {
                IFS="$_U8_C"
                # shellcheck disable=SC2086
                set -- $_u8_v
                [ $(( $# - 1 )) = "$_u8_need" ] || _u8_rc=1
            }
            [ -n "$_u8_glob" ] || set +f
            ;;
    esac
    if [ -n "$_u8_ifs_set" ]; then IFS="$_u8_ifs"; else unset IFS; fi
    if [ -n "$_u8_lc_set" ]; then LC_ALL="$_u8_lc"; else unset LC_ALL; fi
    set -- "$_u8_rc"
    unset _u8_lc_set _u8_lc _u8_ifs_set _u8_ifs _u8_glob _u8_v _u8_rc _u8_need \
        _u8_first _u8_n _u8_f
    return "$1"
}
