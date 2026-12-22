#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/toml/impl/left_out.sh - what a tool's reading of a file left out
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# `lib/toml.sh` answers from a tool's reading where there is a tool, and the
# reader in bash can answer for any file. A tool that leaves out what the file
# holds, with an exit of 0, would have a key that is there reported as one that
# is not. So where a tool's reading has no answer the file is asked, and where
# the two disagree that is said: the file, the tool and its path, and what it
# left out. The reading given is then the one from bash.
#
# Loaded where a tool has read a file, by `lib/toml.sh` for a path its tree lacks
# and an empty table, and by `lib/toml/large.sh` for the second.

[ -n "${_NUTSHELL_TOML_IMPL_LEFT_OUT_SH:-}" ] && return 0
_NUTSHELL_TOML_IMPL_LEFT_OUT_SH=1

_TOML_RE_CONTENT=$'(^|\n)[ \t\r]*[^# \t\r\n]'

# The disagreement on stderr.
# Usage: _toml_left_say <file> <what> -> says it, the tool named
#[pub(lib)]
_toml_left_say() {
    printf 'toml: %s: %s at %s %s; read by bash instead\n' "$1" "$_TOML_BACKEND" "$_TOML_TOOL" "$2" >&2
}

# Whether a tool's empty table for a text is no answer, since the text has more
# than blanks and comments in it, which is said.
# Usage: _toml_left_all <file> <text> -> returns 0 where it is none, 1 where it stands
#[pub(lib)]
_toml_left_all() {
    [[ "$2" =~ $_TOML_RE_CONTENT ]] || return 1
    _toml_left_say "$1" "reads nothing in it, and it is not empty"
}

# Whether the file may hold the path in `_tp_pseg` that the tool's tree lacks.
# It does not where a segment stands nowhere in the text, which costs no parse;
# an escape may spell any character, so a text with a backslash rules nothing out,
# and bash then reads the file, seconds where it is large, once in a process.
# Usage: _toml_left_may -> returns 1 where the file cannot hold it
#[pub(lib)]
_toml_left_may() {
    local seg
    [[ "$_TOML_SRC" != *'\'* ]] || return 0
    for seg in "${_tp_pseg[@]}"; do
        [[ "$seg" =~ ^[0-9]+$ || "$_TOML_SRC" == *"$seg"* ]] || return 1
    done
}
