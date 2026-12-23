#!/usr/bin/env bash
# =============================================================================
# nutshell/core/fs/impl/stat_bsd.sh - BSD stat implementation for fs operations
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# This file provides BSD stat-based implementation of fs_size, fs_mtime, fs_mode
# and fs_owner.
# When sourced, it REPLACES the stubs in fs.sh with the real functions.
#
# BSD stat (macOS, FreeBSD, etc.) uses -f for format strings instead of -c.
# =============================================================================

use deps

# Implementation function for fs_size (internal)
_fs_size_stat_bsd_impl() {
    local path="${1:-}"
    [ ! -f "$path" ] && return 1
    
    # BSD stat uses -f for format, %z for size in bytes
    deps_run stat -f%z -- "$path"
}

# Implementation function for fs_mtime (internal)
_fs_mtime_stat_bsd_impl() {
    local path="${1:-}"
    [ ! -e "$path" ] && return 1
    
    # BSD stat uses -f for format, %m for mtime as epoch seconds
    deps_run stat -f%m -- "$path"
}

# The mode and the owner of what a link leads to. BSD stat has the set-id and
# sticky bits apart from the rest, `%Mp` and `%Lp`, and the first may be 0.
_fs_mode_stat_bsd_impl() {
    local path="${1:-}"
    [ ! -e "$path" ] && return 1
    local mode
    mode="$(deps_run stat -L -f "%Mp%Lp" -- "$path")" || return 1
    while [ "${#mode}" -gt 1 ]; do
        case "$mode" in 0*) mode="${mode#0}" ;; *) break ;; esac
    done
    printf "%s\n" "$mode"
}

_fs_owner_stat_bsd_impl() {
    local path="${1:-}"
    [ ! -e "$path" ] && return 1
    deps_run stat -L -f%u -- "$path"
}

# Sourced, always: the resolver is the only thing that opens this file, and it
# sources it. The `if [[ "${BASH_SOURCE[0]}" != "${0}" ]]` this replaces asked
# whether that was so, which is a question with one answer and a bad
# substitution under a POSIX shell, where there is no `BASH_SOURCE` to
# subscript.
#[pub(super)]
_fs_size() {
    _fs_size_stat_bsd_impl "$@"
}

#[pub(super)]
_fs_mtime() {
    _fs_mtime_stat_bsd_impl "$@"
}

#[pub(super)]
_fs_mode() {
    _fs_mode_stat_bsd_impl "$@"
}

#[pub(super)]
_fs_owner() {
    _fs_owner_stat_bsd_impl "$@"
}
