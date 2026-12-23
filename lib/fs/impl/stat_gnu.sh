#!/usr/bin/env bash
# =============================================================================
# nutshell/core/fs/impl/stat_gnu.sh - GNU stat implementation for fs operations
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# This file provides GNU stat-based implementation of fs_size, fs_mtime, fs_mode
# and fs_owner.
# When sourced, it REPLACES the stubs in fs.sh with the real functions.
# =============================================================================

use deps

# Implementation function for fs_size (internal)
_fs_size_stat_gnu_impl() {
    local path="${1:-}"
    [ ! -f "$path" ] && return 1
    
    # GNU stat uses -c for format, %s for size in bytes
    deps_run stat -c%s -- "$path"
}

# Implementation function for fs_mtime (internal)
_fs_mtime_stat_gnu_impl() {
    local path="${1:-}"
    [ ! -e "$path" ] && return 1
    
    # GNU stat uses -c for format, %Y for mtime as epoch seconds
    deps_run stat -c%Y -- "$path"
}

# The mode and the owner of what a link leads to, in octal and as a number.
_fs_mode_stat_gnu_impl() {
    local path="${1:-}"
    [ ! -e "$path" ] && return 1
    deps_run stat -L -c%a -- "$path"
}

_fs_owner_stat_gnu_impl() {
    local path="${1:-}"
    [ ! -e "$path" ] && return 1
    deps_run stat -L -c%u -- "$path"
}

# Sourced, always: the resolver is the only thing that opens this file, and it
# sources it. The `if [[ "${BASH_SOURCE[0]}" != "${0}" ]]` this replaces asked
# whether that was so, which is a question with one answer and a bad
# substitution under a POSIX shell, where there is no `BASH_SOURCE` to
# subscript.
#[pub(super)]
_fs_size() {
    _fs_size_stat_gnu_impl "$@"
}

#[pub(super)]
_fs_mtime() {
    _fs_mtime_stat_gnu_impl "$@"
}

#[pub(super)]
_fs_mode() {
    _fs_mode_stat_gnu_impl "$@"
}

#[pub(super)]
_fs_owner() {
    _fs_owner_stat_gnu_impl "$@"
}
