#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/hash.sh - Digests, and reading somebody's list of them
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Layer 0: shells out to the hashing tool the machine has, and refuses with
# status 2 where there is none.
#
# Generating a digest (sha256 through whatever the machine has, BLAKE3 through
# `b3sum`) and reading one out of a file, and nothing else. Deciding
# whether a digest is *acceptable* is a policy question, and policy is not what
# this library is for: a caller comparing two strings knows what it wants to
# happen when they differ, and this does not.
#
# The whole difficulty is that the tool is named differently per system.
# `sha256sum` on linux, `shasum -a 256` on a mac, and neither on a stripped
# container, so the answer "there is no way to hash here" has to be
# distinguishable from "it hashed to nothing", which is why the exit codes are
# what they are.
#
# Usage:
#   use hash
#
#   sum="$(hash_sha256 ./file)" || echo "could not hash it"
#   hash_blake3_files ./store/*          # one `<digest> <path>` line each
#   hash_sums_get ./SHA256SUMS "thing.tar.gz"
# =============================================================================

[ -n "${_NUTSHELL_HASH_SH:-}" ] && return 0
_NUTSHELL_HASH_SH=1

use log deps

#[pub]
# Which tool this machine hashes with, or nothing.
# Usage: hash_impl -> "sha256sum" | "shasum" | "openssl" | ""
hash_impl() {
    if   deps_has sha256sum; then printf 'sha256sum'
    elif deps_has shasum;    then printf 'shasum'
    elif deps_has openssl;   then printf 'openssl'
    fi
}

# _hash_line <line> -> `_hl_digest` and `_hl_name`, of a line the tools write:
# the digest, a space, a space or the star of a binary read, and the name. A name
# holding a backslash or a line end is written with each escaped, and a backslash
# before the digest says that it was.
_hash_line() {
    local line="$1" name rest escaped=""
    case "$line" in '\'*) line="${line#?}" escaped=1 ;; esac
    _hl_digest="${line%% *}"
    name="${line#* }"
    case "$name" in ' '*|'*'*) name="${name#?}" ;; esac
    _hl_name="$name"
    [ -n "$escaped" ] || return 0
    _hl_name=""
    while :; do
        case "$name" in
            *'\'*) _hl_name="${_hl_name}${name%%\\*}"; rest="${name#*\\}" ;;
            *)     _hl_name="${_hl_name}${name}"; return 0 ;;
        esac
        case "$rest" in
            n*) _hl_name="${_hl_name}
" ;;
            r*) _hl_name="${_hl_name}$(printf '\r')" ;;
            *)  _hl_name="${_hl_name}\\" ;;
        esac
        name="${rest#?}"
    done
}

# _hash_is_digest <text> -> 0 for the 64 lowercase hex digits both digests here are
_hash_is_digest() {
    case "$1" in ''|*[!0-9a-f]*) return 1 ;; esac
    [ "${#1}" -eq 64 ]
}

#[pub]
# The sha256 of a file.
#
# **Three outcomes and three exit codes, because a caller has to tell them
# apart.** 0 with the digest on stdout; 2 when there is nothing here that can
# hash, a tool that gives no digest included, which is a fact about the machine;
# 1 when the file cannot be read, which is a fact about the argument. Collapsing
# the last two is how "I could not check" gets reported as "it did not match".
# Usage: hash_sha256 <path> -> a lowercase hex digest
hash_sha256() {
    local path="${1:-}" impl out rc=0
    [ -n "$path" ] || return 1
    # `-` is standard input to the tools, after a `--` as well.
    [ "$path" != - ] || path=./-
    [ -r "$path" ] || { log_error "hash: nothing readable at ${path}"; return 1; }

    impl="$(hash_impl)"
    case "$impl" in
        sha256sum) out="$(deps_run sha256sum -- "$path" 2>/dev/null)" || rc=$? ;;
        shasum)    out="$(deps_run shasum -a 256 -- "$path" 2>/dev/null)" || rc=$? ;;
        openssl)   out="$(deps_run openssl dgst -sha256 -- "$path" 2>/dev/null)" || rc=$?
                   # `openssl dgst` writes `SHA256(path)= <digest>`, so the
                   # digest is the last field rather than the first.
                   out="${out##* }" ;;
        *) log_warn "hash: no sha256sum, shasum or openssl here"; return 2 ;;
    esac

    [ "$rc" -eq 0 ] || { log_error "hash: ${impl} could not hash ${path}"; return 1; }
    _hash_line "$out"
    # As `hash_blake3` has it: a tool that ran and gave none is no tool.
    _hash_is_digest "$_hl_digest" || { log_warn "hash: ${impl} gave no digest for ${path}"; return 2; }
    printf '%s' "$_hl_digest"
}

