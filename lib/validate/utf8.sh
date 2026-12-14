#!/bin/sh
# =============================================================================
# nutshell/lib/validate/utf8.sh - Whether a value is UTF-8
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# POSIX, and read by `validate`, so `is_utf8` is there under bash 5, under bash
# 3 and under a POSIX shell alike. It runs no tool: the value's bytes are read
# by the shell itself, in the C locale for as long as it reads them, and each
# byte is placed by matching it against a set of the bytes it may be, so past
# the first question, which makes the sets, there is no fork either. A shell
# variable holds no NUL, so neither does the value.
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
}

# The sets, made at the first question and kept. Each is a set of bytes for a
# bracket expression, read in the C locale only.
_u8_sets() {
    [ -z "${_U8_HI:-}" ] || return 0
    _U8_80BF="$(_u8_bytes 0200 0277)"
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
    _U8_HI="$(_u8_bytes 0200 0377)"
    _U8_Q="????????????????????????????????????????????????????????????????"
}

#[pub]
# Whether a value is UTF-8: every byte past ASCII in a well-formed sequence of
# RFC 3629, so no overlong form, no surrogate half, nothing past U+10FFFF and
# nothing cut short. The empty value and plain ASCII are.
# Usage: is_utf8 "$value" -> 0 or 1
is_utf8() {
    _u8_s="${1-}" _u8_cur="" _u8_rc=0
    _u8_lc_set="${LC_ALL+x}" _u8_lc="${LC_ALL-}"
    LC_ALL=C
    _u8_sets
    case "$_u8_s" in
        *[$_U8_HI]*) ;;
        *) _u8_s="" ;;
    esac
    while :; do
        # Past the ASCII before the next byte that is not.
        _u8_r="${_u8_cur%%[$_U8_HI]*}"
        _u8_cur="${_u8_cur#"$_u8_r"}"
        if [ -z "$_u8_cur" ]; then
            [ -n "$_u8_s" ] || break
            _u8_fill
            continue
        fi
        _u8_take
        # How many bytes follow the lead, and the set the first of them is in:
        # it is narrower after E0, ED, F0 and F4, which is where an overlong
        # form, a surrogate and a code point past the last one are told apart.
        case "$_u8_c" in
            [$_U8_C2DF]) _u8_n=1 _u8_set="$_U8_80BF" ;;
            [$_U8_E0])   _u8_n=2 _u8_set="$_U8_A0BF" ;;
            [$_U8_ED])   _u8_n=2 _u8_set="$_U8_809F" ;;
            [$_U8_E1EF]) _u8_n=2 _u8_set="$_U8_80BF" ;;
            [$_U8_F0])   _u8_n=3 _u8_set="$_U8_90BF" ;;
            [$_U8_F1F3]) _u8_n=3 _u8_set="$_U8_80BF" ;;
            [$_U8_F4])   _u8_n=3 _u8_set="$_U8_808F" ;;
            *) _u8_rc=1; break ;;
        esac
        while [ "$_u8_n" -gt 0 ]; do
            _u8_take
            case "$_u8_c" in
                [$_u8_set]) ;;
                *) _u8_rc=1; break 2 ;;
            esac
            _u8_set="$_U8_80BF" _u8_n=$(( _u8_n - 1 ))
        done
    done
    if [ -n "$_u8_lc_set" ]; then LC_ALL="$_u8_lc"; else unset LC_ALL; fi
    return "$_u8_rc"
}

# The next piece of the value into `_u8_cur`, at most as long as `_U8_Q`. The
# bytes are taken from a short piece, since taking one from the front of the
# whole value costs the whole value each time.
_u8_fill() {
    _u8_r="${_u8_s#$_U8_Q}"
    if [ "${#_u8_r}" = "${#_u8_s}" ]; then
        _u8_cur="$_u8_cur$_u8_s" _u8_s=""
    else
        _u8_cur="$_u8_cur${_u8_s%"$_u8_r"}" _u8_s="$_u8_r"
    fi
}

# The next byte into `_u8_c`, empty where the value has ended.
_u8_take() {
    [ -n "$_u8_cur" ] || [ -z "$_u8_s" ] || _u8_fill
    _u8_r="${_u8_cur#?}"; _u8_c="${_u8_cur%"$_u8_r"}"; _u8_cur="$_u8_r"
}
