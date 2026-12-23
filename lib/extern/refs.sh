#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/extern/refs.sh - what a ref means, and what it resolved to
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Loaded by `lib/extern.sh`. Asks a remote what it calls a ref, and keeps the
# answer for a branch.

[ -n "${_NUTSHELL_EXTERN_REFS_SH:-}" ] && return 0
_NUTSHELL_EXTERN_REFS_SH=1

use fs super::extern::store

# Two kinds, and the difference is whether the ref moves. A branch names the
# remote's head of that branch, now, so the dependency comes up to it on every
# run. A tag or a revision names one commit forever.
#
# A branch pin that locks itself the first time is not a pin on a branch, it is
# a pin on whatever that branch happened to be. That is how a consumer ended up
# holding its dependency's first commit while months of work went past it, and
# the only symptom was a module that would not resolve.
#
# Asking the remote is a round trip, so the answer is kept for an hour: long
# enough that a script in a loop does not talk to the network every time, short
# enough that somebody who just pushed sees it on the next run.

EXTERN_BRANCH_TTL="${EXTERN_BRANCH_TTL:-3600}"

# What the remote calls this ref. Prints "heads <sha>" or "tags <sha>", and
# nothing when the remote has neither.
#
# The full refspec on both sides, because a bare name matches a tag as well as
# a branch and which one wins is otherwise down to the order the remote lists
# them. A branch wins where both exist: it is the one somebody meant to track.
# Usage: _extern_remote_ref <url> <ref> -> prints "heads <sha>" or "tags <sha>"; returns 1 when the remote has neither
#[pub(super)]
_extern_remote_ref() {
    local url="$1" ref="$2" line sha
    [ -n "$ref" ] || return 1

    # Gathered first, then walked from a here-document. The loop cannot go on
    # the right of a pipe: it `return`s from this function on a match, and in a
    # subshell that returns from the subshell instead, so the function would
    # carry on past the answer it had already found.
    local heads
    heads="$(git ls-remote -- "$url" "refs/heads/${ref}" 2>/dev/null)"
    while IFS= read -r line; do
        case "$line" in *"refs/heads/${ref}") ;; *) continue ;; esac
        sha="${line%%[[:space:]]*}"
        [ -n "$sha" ] && { printf 'heads %s' "$sha"; return 0; }
    done <<EOF
$heads
EOF

    # `^{}` is the commit an annotated tag points at, and it is the one to
    # build from; the bare line is the tag object itself.
    #
    # Asked for with a trailing `*`, because the exact pattern does not return
    # the peeled line at all. `git ls-remote <url> refs/tags/0.1.0` gives one
    # row and it is the tag object; the `^{}` row only appears under a glob.
    # So this read the tag object every time, the `peeled` branch below never
    # ran, and a lockfile pinning an annotated tag recorded a sha that is not
    # a commit and can never equal any checkout's `HEAD`.
    #
    # Two exact patterns rather than a glob, so nothing but those two rows
    # can come back and the `case` below has nothing to filter out. A glob
    # would also return `0.1.0-rc1`, which is a door with no reason to open.
    # Gathered first for the same reason as the heads loop above, and with one
    # more: the body sets `peeled` and `plain` and the code after this reads
    # them, so on the right of a pipe both would be set in a subshell and read
    # back empty here.
    local peeled="" plain="" tags
    tags="$(git ls-remote -- "$url" "refs/tags/${ref}" "refs/tags/${ref}^{}" 2>/dev/null)"
    while IFS= read -r line; do
        sha="${line%%[[:space:]]*}"
        case "$line" in
            *"refs/tags/${ref}^{}") peeled="$sha" ;;
            *"refs/tags/${ref}")    plain="$sha"  ;;
        esac
    done <<EOF
$tags
EOF
    [ -n "$peeled" ] && { printf 'tags %s' "$peeled"; return 0; }
    [ -n "$plain" ]  && { printf 'tags %s' "$plain";  return 0; }
    return 1
}

# Where a branch resolution is remembered.
# Usage: _extern_resolution_path <url> <ref> -> prints the file it is kept in
#[pub(super)]
_extern_resolution_path() {
    printf '%s/branch-%s' "$(_extern_cache_root)" "$(_extern_key "${1}@${2}")"
}

_extern_read_resolution() {
    local f="$1" ts sha
    [ -r "$f" ] || return 1
    { IFS= read -r ts; IFS= read -r sha; } < "$f" || return 1
    [ -n "$sha" ] || return 1
    printf '%s %s' "${ts:-0}" "$sha"
}

# The remembered resolution, if it is younger than the window.
# Usage: _extern_fresh_resolution <file> -> prints the sha; returns 1 when there is none that young
#[pub(super)]
_extern_fresh_resolution() {
    local out ts sha now
    out="$(_extern_read_resolution "$1")" || return 1
    ts="${out%% *}"; sha="${out#* }"
    case "$ts" in ''|*[!0-9]*) return 1 ;; esac
    now="$(date -u +%s 2>/dev/null)" || return 1
    [ "$(( now - ts ))" -le "$EXTERN_BRANCH_TTL" ] || return 1
    printf '%s' "$sha"
}

# The remembered resolution whatever its age, for when the remote cannot be
# asked at all.
# Usage: _extern_any_resolution <file> -> prints the sha; returns 1 when there is none
#[pub(super)]
_extern_any_resolution() {
    local out; out="$(_extern_read_resolution "$1")" || return 1
    printf '%s' "${out#* }"
}

# Usage: _extern_remember_resolution <file> <sha> -> returns 0, written or not
#[pub(super)]
_extern_remember_resolution() {
    local f="$1" sha="$2"
    fs_mkdir "${f%/*}" 2>/dev/null || return 0
    printf '%s\n%s\n' "$(date -u +%s 2>/dev/null || printf 0)" "$sha" > "$f" 2>/dev/null || true
    return 0
}
