#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/extern/store.sh - the shared store of fetched dependencies
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Loaded by `lib/extern.sh`. Holds where a dependency is kept, the mirror each
# url and ref is fetched into, the checkout laid out per commit, and the lock
# that has one process do either while the others wait.

[ -n "${_NUTSHELL_EXTERN_STORE_SH:-}" ] && return 0
_NUTSHELL_EXTERN_STORE_SH=1

use xdg fs log validate inuse

# Where fetched dependencies live: one central, content-addressed store shared
# by every project on the machine, the same arrangement pnpm and yarn 2 settled
# on. Two projects on the same commit of the same dependency have one copy of
# it between them, and a project tree carries no dependency of its own.
#
# Under data rather than cache, deliberately. A cache is something a cleaner is
# entitled to delete at any moment; this is where the dependencies of every
# project on the machine actually live, and losing it offline breaks all of
# them at once. `NUTSHELL_STORE` overrides it.
# Usage: _extern_cache_root -> prints the directory every checkout and mirror is under
#[pub(super)]
_extern_cache_root() {
    if [ -n "${NUTSHELL_STORE:-}" ]; then
        printf '%s/externs' "${NUTSHELL_STORE%/}"
        return 0
    fi
    xdg_set_app_name nutshell
    printf '%s/externs' "$(xdg_app_data)"
}

# Usage: _extern_key <text> -> prints the name it is kept under
#[pub(super)]
_extern_key() { printf '%s' "$1" | cksum | tr -d ' '; }

# The readiness test for everything here. Both a mirror and a worktree are
# ready when git will answer a question about them, and neither is ready
# merely by existing.
# Usage: _extern_is_repo <dir> -> returns 0 when git answers for it
#[pub(super)]
_extern_is_repo() {
    git -C "$1" rev-parse --git-dir >/dev/null 2>&1
}

# _extern_guard <dir> <command...>
#
# Lay that directory out once, with one process doing it, and wait for whoever
# is already doing it rather than joining in.
#
# The cache is shared, so several processes resolving at once is the ordinary
# case rather than a corner: four of them on a cold cache had three fail with
# "could not fetch", because git was cloning into a directory another clone was
# already populating.
#
# Readiness is `_extern_is_repo`, never existence. Both defects this has had
# were the same mistake in different places: a waiter that returned as soon as
# the directory appeared handed back a path the winner was still writing into,
# and a guard that skipped the work because the directory existed left an
# interrupted fetch in place forever, since the empty directory it stopped for
# was exactly the thing that needed repairing.
#
# A partial directory is removed rather than left. Whatever is in it is the
# wreckage of a failed attempt, and keeping it only means the next call decides
# there is nothing to do.
#
# `mkdir` is the lock: one syscall, atomic on any filesystem worth the name,
# and no tool beyond the shell. The winner writes its pid inside, so a waiter
# can tell a working holder from a dead one and take over a corpse's lock at
# once instead of sitting out a clock. The age check stays as the fallback for
# a lock with no pid in it, since the alternative is a cache that stays wedged
# after one interrupted fetch.
# Not readonly. A caller, and the tests in particular, has to be able to say
# "do not wait eleven minutes for this one", and an assignment to a readonly
# fails silently enough that the first version of that test simply sat through
# the full wait.
_EXTERN_LOCK_STALE_MINUTES="${_EXTERN_LOCK_STALE_MINUTES:-10}"
_EXTERN_LOCK_WAIT_SECONDS="${_EXTERN_LOCK_WAIT_SECONDS:-660}"

