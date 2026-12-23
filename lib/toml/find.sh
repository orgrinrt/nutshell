#!/usr/bin/env bash
# =============================================================================
# nutshell/toml/find.sh - Which of many TOML files holds a value
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# A registry kept as one TOML file per record is asked for the file whose `id`
# is a value, over thousands of files. Parsing each is too slow for that, so a
# file is first scanned as text for the value and parsed only where it is there.
# The scan can only rule a file out, never in: the reader decides, so a value
# inside a comment or under another key is rejected by the parse. The row of an
# array of tables that holds a value is `lib/toml/rows.sh`'s to find, by the
# same scan over a row's lines.

[ -n "${_NUTSHELL_TOML_FIND_SH:-}" ] && return 0
_NUTSHELL_TOML_FIND_SH=1

use super::toml

# The values the reader gives otherwise than the file spells them: a number
# written with underscores, a sign or another base, and a date or time given
# with its separator and zone letter in upper case.
_TOML_RE_FIND_NUM='^[+-]?[0-9]'
_TOML_RE_FIND_DATE='^[0-9]{4}-[0-9]{2}-[0-9]{2}'
_TOML_RE_FIND_TIME='^[0-9]{2}:[0-9]{2}'

# What `_tf_may` scans for, `_tf_scan` 0 where no scan can rule anything out.
# Usage: _tf_look_for <value> -> sets `_tf_scan`, `_tf_num` and `_tf_needle`
#
# No text to scan for where it is empty, or spans lines, which a file may spell
# with carriage returns or a trailing backslash, or is an array or an inline
# table, which `toml_get` prints on one line however the file spells it.
#[pub(lib)]
_tf_look_for() {
    _tf_scan=1 _tf_num=0 _tf_needle="$1"
    [[ -n "$1" && "$1" != *$'\n'* && "$1" != *$'\r'* ]] || _tf_scan=0
    case "$1" in '['*|'{'*) _tf_scan=0 ;; esac
    if [[ "$1" =~ $_TOML_RE_FIND_DATE ]]; then _tf_needle="${1:0:10}"
    elif [[ "$1" =~ $_TOML_RE_FIND_TIME ]]; then _tf_needle="${1%%Z*}"
    elif [[ "$1" =~ $_TOML_RE_FIND_NUM ]]; then _tf_num=1
    fi
    return 0
}

# Whether a text may spell the value `_tf_look_for` was given.
# Usage: _tf_may <text> -> returns 0 where it may, 1 where it cannot
#[pub(lib)]
_tf_may() {
    (( _tf_scan )) || return 0
    [[ "$1" != *"$_tf_needle"* ]] || return 0
    # An escape may spell it: any one a value with a quote, a backslash or a control
    # character in it, and any other value only one that gives a character by its
    # number, or a fold in the middle of it, a backslash with a blank after it. Most
    # texts with a `\n` in them have neither, and parsing each was all of the cost.
    if [[ "$1" == *'\'* ]]; then
        [[ "$_tf_needle" != *['"\'[:cntrl:]]* && "$1" != *'\'[uU[:space:]]* ]] || return 0
    fi
    (( _tf_num )) && [[ "$1" == *[_+]* || "$1" == *0[xob]* ]]
}

#[pub]
# Print the files in which a key holds a value, in the order they were given.
#
# The key is a path, as `toml_get` takes one, and the value is the text
# `toml_get` prints for it, so `toml_find id T-4 *.toml` names the files with
# `id = "T-4"`, however the file spells the string, and `toml_find n 255` names
# one with `n = 0xFF`. A file that is not there is not a match.
#
# A file is first scanned as text, and kept when it holds the value's text or an
# escape that could spell a character of it. A number is also kept when
# it holds an underscore, a plus or a base prefix, and a date or a time is
# scanned for the part a file cannot spell otherwise, so the scan only ever rules
# a file out. A candidate the reader refuses is named on stderr and makes the
# return 2, whatever else matched; a file the scan ruled out is not parsed and so
# not checked.
# Usage: toml_find id T-4 tickets/*.toml -> prints the matching files; returns 1 when none match, 2 when a candidate is not TOML
toml_find() {
    local key="${1:-}" want="${2-}" f c r rc=0 found=0
    [[ -n "$key" ]] || return 1
    shift 2 || return 1
    _tf_look_for "$want"
    for f in "$@"; do
        [[ -f "$f" && -r "$f" ]] || continue
        if (( _tf_scan )); then
            c=""
            IFS= read -r -d '' c < "$f" || true
            _tf_may "$c" || continue
        fi
        r=0
        _toml_value "$f" "$key" || r=$?
        case "$r" in
            0) [[ "$_tx_out" != "$want" ]] || { printf '%s\n' "$f"; found=1; } ;;
            2) rc=2 ;;
        esac
    done
    (( rc )) && return "$rc"
    (( found ))
}
