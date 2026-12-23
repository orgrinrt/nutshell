#!/usr/bin/env bash
# =============================================================================
# nutshell/core/fs.sh - Filesystem primitives
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Layer 0 (Core): Depends on deps.sh for tool detection
#
# This module provides filesystem operations. Functions that require
# external tools with variant differences (like stat) use lazy-init stubs
# that, on first call, select and source the appropriate implementation.
# =============================================================================

# A guard of its own rather than `nut_once`, which reads `BASH_SOURCE` and uses
# `printf -v`. A file on the floor cannot ask a bash-only function whether it
# has been loaded: under a POSIX shell `nut_once` is not found, the `|| return
# 0` returns from the whole file, and the module then defines nothing while
# reporting success.
[ -n "${_NUTSHELL_FS_SH:-}" ] && return 0
_NUTSHELL_FS_SH=1

# -----------------------------------------------------------------------------
# Dependencies
# -----------------------------------------------------------------------------

# Declared, not sourced by path. A hand-rolled `source` loads the module and
# hides it from the module-contract check, which reads `use` lines, so the
# dependency was real and unrecorded at once.
use deps

# The two variables that were here computed a path to the implementation
# directory from `BASH_SOURCE`, and nothing read the second. They are from
# before the resolver, when an implementation was sourced by path; it is loaded
# by name now, which is what makes the module contract checkable at all.

# -----------------------------------------------------------------------------
# Module status
# -----------------------------------------------------------------------------

_FS_READY=""
_FS_ERROR=""

# _fs_check -> `_FS_READY`, whether basic filesystem tools are here; asked at
# load, and again at the first question after a reset
_fs_check() {
    [ -z "$_FS_READY" ] || return 0
    if deps_has_any "stat" "perl"; then
        _FS_READY=1
    else
        _FS_READY=0
        _FS_ERROR="No stat tool available (need stat or perl)"
    fi
}
# Asked at load, as it always was; after a reset it waits for the question.
_fs_check

# _fs_stubs -> the functions a pick binds, as they are before the pick: each
# makes it at its first call
_fs_stubs() {
    _fs_size() {
        _fs_size_pick "$@"
    }
    _fs_mtime() {
        _fs_mtime_pick "$@"
    }
}
_fs_stubs

# _fs_reset -> the picks and the check forgotten. The guard refuses in a file that
# `nut-lower` wrote, where the pick was made for good and nothing makes another.
_fs_reset() {
    _FS_READY=""
    nut_lazy_guard _fs_size 2>/dev/null && _fs_stubs
    return 0
}
deps_on_reset _fs_reset

# -----------------------------------------------------------------------------
# Existence checks (pure bash; no external tools needed)
# -----------------------------------------------------------------------------

#[pub]
#[allow(trivial_wrapper)]
# Check if path exists (file or directory)
# Usage: fs_exists "path" -> returns 0 (true) or 1 (false)
fs_exists() {
    [ -e "${1:-}" ]
}

#[pub]
#[allow(trivial_wrapper)]
# Check if path is a regular file
# Usage: fs_is_file "path" -> returns 0 (true) or 1 (false)
fs_is_file() {
    [ -f "${1:-}" ]
}

#[pub]
#[allow(trivial_wrapper)]
# Check if path is a directory
# Usage: fs_is_dir "path" -> returns 0 (true) or 1 (false)
fs_is_dir() {
    [ -d "${1:-}" ]
}

#[pub]
#[allow(trivial_wrapper)]
# Check if path is a symbolic link
# Usage: fs_is_link "path" -> returns 0 (true) or 1 (false)
fs_is_link() {
    [ -L "${1:-}" ]
}

#[pub]
#[allow(trivial_wrapper)]
# Check if file is readable
# Usage: fs_is_readable "path" -> returns 0 (true) or 1 (false)
fs_is_readable() {
    [ -r "${1:-}" ]
}

#[pub]
#[allow(trivial_wrapper)]
# Check if file is writable
# Usage: fs_is_writable "path" -> returns 0 (true) or 1 (false)
fs_is_writable() {
    [ -w "${1:-}" ]
}

#[pub]
#[allow(trivial_wrapper)]
# Check if file is executable
# Usage: fs_is_executable "path" -> returns 0 (true) or 1 (false)
fs_is_executable() {
    [ -x "${1:-}" ]
}

#[pub]
#[allow(trivial_wrapper)]
# Check if file is non-empty
# Usage: fs_is_nonempty "path" -> returns 0 (true) or 1 (false)
fs_is_nonempty() {
    [ -s "${1:-}" ]
}

# -----------------------------------------------------------------------------
# Directory operations (standard tools)
# -----------------------------------------------------------------------------