#[pub]
# The BLAKE3 digest of a file, through `b3sum`.
#
# There is no fallback: no base image carries a second BLAKE3 tool, and a digest
# from a different algorithm would be a wrong answer rather than a slower one.
# The exit codes are `hash_sha256`'s: 0 with the digest on stdout, 2 where
# `b3sum` is absent or exits 0 with no digest, which is a fact about the
# machine, and 1 when the file cannot be read or `b3sum` refuses it.
# Usage: hash_blake3 <path> -> a lowercase hex digest
hash_blake3() {
    local path="${1:-}" out rc=0
    [ -n "$path" ] || return 1
    [ "$path" != - ] || path=./-
    [ -r "$path" ] || { log_error "hash: nothing readable at ${path}"; return 1; }
    deps_has b3sum || { log_warn "hash: no b3sum here, so no BLAKE3 digest"; return 2; }

    out="$(deps_run b3sum -- "$path" 2>/dev/null)" || rc=$?
    # b3sum refusing the input, a directory say, is a fact about the input.
    [ "$rc" -eq 0 ] || { log_error "hash: b3sum could not hash ${path}"; return 1; }
    _hash_line "$out"
    # A b3sum that ran and gave no digest, a stand-in or a broken install, is
    # no BLAKE3 here, the same fact as no b3sum at all.
    _hash_is_digest "$_hl_digest" || { log_warn "hash: b3sum gave no digest for ${path}"; return 2; }
    printf '%s' "$_hl_digest"
}

#[pub]
# The sha256 of each of many files, by one run of the tool where a call a file
# starts one each.
#
# A line a file, in the order they were given, and the path as it was given. One
# that cannot be read is left out and named on stderr, and so is a path with a
# line end in it, which has no line of its own. One space stands between the two and
# nothing is escaped, so it is no sums file to `hash_sums_get`.
# Usage: hash_sha256_files <path>... -> `<digest> <path>` lines; returns 1 where any was left out, 2 where nothing here can hash
hash_sha256_files() {
    local impl
    impl="$(hash_impl)"
    case "$impl" in
        sha256sum) _hash_files hash_sha256 sha256sum -- "$@" ;;
        shasum)    _hash_files hash_sha256 shasum -a 256 -- "$@" ;;
        openssl)   _hash_files hash_sha256 openssl dgst -sha256 -- "$@" ;;
        *) log_warn "hash: no sha256sum, shasum or openssl here"; return 2 ;;
    esac
}

#[pub]
# The BLAKE3 digest of each of many files, by one run of `b3sum`, as
# `hash_sha256_files` gives the sha256.
# Usage: hash_blake3_files <path>... -> `<digest> <path>` lines; returns 1 where any was left out, 2 where there is no b3sum that gives one
hash_blake3_files() {
    deps_has b3sum || { log_warn "hash: no b3sum here, so no BLAKE3 digest"; return 2; }
    _hash_files hash_blake3 b3sum -- "$@"
}

