#!/usr/bin/env bash
# =============================================================================
# nutshell/core/fs/impl/perl_stat.sh - perl fallback for fs stat operations
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# This file provides perl-based implementation of fs_size, fs_mtime, fs_mode
# and fs_owner.
# When sourced, it REPLACES the stubs in fs.sh with the real functions.
#
# This is a fallback for when stat is unavailable or has unknown variant.
# Perl's stat() is consistent across platforms.
# =============================================================================

use deps

# Implementation function for fs_size (internal)
_fs_size_perl_impl() {
    local path="${1:-}"
    [ ! -f "$path" ] && return 1
    
    # perl stat returns list: (dev, ino, mode, nlink, uid, gid, rdev, size, ...)
    # Index 7 is size
    deps_run perl -e 'print((stat($ARGV[0]))[7])' -- "$path"
}

# Implementation function for fs_mtime (internal)
_fs_mtime_perl_impl() {
    local path="${1:-}"
    [ ! -e "$path" ] && return 1
    
    # perl stat returns list: (..., atime, mtime, ctime)
    # Index 9 is mtime
    deps_run perl -e 'print((stat($ARGV[0]))[9])' -- "$path"
}

# Index 2 is the mode, the kind of file in its high bits, and 4 the owner. `stat`
# in perl follows a link.
_fs_mode_perl_impl() {
    local path="${1:-}"
    [ ! -e "$path" ] && return 1
    deps_run perl -e 'printf("%o\n", (stat($ARGV[0]))[2] & 07777)' -- "$path"
}

_fs_owner_perl_impl() {
    local path="${1:-}"
    [ ! -e "$path" ] && return 1
    deps_run perl -e 'print((stat($ARGV[0]))[4], "\n")' -- "$path"
}

# Sourced, always: the resolver is the only thing that opens this file, and it
# sources it. The `if [[ "${BASH_SOURCE[0]}" != "${0}" ]]` this replaces asked
# whether that was so, which is a question with one answer and a bad
# substitution under a POSIX shell, where there is no `BASH_SOURCE` to
# subscript.
#[pub(super)]
_fs_size() {
    _fs_size_perl_impl "$@"
}

#[pub(super)]
_fs_mtime() {
    _fs_mtime_perl_impl "$@"
}

#[pub(super)]
_fs_mode() {
    _fs_mode_perl_impl "$@"
}

#[pub(super)]
_fs_owner() {
    _fs_owner_perl_impl "$@"
}