#[pub]
# Create directory (and parents) if it doesn't exist
# Usage: fs_mkdir "/path/to/dir" -> returns 0 on success
fs_mkdir() {
    local path="${1:-}"
    [ -z "$path" ] && return 1
    [ -d "$path" ] && return 0
    mkdir -p -- "$path"
}

# -----------------------------------------------------------------------------
# File operations (standard tools)
# -----------------------------------------------------------------------------

#[pub]
# Remove file or directory (safe - doesn't fail if missing)
# Usage: fs_rm "/path/to/remove" -> returns 0 on success
fs_rm() {
    local path="${1:-}"
    [ -z "$path" ] && return 1
    [ ! -e "$path" ] && return 0
    rm -rf -- "$path"
}

#[pub]
# Copy file or directory
# Usage: fs_cp "source" "dest" -> returns 0 on success
fs_cp() {
    local src="${1:-}"
    local dst="${2:-}"
    { [ -z "$src" ] || [ -z "$dst" ]; } && return 1
    [ ! -e "$src" ] && return 1
    cp -R -- "$src" "$dst"
}

#[pub]
# Move file or directory
# Usage: fs_mv "source" "dest" -> returns 0 on success
fs_mv() {
    local src="${1:-}"
    local dst="${2:-}"
    { [ -z "$src" ] || [ -z "$dst" ]; } && return 1
    [ ! -e "$src" ] && return 1
    mv -- "$src" "$dst"
}

# -----------------------------------------------------------------------------
# Path manipulation (pure bash + standard tools)
# -----------------------------------------------------------------------------