_extern_guard() {
    local dir="$1"; shift
    local lock="${dir}.lock" waited=0

    # The parent, first. `mkdir "$lock"` is the lock, so it must not have a
    # second reason to fail: a missing parent directory failed it exactly the
    # way contention does, and the loop below then waited out the full eleven
    # minutes for a lock nobody was holding.
    mkdir -p "${lock%/*}" 2>/dev/null || true

    while ! mkdir "$lock" 2>/dev/null; do
        # Ready means ready, so a waiter never returns a half-written tree.
        _extern_is_repo "$dir" && return 0

        # A lock whose holder is dead. Taken over at once, because the process
        # that made it is gone and nothing else will clear it. `kill -0` asks
        # whether the pid is alive without signalling it; the cache is
        # per-user, so a permission refusal is not a concern here.
        local holder
        holder="$(cat "${lock}/pid" 2>/dev/null)"
        case "$holder" in ''|*[!0-9]*) holder="" ;; esac
        if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
            rm -rf "$lock"
            continue
        fi

        # A lock with no pid in it: brand new, mid-write, or left by hand.
        # Those age out on the clock instead.
        if [ -d "$lock" ] &&
           [ -z "$(find "$lock" -maxdepth 0 -mmin "-${_EXTERN_LOCK_STALE_MINUTES}" 2>/dev/null)" ]; then
            rm -rf "$lock"
            continue
        fi

        sleep 1
        waited=$((waited + 1))
        if [ "$waited" -ge "$_EXTERN_LOCK_WAIT_SECONDS" ]; then
            log_error "waited ${waited}s for another process to lay out ${dir}"
            log_error "if nothing else is running, remove ${lock}"
            return 1
        fi
    done

    # `$BASHPID`, not `$$`.
    #
    # This runs inside a command substitution: `init` calls `extern_resolve`
    # in `$( )`, which calls `extern_path`, which calls this. `$$` in a
    # subshell is the *parent's* pid, so the lock recorded a process that
    # outlives the one holding it. A subshell that died mid-clone left a lock
    # naming a pid that `kill -0` still says is alive, and the takeover branch
    # below never fired: the next process sat out the full wait instead.
    printf '%s' "$BASHPID" > "${lock}/pid" 2>/dev/null

    local rc=0
    if ! _extern_is_repo "$dir"; then
        # Wait for anybody reading it. `_extern_is_repo` asks git a question
        # that a worktree can only answer through its mirror, so a checkout
        # whose mirror went momentarily unreachable reads as not-a-repo with
        # every one of its files intact. Deleting that is deleting somebody's
        # dependency mid-read, and it is what produced a suite reporting a
        # couple of hundred failures in modules that were on disk throughout.
        #
        # Held first, then checked, so the gap between seeing it free and
        # taking it is closed rather than merely small.
        inuse_hold "$dir" 2>/dev/null || true
        if inuse_held_by_other "$dir" 2>/dev/null; then
            if ! inuse_wait "$dir" "$_EXTERN_LOCK_WAIT_SECONDS" 2>/dev/null; then
                log_warn "${dir} is being read by another process; not touching it"
                inuse_release "$dir" 2>/dev/null || true
                rm -rf "$lock"
                return 1
            fi
        fi

        # Anything still here is the wreckage of an attempt that did not
        # finish, and git will not clone into a directory that is not empty.
        [ -e "$dir" ] && rm -rf "$dir"

        "$@" || rc=$?

        # The command reporting success is not the same as the directory being
        # usable, and the difference is what a later call would inherit.
        if [ "$rc" -eq 0 ] && ! _extern_is_repo "$dir"; then
            rc=1
            [ -e "$dir" ] && rm -rf "$dir"
        fi
    fi
    inuse_release "$dir" 2>/dev/null || true
    # Not rmdir: the lock holds the pid file now, and rmdir on a non-empty
    # directory fails silently here, which would leave every later caller
    # waiting on a lock whose holder finished long ago.
    rm -rf "$lock"
    return "$rc"
}

# One clone per url and ref, shared between projects, because fetching the same
# repository once per project that names it is the cost the shared cache exists
# to avoid.
#
# Nothing reads code out of it. What a project gets back from `extern_path` is a
# separate checkout keyed by the resolved commit, so the mirror is free to move
# and no two projects are ever looking at one working tree.
#
# That separation is the whole point. With one shared checkout per url and ref,
# two projects locked to different commits took turns checking it out under each
# other: each got the commit it asked for at the moment it asked, and then read
# files from a directory the other had since moved.
# Usage: _extern_mirror <name> <url> <ref> -> prints the mirror, fetching it once if needed
#[pub(super)]
_extern_mirror() {
    local name="$1" url="$2" ref="$3" dir
    dir="$(_extern_cache_root)/mirror-$(_extern_key "${url}@${ref}")"
    _extern_is_repo "$dir" && { printf '%s' "$dir"; return 0; }

    # validate rather than deps: deps tracks the unix text tools and their
    # variants, and git is not one of those.
    require_command git "fetching an external library needs git" || return 1
    fs_mkdir "${dir%/*}" || return 1

    _extern_guard "$dir" _extern_fetch "$name" "$url" "$ref" "$dir" || return 1
    printf '%s' "$dir"
}

# _extern_fetch <name> <url> <ref> <dir>
_extern_fetch() {
    local name="$1" url="$2" ref="$3" dir="$4"

    # To stderr: the caller's stdout is its return value, and a progress line
    # captured by command substitution becomes part of the path.
    log_info "fetching ${name} from ${url} (${ref})" >&2
    if ! git clone --quiet --depth 1 ${ref:+--branch "$ref"} -- "$url" "$dir" 2>/dev/null; then
        # A ref that is a sha rather than a branch cannot be cloned shallowly
        # by name, so fall back rather than reporting the repository missing.
        rm -rf "$dir"
        git clone --quiet -- "$url" "$dir" 2>/dev/null || {
            log_error "could not fetch ${name} from ${url}"
            rm -rf "$dir"
            return 1
        }
        # `checkout` takes no `--end-of-options` before a ref, so the ref is
        # read by `rev-parse`, which does, and the commit it names is what is
        # checked out: a hash never begins with `-`.
        local c
        c="$(git -C "$dir" rev-parse --verify --quiet --end-of-options "${ref}^{commit}" 2>/dev/null)" \
            || c="$(git -C "$dir" rev-parse --verify --quiet --end-of-options "origin/${ref}^{commit}" 2>/dev/null)" \
            || c=""
        [ -n "$c" ] && git -C "$dir" checkout --quiet --detach "$c" 2>/dev/null || {
            log_error "${name} has no ref '${ref}'"
            rm -rf "$dir"
            return 1
        }
    fi
}

