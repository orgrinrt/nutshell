#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/extern.sh - Libraries from elsewhere
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Layer 1: uses toml, string, fs, log, map and git. The store the checkouts live
# in is `extern/store.sh`, and what a ref means `extern/refs.sh`.
#
# A dependency is declared in `nut.toml`, not in the script that wants it:
#
#   [deps.shebang]
#   git = "https://github.com/orgrinrt/the-whole-shebang.git"
#   ref = "main"
#
# and a module inside it is reached by namespacing the use:
#
#   use shebang::diagnostics/findings
#
# Declared in the manifest rather than inline because a script that fetches its
# own dependencies decides for the whole project where code comes from, and
# does it somewhere nobody looks. One file answers "what does this project pull
# in", which is the question an auditor asks and the one a lockfile exists for.
#
# The bare form stays nutshell's own. nutshell is the default namespace, and
# prefixing the common path to disambiguate the rare one is friction on every
# line to help a few.
#
# Resolution is cached globally, keyed by url and ref, so several projects
# naming the same ref share one clone and the second project pays nothing. The
# same arrangement mockspace uses for engines, for the same reason.
#
# Usage:
#   use extern
#
#   extern_path shebang            # the checkout, fetching if needed
#   extern_resolve shebang/diagnostics/findings
# =============================================================================

# A guard of its own rather than `nut_once`, which reads `BASH_SOURCE` and uses
# `printf -v`. A file on the floor cannot ask a bash-only function whether it
# has been loaded: under a POSIX shell `nut_once` is not found, the `|| return
# 0` returns from the whole file, and the module then defines nothing while
# reporting success.
[ -n "${_NUTSHELL_EXTERN_SH:-}" ] && return 0
_NUTSHELL_EXTERN_SH=1

use toml string fs log super::extern::store super::extern::refs

# _extern_manifest
#
# The nearest `nut.toml`, from the script's own directory first and the working
# directory second.
#
# A script's dependencies belong to the script, the way a crate's belong to its
# Cargo.toml. Resolving from the working directory alone means a script run
# against some other repository cannot find its own manifest, and instead finds
# that repository's, or nothing. The interpreter knows where the script lives,
# so the unit that declares the `use` is the unit that answers for it.
#
# The working directory stays as the fallback, because a scratch script inside
# the project you are working in has no unit of its own and the project's
# manifest is the right answer for it.
_extern_manifest() {
    local start dir
    # The file that wrote the `use`, first. NUTSHELL_SCRIPT_DIR is unset on
    # purpose (a process that sources init would inherit an ancestor's), which
    # left only PWD: so a tool installed on PATH and run from anywhere else
    # could not find its own nut.toml, and every `use dep::x` in it failed.
    #
    # _NUT_ASKING_FROM is set per call by `use`, from BASH_SOURCE, so it says
    # which unit is asking rather than which process was started. Same
    # anchoring `super::` uses, for the same reason.
    for start in "${_NUT_ASKING_FROM:-}" "${NUTSHELL_SCRIPT_DIR:-}" "${PWD}"; do
        [ -z "$start" ] && continue
        dir="$start"
        while [ "$dir" != "/" ] && [ -n "$dir" ]; do
            [ -f "$dir/nut.toml" ] && { printf '%s' "$dir/nut.toml"; return 0; }
            dir="$(dirname "$dir")"
        done
    done
    return 1
}

#[pub]
# The `nut.toml` a `use <dep>::<module>` reads: the nearest one from the asking
# file's directory up, else from the running script's, else from the working
# directory. Given a directory, the one a file in that directory gets.
# Usage: extern_manifest [<directory>] -> prints the path, returns 1 when there is none
extern_manifest() {
    local _NUT_ASKING_FROM="${1:-${_NUT_ASKING_FROM:-}}" found
    found="$(_extern_manifest)" || return 1
    printf '%s\n' "$found"
}

# -----------------------------------------------------------------------------
# The lockfile
# -----------------------------------------------------------------------------
#
# `nut.lock` sits beside `nut.toml` and records the commit each dependency
# resolved to. `ref = "main"` names a branch, and a branch is a moving target:
# without this, two checkouts of the same project on the same day can be
# running different code, and neither can say so.
#
# It is written on first resolution and obeyed from then on. Moving to a newer
# commit is deliberate: delete the entry, or the file.
#
# Commit it. A lockfile in .gitignore records nothing anybody else can read.

