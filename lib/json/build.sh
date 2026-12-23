#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/json/build.sh - building JSON from values, with no tool
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# `json_object` and `json_array`: text assembled and escaped in the shell, so
# they work on a machine with none of jq, python and perl. Loaded by
# `lib/json.sh` at the first call of either, which is where a caller gets them.

[ -n "${_NUTSHELL_JSON_BUILD_SH:-}" ] && return 0
_NUTSHELL_JSON_BUILD_SH=1

use string

# A newline and a tab as themselves. There is no `$'\n'` in a POSIX shell to
# write one inline with, so there they are a capture of `printf`, and the
# trailing `.` is because command substitution strips the trailing newline,
# which is the character being asked for. Under bash, the quoting bash has,
# through `eval` so a POSIX shell never parses it: each capture is a fork, and
# this file loads with `json`, before a script's first line.
if [ -n "${BASH_VERSION:-}" ]; then  # any bash: $'...' quoting
    eval "_JSON_NL=\$'\\n' _JSON_TAB=\$'\\t' _JSON_CTL=\$'\\001\\002\\003\\004\\005\\006\\007\\010\\013\\014\\015\\016\\017\\020\\021\\022\\023\\024\\025\\026\\027\\030\\031\\032\\033\\034\\035\\036\\037\\177'"
else
    _JSON_NL="$(printf '\n.')"; _JSON_NL="${_JSON_NL%.}"
    _JSON_TAB="$(printf '\t.')"; _JSON_TAB="${_JSON_TAB%.}"
    _JSON_CTL="$(printf '\001\002\003\004\005\006\007\010\013\014\015\016\017\020\021\022\023\024\025\026\027\030\031\032\033\034\035\036\037\177')"
fi

# -----------------------------------------------------------------------------

# _json_quote <text> -> `_json_q`, the text as a JSON string with its quotes: the
# spelling every reader and writer here gives it. Backslash first, since any other
# order escapes the backslashes it adds. The other control characters, `_JSON_CTL`,
# are looked for one by one with the escape of each, and only in a text that has one.
_json_quote() {
    local ctl ch esc
    _json_q="$1"
    str_replace "$_json_q" '\' '\\' _json_q
    str_replace "$_json_q" '"' '\"' _json_q
    str_replace "$_json_q" "$_JSON_NL" '\n' _json_q
    str_replace "$_json_q" "$_JSON_TAB" '\t' _json_q
    case "$_json_q" in *[[:cntrl:]]*)
        ctl="$_JSON_CTL"
        for esc in '\u0001' '\u0002' '\u0003' '\u0004' '\u0005' '\u0006' '\u0007' '\b' \
            '\u000b' '\f' '\r' '\u000e' '\u000f' '\u0010' '\u0011' '\u0012' '\u0013' '\u0014' \
            '\u0015' '\u0016' '\u0017' '\u0018' '\u0019' '\u001a' '\u001b' '\u001c' '\u001d' \
            '\u001e' '\u001f' '\u007f'; do
            ch="${ctl%"${ctl#?}"}"; ctl="${ctl#?}"
            case "$_json_q" in *"$ch"*) str_replace "$_json_q" "$ch" "$esc" _json_q ;; esac
        done ;;
    esac
    _json_q="\"$_json_q\""
}

# What `json_object` in `lib/json.sh` prints, where its documentation is.
# Usage: _json_object_build "key1" "value1" ... -> the object
#[pub(super)]
_json_object_build() {
    local result="{"
    local first=1

    while [ $# -ge 2 ]; do
        local key="$1"
        local value="$2"
        shift 2

        [ "$first" -eq 0 ] && result="${result},"
        first=0

        _json_quote "$key"; result="${result}${_json_q}:"
        _json_quote "$value"; result="${result}${_json_q}"
    done

    result="${result}}"
    printf '%s\n' "$result"
}

# What `json_array` in `lib/json.sh` prints.
# Usage: _json_array_build "a" "b" ... -> the array
#[pub(super)]
_json_array_build() {
    local result="["
    local first=1 value

    for value in "$@"; do
        [ "$first" -eq 0 ] && result="${result},"
        first=0

        _json_quote "$value"; result="${result}${_json_q}"
    done

    result="${result}]"
    printf '%s\n' "$result"
}

