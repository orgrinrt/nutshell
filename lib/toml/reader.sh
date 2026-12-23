#!/usr/bin/env bash
# =============================================================================
# nutshell/toml/reader.sh - Who reads TOML here
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# The reader is found, not given: a tool where `deps` has one, else bash. So a
# caller that reports a read that failed names it, which is what this is for.

[ -n "${_NUTSHELL_TOML_READER_SH:-}" ] && return 0
_NUTSHELL_TOML_READER_SH=1

use super::toml

#[pub]
# Say who reads TOML here: `taplo` or `yq` and the path it was found at, or
# `bash`, the reader that needs no tool.
#
# With a file, who its values come from, which is `bash` too where the picked
# tool refused the file or left out what it holds, or an earlier process kept
# the file's tree. Without one, the reader picked, which a file that is asked
# about later may still not be read by.
# Usage: toml_reader ["file.toml"] -> prints "taplo /usr/bin/taplo" or "bash"; returns 1 when there is no such file, 2 when it is not TOML
toml_reader() {
    _toml_follow
    if [[ -n "${1:-}" ]]; then
        _toml_open_values "$1" || return $?
        [[ "$_TOML_FROM" == json ]] || { printf 'bash\n'; return 0; }
    elif [[ -z "$_TOML_BACKEND" ]]; then
        _toml_tool_pick --choose || return 1
    fi
    [[ "$_TOML_BACKEND" != bash ]] || { printf 'bash\n'; return 0; }
    printf '%s %s\n' "$_TOML_BACKEND" "$_TOML_TOOL"
}