_extern_lock_path() {
    local manifest
    manifest="$(_extern_manifest)" || return 1
    printf '%s/nut.lock' "${manifest%/*}"
}

#[pub]
# Usage: extern_locked shebang -> prints the pinned commit, or nothing
extern_locked() {
    local name="$1" lock
    lock="$(_extern_lock_path)" || return 1
    [ -f "$lock" ] || return 1
    toml_get "$lock" "deps.${name}.commit" 2>/dev/null
}

#[pub]
# Usage: extern_lock_write shebang <commit>
#
# Rewrites the whole file rather than editing one entry in place. It is
# generated, it is small, and a rewrite cannot corrupt a neighbouring entry the
# way a targeted edit can.
extern_lock_write() {
    local name="$1" commit="$2" lock existing tmp _fsl _fsd _fsw
    lock="$(_extern_lock_path)" || return 1
    # One that is there is written through a draft, which keeps its mode and a link
    # to it. A new one goes where a link leads as well.
    if [ -e "$lock" ]; then
        fs_draft "$lock" || return 1
    else
        fs_follow "$lock" || return 1
        _fsd="${_fsl}.tmp.$$" _fsw=""
    fi
    lock="$_fsl" tmp="$_fsd"
    {
        printf '# nut.lock - what each dependency resolved to. Generated; commit it.\n'
        printf '#\n'
        printf '# A commit or a tag in nut.toml is a pin, and this holds the checkout\n'
        printf '# there. A branch is a pin on that branch, meaning its head, and this\n'
        printf '# records what the head was and is rewritten whenever it moves.\n'

        # Every other entry, carried across unchanged.
        if [ -f "$lock" ]; then
            local other others
            others="$(toml_subsections "$lock" deps 2>/dev/null)"
            while IFS= read -r other; do
                { [ -z "$other" ] || [ "$other" = "$name" ]; } && continue
                existing="$(toml_get "$lock" "deps.${other}.commit" 2>/dev/null)" || continue
                printf '\n[deps.%s]\ncommit = "%s"\n' "$other" "$existing"
            done <<EOF
$others
EOF
        fi

        printf '\n[deps.%s]\ncommit = "%s"\n' "$name" "$commit"
    } >| "$tmp" || { rm -f "$tmp"; return 1; }

    fs_draft_put
}

#[pub]
# What the manifest declares for a dependency. A failure names the manifest that
# was read and the reader that read it, since both are found rather than given,
# and what the reader itself said stands on stderr above that.
# Usage: extern_declared shebang -> prints "<url> <ref>", or fails
extern_declared() {
    local name="$1" manifest url ref rc=0 reader
    manifest="$(_extern_manifest)" || {
        log_error "no nut.toml above ${_NUT_ASKING_FROM:+${_NUT_ASKING_FROM}, }${NUTSHELL_SCRIPT_DIR:+${NUTSHELL_SCRIPT_DIR}, }${PWD}"
        return 1
    }

    url="$(toml_get "$manifest" "deps.${name}.git")" || rc=$?
    if [ "$rc" -eq 2 ]; then
        log_error "${manifest} is not TOML, so what it declares for '${name}' is not known"
        return 1
    elif [ "$rc" -ne 0 ] && [ ! -r "$manifest" ]; then
        log_error "${manifest} cannot be read, so what it declares for '${name}' is not known"
        return 1
    elif [ "$rc" -ne 0 ]; then
        # The reader said its own words on the read above.
        use toml::reader
        reader="$(toml_reader "$manifest" 2>/dev/null)" || reader="no reader"
        case "$reader" in *' '*) reader="${reader%% *} at ${reader#* }" ;; esac
        log_error "${manifest} declares no dependency named '${name}', read by ${reader}"
        return 1
    fi
    # A ref left out is the default branch, and a read of one says nothing.
    ref="$(toml_get "$manifest" "deps.${name}.ref")" || ref=""
    _extern_words_ok "$url" "$ref" " of '${name}' in ${manifest}" || return 1
    printf '%s %s' "$url" "${ref:-HEAD}"
}

# _extern_words_ok <url> <ref> [<whose>] -> 0 when git can be given both; the
# one it would read as an option is refused by name, before git is asked anything
_extern_words_ok() {
    use git || return 1
    git_word_ok "the url${3:-}" "$1" && git_word_ok "the ref${3:-}" "$2"
}

