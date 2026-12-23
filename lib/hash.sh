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
# hash, which is a fact about the machine; 1 when the file cannot be read,
# which is a fact about the argument. Collapsing the last two is how "I could
# not check" gets reported as "it did not match".
# Usage: hash_sha256 <path> -> a lowercase hex digest
hash_sha256() {
    local path="${1:-}" impl out
    [ -n "$path" ] || return 1
    [ -r "$path" ] || { log_error "hash: nothing readable at ${path}"; return 1; }

    impl="$(hash_impl)"
    case "$impl" in
        sha256sum) out="$(deps_run sha256sum -- "$path" 2>/dev/null)" ;;
        shasum)    out="$(deps_run shasum -a 256 -- "$path" 2>/dev/null)" ;;
        openssl)   out="$(deps_run openssl dgst -sha256 -- "$path" 2>/dev/null)"
                   # `openssl dgst` writes `SHA256(path)= <digest>`, so the
                   # digest is the last field rather than the first.
                   out="${out##* }" ;;
        *) log_warn "hash: no sha256sum, shasum or openssl here"; return 2 ;;
    esac

    _hash_line "$out"
    [ -n "$_hl_digest" ] || { log_error "hash: ${impl} produced nothing for ${path}"; return 1; }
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
    local path="${1:-}" out
    [ -n "$path" ] || return 1
    [ -r "$path" ] || { log_error "hash: nothing readable at ${path}"; return 1; }
    deps_has b3sum || { log_warn "hash: no b3sum here, so no BLAKE3 digest"; return 2; }

    local rc=0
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
# that cannot be read is left out and named on stderr, and so are a path with a
# line end in it, which has no line of its own, and `-`, which is no file to the
# tools.
# Usage: hash_sha256_files <path>... -> `<digest> <path>` lines; returns 1 where any was left out, 2 where nothing here can hash
hash_sha256_files() {
    local impl
    impl="$(hash_impl)"
    case "$impl" in
        sha256sum) _hash_files sha256sum -- "$@" ;;
        shasum)    _hash_files shasum -a 256 -- "$@" ;;
        openssl)   _hash_files openssl dgst -sha256 -- "$@" ;;
        *) log_warn "hash: no sha256sum, shasum or openssl here"; return 2 ;;
    esac
}

#[pub]
# The BLAKE3 digest of each of many files, by one run of `b3sum`, as
# `hash_sha256_files` gives the sha256.
# Usage: hash_blake3_files <path>... -> `<digest> <path>` lines; returns 1 where any was left out, 2 where there is no b3sum that gives one
hash_blake3_files() {
    deps_has b3sum || { log_warn "hash: no b3sum here, so no BLAKE3 digest"; return 2; }
    _hash_files b3sum -- "$@"
}

# _hash_files <tool> [<its option>...] -- <path>... -> what the two above print
# The names go in through `xargs`, which starts the tool again where one command
# line cannot hold them all, and keeps their order.
_hash_files() {
    local tool="$1" words="" path out rc=0 left=0 paired=0 nl='
'
    shift
    while [ "$1" != -- ]; do words="$words $1"; shift; done
    shift
    for path in "$@"; do
        case "$path" in -|*"$nl"*) left=1; break ;; esac
    done
    if [ "$left" -eq 1 ]; then
        for path in "$@"; do
            shift
            case "$path" in
                -) log_error "hash: - is standard input to the tools and is left out; a file of that name is ./-" ;;
                *"$nl"*) log_error "hash: a path with a line end in it is left out: ${path}" ;;
                *) set -- "$@" "$path" ;;
            esac
        done
    fi
    [ $# -gt 0 ] || return "$left"

    # The tool's options are plain words, split on purpose.
    # shellcheck disable=SC2086
    if deps_has xargs; then
        out="$(IFS=' '; printf '%s\0' "$@" | deps_run xargs -0 "$(deps_path "$tool")" $words -- 2>/dev/null)" || rc=$?
    else
        out="$(IFS=' '; deps_run "$tool" $words -- "$@" 2>/dev/null)" || rc=$?
    fi
    _hash_pair "$tool" "$out" "$@" || paired=$?
    # One that ran, refused nothing and gave no digest is no tool, as for one file.
    if [ "$paired" -eq 3 ]; then
        [ "$rc" -ne 0 ] || { log_warn "hash: ${tool} gave no digest"; return 2; }
        for path in "$@"; do log_error "hash: ${tool} could not hash ${path}"; done
        paired=1
    fi
    return "$(( left | paired ))"
}

# _hash_pair <tool> <what it printed> <path>... -> a line for each path that has
# one; rc 1 where some have none, each named on stderr, 3 where none has
# Each line is of the next of the paths that it names, and those passed over on
# the way to it are the ones the tool refused.
_hash_pair() {
    local tool="$1" out="$2" line path got=0 left=0
    shift 2
    while IFS= read -r line; do
        if [ "$tool" = openssl ]; then
            # `SHA2-256(path)= <digest>`
            _hl_digest="${line##* }" _hl_name="${line#*\(}"
            _hl_name="${_hl_name%")= $_hl_digest"}"
        else
            _hash_line "$line"
        fi
        _hash_is_digest "$_hl_digest" || continue
        while [ $# -gt 0 ]; do
            path="$1"; shift
            [ "$path" != "$_hl_name" ] || break
            log_error "hash: ${tool} could not hash ${path}"; left=1
            path=""
        done
        [ -n "$path" ] || break
        printf '%s %s\n' "$_hl_digest" "$path"
        got=1
    done <<OUT
$out
OUT
    [ "$got" -eq 1 ] || [ "$left" -eq 1 ] || return 3
    for path in "$@"; do log_error "hash: ${tool} could not hash ${path}"; left=1; done
    return "$left"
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