#[pub]
# A path spelt so that no tool reads it as anything but a path, into `_fso`:
# a relative name from `./`, so one that begins with `-` is no option, a lone
# `-` is no standard input, and `x=y` is no `awk` assignment. An absolute path
# is all of that already and is taken as it is. Where a tool has a way to end
# its options it still reads `-` as standard input, and `awk` reads `x=y` as an
# assignment whatever comes before it, so the spelling is what holds for every
# tool alike.
# Usage: fs_operand "$path"; tool "$_fso"
fs_operand() {
    case "${1:-}" in
        /*) _fso="$1" ;;
        *) _fso="./${1:-}" ;;
    esac
}

#[pub]
# The file a path leads to, into `_fsl`: the path itself, spelt as `fs_operand`
# spells it, or where a link there ends, link after link. For a write that puts a
# new file in place of an old one, which over a link's own path leaves a plain
# file where the link was and the file it led to as it was.
# Usage: fs_follow "$path" && mv "$new" "$_fsl" -> returns 1 for a link that leads round in a circle
fs_follow() {
    local _fso to left=40
    fs_operand "${1:-}"; _fsl="$_fso"
    while [ -L "$_fsl" ]; do
        [ "$left" -gt 0 ] || return 1
        left=$(( left - 1 ))
        # Ended by a mark, since a name may end in a line end and `$(...)` cuts it.
        to="$(readlink "$_fsl" && printf .)" || return 1
        to="${to%??}"
        case "$to" in
            /*) _fsl="$to" ;;
            *) _fsl="${_fsl%/*}/$to" ;;
        esac
    done
}

#[pub]
# A file to write in place of the one a path leads to, into `_fsd`: a copy of it
# beside it, so it has its mode and a rename puts it there whole, writable even
# where the file is not. Written, it goes to `fs_draft_put`; given up, `_fsd` is
# the caller's to remove. `_fsl` and `_fsw` are the draft's as well, so a caller
# has the three as locals of its own.
# Usage: fs_draft "$path" && make_it >| "$_fsd" && fs_draft_put -> returns 1 where none can be made, and leaves nothing
fs_draft() {
    fs_follow "${1:-}" || return 1
    _fsw=""
    if deps_has mktemp; then
        _fsd="$(deps_run mktemp "$_fsl.XXXXXX")" || return 1
    else
        # Made only where the name is free.
        _fsd="$_fsl.$$.${RANDOM:-0}"
        (set -C; umask 077; : > "$_fsd") 2>/dev/null || return 1
    fi
    if cp -p "$_fsl" "$_fsd"; then
        [ ! -w "$_fsd" ] || return 0
        chmod u+w "$_fsd" && { _fsw=1; return 0; }
    fi
    rm -f "$_fsd"
    return 1
}

#[pub]
# Put the file `fs_draft` made in place of the one it was made for, so a reader
# sees the old one or the new one and never half of either, and a link to it
# still leads to it.
# Usage: fs_draft_put -> returns 1 where it could not, the file as it was and the draft gone
fs_draft_put() {
    if { [ -z "$_fsw" ] || chmod u-w "$_fsd"; } && mv -f "$_fsd" "$_fsl"; then return 0; fi
    rm -f "$_fsd"
    return 1
}

#[pub]
# Get absolute path, every link among its directories resolved. A file that is a
# link itself keeps its name; `fs_follow` goes to the file it leads to.
# Usage: fs_realpath "relative/path" -> "/absolute/path"
fs_realpath() {
    local path="${1:-}"
    [ -z "$path" ] && return 1
    # `cd` takes a leading `-` as an option, and a lone `-` as the last directory
    # it was in, `--` or not, so a relative name is spelt from `.` for it. Each
    # `cd` here sets `CDPATH` empty, so a relative name is never looked up in it.
    local _fso p
    fs_operand "$path"; p="$_fso"

    if [ -d "$p" ]; then
        (CDPATH= cd "$p" && pwd -P)
    elif [ -f "$p" ]; then
        local dir base
        dir="$(CDPATH= cd "$(dirname -- "$p")" && pwd -P)"
        base="$(basename -- "$p")"
        echo "${dir}/${base}"
    else
        # Path doesn't exist - resolve what we can
        local dir base
        dir="$(dirname -- "$p")"
        base="$(basename -- "$p")"
        if [ -d "$dir" ]; then
            echo "$(CDPATH= cd "$dir" && pwd -P)/${base}"
        else
            echo "$path"
        fi
    fi
}

#[pub]
# Get directory portion of path
# Usage: fs_dirname "/path/to/file" -> "/path/to"
fs_dirname() {
    local path="${1:-}"
    [ -z "$path" ] && return 1
    dirname -- "$path"
}

#[pub]
# Get filename portion of path
# Usage: fs_basename "/path/to/file.txt" -> "file.txt"
fs_basename() {
    local path="${1:-}"
    [ -z "$path" ] && return 1
    basename -- "$path"
}

#[pub]
# Get file extension
# Usage: fs_extension "file.txt" -> "txt"
fs_extension() {
    local path="${1:-}"
    local base
    base="$(basename -- "$path")"
    
    # No extension if no dot or starts with dot
    case "$base" in
        *.*) ;;
        *) return 0 ;;
    esac
    # A name that is only a leading dot and one word is all extension and no
    # stem, which is a dotfile rather than a file with a suffix.
    case "$base" in
        .*) case "${base#.}" in *.*) ;; *) return 0 ;; esac ;;
    esac
    
    echo "${base##*.}"
}

#[pub]
# Get filename without extension
# Usage: fs_basename_no_ext "file.txt" -> "file"
fs_basename_no_ext() {
    local path="${1:-}"
    local base
    base="$(basename -- "$path")"
    
    # No extension to remove
    case "$base" in
        *.*) ;;
        *) echo "$base"; return 0 ;;
    esac
    case "$base" in
        .*) case "${base#.}" in *.*) ;; *) echo "$base"; return 0 ;; esac ;;
    esac
    
    echo "${base%.*}"
}

# -----------------------------------------------------------------------------
# File information - LAZY INIT STUBS
# These stubs select and source the best implementation on first call
# -----------------------------------------------------------------------------

#[pub]
# Get file size in bytes
# Usage: fs_size "/path/to/file" -> "12345"
fs_size() {
    _deps_follow
    _fs_size "$@"
}

# _fs_size_pick -> picks what `_fs_size` is, binds it, and calls it
_fs_size_pick() {
    nut_lazy_guard _fs_size || return 1
    local _NUT_LAZY__fs_size=1
    # First call: decide which implementation to use
    local impl=""
    
    if deps_has "stat"; then
        local variant; variant="$(deps_variant stat)"
        case "$variant" in
            gnu)     impl="stat_gnu" ;;
            bsd)     impl="stat_bsd" ;;
            *)
                # Unknown variant; try perl if available
                if deps_has "perl"; then
                    impl="perl_stat"
                else
                    # Guess based on OS
                    case "$(uname -s)" in
                        Darwin*) impl="stat_bsd" ;;
                        *)       impl="stat_gnu" ;;
                    esac
                fi
                ;;
        esac
    elif deps_has "perl"; then
        impl="perl_stat"
    fi
    
    # Written out rather than assembled from `$impl`.
    #
    # Named, not sourced by a path: the resolver knows where the module is,
    # loads it once however many callers arrive, and the declaration covers
    # it. That part was already right.
    #
    # What was not: `nut_reload "super::fs::impl::${impl}"` builds the name at
    # run time, so nothing reading this file can tell which modules it can
    # reach. Every other dispatch in the library is literal, thirteen of them
    # in `text.sh` alone, and these two were the only ones that were not. A
    # pass that drops what nothing calls would drop two of these three and
    # fail at first call on whichever machine has the other `stat`.
    #
    # The set is closed and has three members, so writing them out costs four
    # lines and makes the whole library statically readable.
    case "$impl" in
        stat_gnu)  nut_reload super::fs::impl::stat_gnu ;;
        stat_bsd)  nut_reload super::fs::impl::stat_bsd ;;
        perl_stat) nut_reload super::fs::impl::perl_stat ;;
    esac

    if [ -z "$impl" ]; then
        _fs_size() {
            echo "[ERROR] fs_size: no stat tool available" >&2
            return 1
        }
    fi
    
    # Call the now-replaced function
    _fs_size "$@"
}

#[pub]
# Get file modification time (epoch seconds)
# Usage: fs_mtime "/path/to/file" -> "1234567890"
fs_mtime() {
    _deps_follow
    _fs_mtime "$@"
}

# _fs_mtime_pick -> picks what `_fs_mtime` is, binds it, and calls it
_fs_mtime_pick() {
    nut_lazy_guard _fs_mtime || return 1
    local _NUT_LAZY__fs_mtime=1
    # First call: decide which implementation to use
    local impl=""
    
    if deps_has "stat"; then
        local variant; variant="$(deps_variant stat)"
        case "$variant" in
            gnu)     impl="stat_gnu" ;;
            bsd)     impl="stat_bsd" ;;
            *)
                if deps_has "perl"; then
                    impl="perl_stat"
                else
                    case "$(uname -s)" in
                        Darwin*) impl="stat_bsd" ;;
                        *)       impl="stat_gnu" ;;
                    esac
                fi
                ;;
        esac
    elif deps_has "perl"; then
        impl="perl_stat"
    fi
    
    # Written out rather than assembled from `$impl`.
    #
    # Named, not sourced by a path: the resolver knows where the module is,
    # loads it once however many callers arrive, and the declaration covers
    # it. That part was already right.
    #
    # What was not: `nut_reload "super::fs::impl::${impl}"` builds the name at
    # run time, so nothing reading this file can tell which modules it can
    # reach. Every other dispatch in the library is literal, thirteen of them
    # in `text.sh` alone, and these two were the only ones that were not. A
    # pass that drops what nothing calls would drop two of these three and
    # fail at first call on whichever machine has the other `stat`.
    #
    # The set is closed and has three members, so writing them out costs four
    # lines and makes the whole library statically readable.
    case "$impl" in
        stat_gnu)  nut_reload super::fs::impl::stat_gnu ;;
        stat_bsd)  nut_reload super::fs::impl::stat_bsd ;;
        perl_stat) nut_reload super::fs::impl::perl_stat ;;
    esac

    if [ -z "$impl" ]; then
        _fs_mtime() {
            echo "[ERROR] fs_mtime: no stat tool available" >&2
            return 1
        }
    fi
    
    # Call the now-replaced function
    _fs_mtime "$@"
}

# -----------------------------------------------------------------------------
# Temporary files (standard tools)
# -----------------------------------------------------------------------------

#[pub]
# Create a temporary file and print its path
# Usage: fs_temp_file [prefix] -> "/tmp/prefix.XXXXXX"
fs_temp_file() {
    local prefix="${1:-tmp}"
    
    if deps_has "mktemp"; then
        deps_run mktemp "${TMPDIR:-/tmp}/${prefix}.XXXXXX"
    else
        # Fallback using $$ and RANDOM
        local path="${TMPDIR:-/tmp}/${prefix}.${$}.${RANDOM}"
        touch "$path" && echo "$path"
    fi
}

#[pub]
# Create a temporary directory and print its path
# Usage: fs_temp_dir [prefix] -> "/tmp/prefix.XXXXXX"
fs_temp_dir() {
    local prefix="${1:-tmp}"
    
    if deps_has "mktemp"; then
        deps_run mktemp -d "${TMPDIR:-/tmp}/${prefix}.XXXXXX"
    else
        # Fallback using $$ and RANDOM
        local path="${TMPDIR:-/tmp}/${prefix}.${$}.${RANDOM}"
        mkdir -p "$path" && echo "$path"
    fi
}

# -----------------------------------------------------------------------------
# Module readiness check
# -----------------------------------------------------------------------------

#[pub]
# Check if fs module is ready to use
# Usage: fs_ready -> returns 0 if ready, 1 if not
fs_ready() {
    _deps_follow
    _fs_check
    [ "$_FS_READY" = "1" ]
}

#[pub]
# Get fs module error message (if not ready)
# Usage: fs_error -> prints error message
fs_error() {
    _deps_follow
    _fs_check
    echo "$_FS_ERROR"
}