# The working checkout of one commit, laid out if it is not there, in
# `_EXTERN_DIR`. A variable rather than output, because the hold below lasts
# for the life of the shell that took it and a command substitution would take
# it in a subshell that is gone on return.
# Usage: _extern_checkout <name> <mirror> <url> <commit> -> `_EXTERN_DIR`, the checkout; returns 1 when it cannot be laid out
#[pub(super)]
_extern_checkout() {
    local name="$1" mirror="$2" url="$3" commit="$4" dir
    dir="$(_extern_cache_root)/$(_extern_key "${url}@${commit}")"
    # Whether it is a working checkout, not whether the path exists. A worktree
    # whose mirror has been deleted is still a directory, and returning it
    # handed the caller a path that git refuses to answer any question about,
    # permanently, with nothing to do about it but find the cache by hand.
    if ! _extern_is_repo "$dir"; then
        [ -e "$dir" ] && git -C "$mirror" worktree prune 2>/dev/null
        _extern_guard "$dir" _extern_lay_out "$name" "$mirror" "$url" "$commit" "$dir" || return 1
    fi

    # Marked for as long as this process lives, so an update elsewhere waits
    # rather than rewriting a tree being read. The EXIT trap releases it; no
    # caller has to remember.
    inuse_hold_session "$dir" 2>/dev/null || true
    _EXTERN_DIR="$dir"
}

# _extern_lay_out <name> <mirror> <url> <commit> <dir>
_extern_lay_out() {
    local name="$1" mirror="$2" url="$3" commit="$4" dir="$5"

    # A shallow clone of a branch does not contain an older commit on it, and
    # taking an older commit is the ordinary case for a lockfile.
    git -C "$mirror" fetch --quiet -- origin "$commit" 2>/dev/null
    if ! git -C "$mirror" cat-file -e --end-of-options "${commit}^{commit}" 2>/dev/null; then
        log_error "${name} is locked to ${commit}, which ${url} does not have"
        log_error "delete its entry in nut.lock to take the newest commit instead"
        return 1
    fi
    fs_mkdir "${dir%/*}" || return 1

    # A worktree, not a second clone. Cloning the mirror was the obvious shape
    # and it does not work: a commit fetched by hash is reachable from no ref,
    # so a clone leaves it behind and the checkout fails on the exact commit
    # the lockfile asked for. A worktree reads the mirror's object store, where
    # it is.
    local said
    said="$(git -C "$mirror" worktree add --quiet --detach -- "$dir" "$commit" 2>&1)" || {
        log_error "could not lay ${name} out at ${commit}"
        # What git said, because without it every cause reads the same and the
        # message names none of them. A directory already there, a mirror with
        # no such commit, a full disk and a permission refusal all arrived as
        # the line above and nothing else, and the first of those had to be
        # found by running this command by hand.
        [ -n "$said" ] && log_error "git said: ${said}"
        git -C "$mirror" worktree prune 2>/dev/null
        return 1
    }
}

# Bring a mirror up to date with its ref. Best effort: a machine with no
# network still has whatever it cloned, and a stale answer beats no answer for
# a tool whose whole point is working on a machine that is broken.
_extern_refresh() {
    local mirror="$1" ref="$2"
    [ -n "$ref" ] || return 0
    # `--depth 1` because the mirror is only ever read at one commit, and the
    # clone that made it was shallow too.
    git -C "$mirror" fetch --quiet --depth 1 -- origin "$ref" 2>/dev/null || return 0
    return 0
}

# What a ref points at in a mirror. FETCH_HEAD first, since that is what the
# refresh just wrote; then the remote branch; then HEAD, which is the answer
# for a mirror that was cloned at a sha.
# Usage: _extern_ref_commit <mirror> <ref> -> prints the commit; returns 1 when the mirror has none
#[pub(super)]
_extern_ref_commit() {
    local mirror="$1" ref="$2" c
    for c in FETCH_HEAD "origin/${ref}" "$ref" HEAD; do
        { [ -n "$ref" ] || [ "$c" = "HEAD" ]; } || continue
        if git -C "$mirror" rev-parse --verify --quiet --end-of-options "${c}^{commit}" >/dev/null 2>&1; then
            git -C "$mirror" rev-parse --verify --end-of-options "${c}^{commit}" 2>/dev/null && return 0
        fi
    done
    return 1
}