# Resolved paths, by name, for the life of this process.
#
# Every `use <dep>::<module>` resolves the dependency again: the manifest is
# re-read, the lockfile re-read, the mirror and the worktree each asked whether
# git will answer for them. None of that can change while a script runs, and a
# program taking five modules out of one library paid it five times -- about
# four hundred milliseconds before anything of its own happened.
# What has been resolved this process.
#
# It reads as a working memo and has never been one: everything that writes to
# it is reached through a command substitution, so the assignment happens in a
# subshell and is gone when that returns. The per-process property callers
# actually get comes from `init`'s loaded-module table short-circuiting the
# `use` before this is reached.
#
# Left in place rather than deleted, because `extern_forget` is a public door
# onto it and removing that is a change for consumers. Marked so the next
# person to optimise this path does not find it and believe it.
# A `map` rather than an associative array, which is bash's. It holds one
# resolved directory per dependency name, so a `use` of a module from a unit
# already resolved costs a lookup rather than the whole walk again.
use map
map_new _EXTERN_RESOLVED

#[pub]
# Forget what has been resolved. For a caller that has changed a lockfile and
# wants the next lookup to see it, and for tests.
# Usage: extern_forget [name]
extern_forget() {
    if [ -n "${1:-}" ]; then map_del _EXTERN_RESOLVED "$1"; else map_clear _EXTERN_RESOLVED; fi
}

#[pub]
# Usage: extern_path shebang -> prints the checkout, fetching it once if needed
extern_path() {
    local name="$1" spec url ref mirror commit dir out

    local _er=""
    map_read _er _EXTERN_RESOLVED "$name"
    if [ -n "$_er" ]; then
        # Still checked, because a cached path whose checkout has been removed
        # is worse than no cache: the caller gets a directory git will not
        # answer for and no explanation.
        if _extern_is_repo "$_er"; then
            printf '%s' "$_er"
            return 0
        fi
        map_del _EXTERN_RESOLVED "$name"
    fi
    spec="$(extern_declared "$name")" || return 1
    url="${spec%% *}"
    ref="${spec##* }"

    mirror="$(_extern_mirror "$name" "$url" "$ref")" || return 1

    # What the ref means decides whether the lock has anything to say. A branch
    # is the remote's head of that branch now, so a recorded commit is a note
    # about the past rather than a pin, and the lock is written rather than
    # read. A tag or a revision names one commit, so the lock is the answer.
    local kind="" resolved=""
    if out="$(extern_resolve_ref "$url" "$ref")"; then
        kind="${out%% *}"; resolved="${out#* }"
    fi

    if [ "$kind" = "moving" ]; then
        commit="$resolved"
        extern_lock_write "$name" "$commit"
    else
        commit="$(extern_locked "$name")" || commit=""
        if [ -z "$commit" ]; then
            commit="${resolved:-$(_extern_ref_commit "$mirror" "$ref")}" || return 1
            [ -n "$commit" ] || return 1
            extern_lock_write "$name" "$commit"
        fi
    fi

    _extern_checkout "$name" "$mirror" "$url" "$commit" || return 1
    dir="$_EXTERN_DIR"
    map_set _EXTERN_RESOLVED "$name" "$dir"
    printf '%s' "$dir"
}

#[pub]
# The checkout of a repository by url, with no manifest and no lockfile: what
# a listing or a look at somebody else's library wants. A branch or HEAD is the
# remote's head now, a tag or a revision the one commit; nothing is recorded.
# Usage: extern_path_url <url> [<ref>] -> prints the checkout, fetching it once
extern_path_url() {
    local url="$1" ref="${2:-HEAD}" name mirror commit out kind="" resolved=""
    _extern_words_ok "$url" "$ref" || return 1
    name="${url##*/}"; name="${name%.git}"
    [ -n "$name" ] || name="library"

    mirror="$(_extern_mirror "$name" "$url" "$ref")" || return 1
    if out="$(extern_resolve_ref "$url" "$ref")"; then
        kind="${out%% *}"; resolved="${out#* }"
    fi
    commit="${resolved:-$(_extern_ref_commit "$mirror" "$ref")}"
    [ -n "$commit" ] || { log_error "${url} has no ref '${ref}'"; return 1; }

    _extern_checkout "$name" "$mirror" "$url" "$commit" || return 1
    printf '%s' "$_EXTERN_DIR"
}