# _hash_files <call> <tool> [<its option>...] -- <path>... -> what the two above
# print, <call> being the one that hashes a single file
#
# A line of the tool's is a file's by its place, never by the name in it: b3sum
# writes a name that is not UTF-8 with another character for the byte. So the
# lines are taken only where the tool refused nothing and gave one for each file.
# Where it did not, each file is hashed by itself.
_hash_files() {
    local call="$1" tool="$2" words="" path digest out line kept="" i=0 n=0 rc=0 left=0 alone="" nl='
'
    shift 2
    while [ "$1" != -- ]; do words="$words $1"; shift; done
    shift
    for path in "$@"; do
        i=$((i + 1))
        case "$path" in
            *"$nl"*) log_error "hash: a path with a line end in it is left out: ${path}"; left=1; continue ;;
            # Standard input to the tools, and a file to the one that hashes one. What
            # is a descriptor of the caller's is another behind `xargs`.
            -|/dev/*|/proc/*) alone=1 ;;
        esac
        if [ -r "$path" ] && [ ! -d "$path" ]; then
            kept="$kept \"\${$i}\""
            # A pipe can be read once, and not again after a tool refused another.
            [ -f "$path" ] || alone=1
        else
            log_error "hash: nothing readable at ${path}"; left=1
        fi
    done
    # Their places and nothing of what they are called, so nothing of it is run.
    [ "$left" -eq 0 ] || eval "set -- $kept"
    [ "$#" -gt 0 ] || return "$left"

    if [ -z "$alone" ]; then
        # The names go in through `xargs`, which starts the tool again where one
        # command line cannot hold them all, and keeps their order. The options are
        # plain words, split on purpose.
        # shellcheck disable=SC2086
        if deps_has xargs; then
            out="$(IFS=' '; printf '%s\0' "$@" | deps_run xargs -0 "$(deps_path "$tool")" $words -- 2>/dev/null)" || rc=$?
        else
            out="$(IFS=' '; deps_run "$tool" $words -- "$@" 2>/dev/null)" || rc=$?
        fi
        [ "$rc" -ne 0 ] || out="$(_hash_digests "$tool" "$out")" || rc=1
        # Each is 64 digits and a line end, so how long they are says how many.
        if [ "$rc" -eq 0 ] && [ "$(( (${#out} + 1) / 65 ))" -eq "$#" ]; then
            for path in "$@"; do
                IFS= read -r digest || break
                printf '%s %s\n' "$digest" "$path"
            done <<OUT
$out
OUT
            return "$left"
        fi
    fi

    n=0
    for path in "$@"; do
        rc=0; digest="$("$call" "$path")" || rc=$?
        case "$rc" in
            0) printf '%s %s\n' "$digest" "$path"; n=1 ;;
            2) [ "$n" -eq 1 ] || return 2; left=1 ;;
            *) left=1 ;;
        esac
    done
    return "$left"
}

# _hash_digests <tool> <what it printed> -> the digest of each line, one a line; rc 1
# where a line has none
_hash_digests() {
    local line
    while IFS= read -r line; do
        # openssl writes `SHA2-256(path)= <digest>`, the others the digest first,
        # behind a backslash where the name after it is escaped.
        if [ "$1" = openssl ]; then line="${line##* }"
        else line="${line#\\}"; line="${line%% *}"; fi
        _hash_is_digest "$line" || return 1
        printf '%s\n' "$line"
    done <<OUT
$2
OUT
}

#[pub]
# The digest a sums file gives for one name.
#
# The `<digest>  <name>` shape every one of these tools writes and reads. The
# separator is two spaces for a text read and a space and a star for a binary
# one, and both appear in the wild, so the name is matched off the end of the
# line rather than by splitting on a fixed separator. A name the tool escaped is
# asked for as the file is called.
#
# **A name that is not listed is not an error.** A sums file covering three of
# four files is an ordinary thing to publish, and the fourth is unlisted rather
# than wrong.
# Usage: hash_sums_get <sums file> <name> -> a digest, or nothing and 1
hash_sums_get() {
    local file="${1:-}" want="${2:-}"
    [ -n "$file" ] && [ -n "$want" ] || return 2
    [ -r "$file" ] || return 1
    hash_sums_pick "$want" < "$file"
}

#[pub]
# The same, from a sums file on stdin.
# Usage: printf '%s' "$body" | hash_sums_pick <name>
hash_sums_pick() {
    local want="${1:-}" line
    [ -n "$want" ] || return 2
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            ''|'#'*) continue ;;
        esac
        _hash_line "$line"
        [ "$_hl_name" = "$want" ] || continue
        printf '%s' "$_hl_digest"
        return 0
    done
    return 1
}

#[pub]
# One digest for a directory and everything under it, so two trees of the same
# files, names and links have the same one and a change to any of them another.
#
# It is the sha256 of a list: a `<digest>  ./<path>` line for each file, sorted by
# path byte for byte, then for each link a `link ./<path>` line and a `  to <target>`
# line, sorted the same. A tree with no links is so what
# `find . -type f | LC_ALL=C sort | xargs sha256sum | sha256sum` says in it, where no
# name has a blank or a backslash. A link is not followed. Modes, times, owners and
# empty directories are not in it.
#
# What the list has no line for is refused and named, never left out in silence:
# a file that cannot be read, a name or a target with a line end in it, and a pipe,
# a socket or a device.
# Usage: hash_tree <dir> -> a lowercase hex digest; returns 1 where a part of it cannot be read or listed, 2 where nothing here can hash
hash_tree() {
    [ -n "${1:-}" ] && [ -d "$1" ] || { log_error "hash: no directory at ${1:-}"; return 1; }
    [ -n "$(hash_impl)" ] || { log_warn "hash: no sha256sum, shasum or openssl here"; return 2; }
    ( _hash_tree_list "$1" ) || return "$?"
}

# _hash_tree_list <dir> -> `hash_tree`'s digest. In a shell of its own: it moves
# into the directory, and splits and globs its own way.
_hash_tree_list() {
    set +e; set -f
    local nl='
' at odd files links sums path to list=""
    # A `-` by itself is the directory before this one to `cd`.
    case "$1" in /*) at="$1" ;; *) at="./$1" ;; esac
    CDPATH= cd -- "$at" || { log_error "hash: ${1} cannot be entered"; return 1; }
    odd="$(find . \( -name "*${nl}*" -o ! -type f ! -type d ! -type l \) -print)" \
        || { log_error "hash: not all of ${1} can be read"; return 1; }
    [ -z "$odd" ] || { log_error "hash: no line can be given to ${odd%%"$nl"*} in ${1}"; return 1; }

    files="$(find . -type f -print | LC_ALL=C sort)"
    links="$(find . -type l -print | LC_ALL=C sort)"
    if [ -n "$files" ]; then
        IFS="$nl"
        # One word a line, split on purpose.
        # shellcheck disable=SC2086
        set -- $files
        unset IFS
        sums="$(hash_sha256_files "$@")" || return "$?"
        # The two spaces of a sums file, where that call has one.
        list="$(printf '%s\n' "$sums" | sed 's/ /  /')${nl}"
    fi
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        # Ended by a mark, since a target may end in a line end and `$(...)` cuts it.
        to="$(readlink "$path" && printf .)" || { log_error "hash: ${1}: ${path} cannot be read"; return 1; }
        to="${to%??}"
        case "$to" in *"$nl"*) log_error "hash: ${path} leads to a name with a line end in it"; return 1 ;; esac
        list="${list}link ${path}${nl}  to ${to}${nl}"
    done <<LINKS
$links
LINKS
    printf '%s' "$list" | hash_sha256 /dev/stdin
}