#[pub]
# What a declared ref resolves to right now, and whether it can move.
#
# Prints "moving <sha>" for a branch and "fixed <sha>" for a tag or a
# revision. A branch is asked of the remote, at most once an hour. Offline, the
# last answer is used and said out loud: a revision that was the head an hour
# ago is very probably still in the cache, and running from it beats refusing
# to run on a machine somebody is in the middle of fixing.
# Where a fixed ref and the lockfile disagree, the lockfile wins and the
# checkout goes to the commit it names. That is what a lockfile is for and it is
# right when an upstream tag has moved under a project that already resolved it.
# It also means a hand-edited or damaged lock silently redirects a tag pin:
# nothing checks that the locked commit is reachable from the ref, and deleting
# the entry is how you ask for the ref to be resolved again.
# Usage: extern_resolve_ref <url> <ref> -> prints "moving <sha>" or "fixed <sha>"
extern_resolve_ref() {
    local url="$1" ref="$2" out kind sha f
    _extern_words_ok "$url" "$ref" || return 1

    # A revision is itself, and asking a remote about it tells nobody anything.
    # Forty hex digits and nothing else. There is no `=~` here, so the length
    # is checked and then the content.
    _is_sha=0
    if [ "${#ref}" -eq 40 ]; then
        case "$ref" in *[!0-9a-fA-F]*) ;; *) _is_sha=1 ;; esac
    fi
    if [ "$_is_sha" -eq 1 ]; then
        printf 'fixed %s' "$ref"
        return 0
    fi

    f="$(_extern_resolution_path "$url" "$ref")"
    if sha="$(_extern_fresh_resolution "$f")"; then
        printf 'moving %s' "$sha"
        return 0
    fi

    if out="$(_extern_remote_ref "$url" "$ref")"; then
        kind="${out%% *}"; sha="${out#* }"
        if [ "$kind" = "heads" ]; then
            _extern_remember_resolution "$f" "$sha"
            printf 'moving %s' "$sha"
        else
            printf 'fixed %s' "$sha"
        fi
        return 0
    fi

    if sha="$(_extern_any_resolution "$f")"; then
        log_warn "could not ask ${url} about ${ref}; using the revision it named before" >&2
        printf 'moving %s' "$sha"
        return 0
    fi
    return 1
}

#[pub]
# Usage: extern_resolve shebang::diagnostics/findings -> prints the file path
#
# The path a namespaced `use` resolves to. Kept separate from loading so the
# resolution can be asked about, tested and reported on without sourcing
# anything, which is what an analyser needs.
extern_resolve() {
    local spec="$1" name rest root candidate
    name="${spec%%::*}"
    rest="${spec#*::}"
    [ "$name" = "$spec" ] && return 1

    # `::` separates modules the whole way down. A `/` is refused rather than
    # handed to the filesystem, which is what made it work by accident.
    _has_slash=0; case "$rest" in */*) _has_slash=1 ;; esac
    if [ "$_has_slash" -eq 1 ]; then
        _spec_fixed=""
        str_replace "$spec" "/" "::" _spec_fixed
        log_error "'${spec}' separates modules with '/'; use '::': ${_spec_fixed}"
        return 1
    fi
    local declared="${spec#*::}"
    str_replace "$rest" "::" "/" rest

    root="$(extern_path "$name")" || return 1

    # A library that declares its modules is answered from the declaration and
    # from nowhere else. Falling back to a search would put the guessing back
    # underneath the declaration, where a wrong entry resolves anyway and
    # nothing says so.
    if [ -r "${root}/lib.nut" ]; then
        local from_nut
        if from_nut="$(_lib_nut_lookup "$root" "$declared" public)"; then
            [ -f "$from_nut" ] && { printf '%s' "$from_nut"; return 0; }
            log_error "${name}'s lib.nut declares '${declared}' at ${from_nut#$root/}, which is not there"
            return 1
        fi
        log_error "'${declared}' is not among the modules ${name} declares"
        return 1
    fi

    # Two shapes, tried in order: a library laid out as `libs/<group>/<mod>.sh`,
    # and a flat `lib/<mod>.sh` like nutshell's own. Nothing else is guessed at,
    # because a resolver that searches widely finds the wrong file eventually.
    for candidate in "${root}/libs/${rest}.sh" "${root}/lib/${rest}.sh" "${root}/${rest}.sh"; do
        [ -f "$candidate" ] && { printf '%s' "$candidate"; return 0; }
    done

    log_error "${name} has no module '${rest}'"
    return 1
}
