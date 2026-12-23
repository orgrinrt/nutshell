#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/proc.sh - A command run for at most so long
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# For a command that may never end by itself: a connection nobody answers, a
# program that waits for something that is not coming. It gets a number of
# seconds, and when they are up it is stopped with whatever it started, so a
# caller reading its output through a pipe is not left waiting on a child of it.
#
# `timeout` does it where `deps` finds the one of coreutils. Where there is none,
# on macOS among others, and for a function of the caller's, which no program can
# run, `lib/shell.sh` does it with a run in the background and a timer. Both give
# the same status. They differ at the edges:
#   - `timeout` ends the process group the command runs in, so what started a
#     group of its own, another `timeout` say, is left. The timer ends every
#     process the command started that `ps` still shows under it, and without a
#     `ps` the command alone. A caller that must not wait on such a one reads
#     from a file and not through a pipe.
#   - a command that opens the terminal itself is stopped there under `timeout`,
#     until the limit, so one that asks a person something is not for this.
#
# Usage:
#   use proc
#
#   proc_bounded 20 git ls-remote -- "$url" || rc=$?   # 124 where it was stopped
# =============================================================================

[ -n "${_NUTSHELL_PROC_SH:-}" ] && return 0
_NUTSHELL_PROC_SH=1

use deps shell

_PROC_NL='
'

#[pub]
# Run a command for at most so many whole seconds. It is asked to stop then, and
# killed a second later if it is still there. Its standard input is empty, its
# output goes where the caller's goes, and an interrupt ends the caller at once
# and the command by its limit at the latest. `$!` is another one after it.
# Usage: proc_bounded 20 curl "$url" -> the command's status; 124 where it was stopped, 2 for a limit that is no whole number over 0
proc_bounded() {
    case "${1:-}" in
        ''|0*|*[!0-9]*) echo "[ERROR] proc_bounded: '${1:-}' is no whole number of seconds over 0" >&2; return 2 ;;
    esac
    [ "$#" -gt 1 ] || { echo "[ERROR] proc_bounded: no command to run" >&2; return 2; }
    # `type` names a file by its path. A function's first line has none, and
    # what follows it is its body.
    local is; is="$(type "$2" 2>/dev/null)" || is=""
    case "${is%%"$_PROC_NL"*}" in
        */*) deps_has timeout && [ "$(deps_variant timeout)" = gnu ] && { _proc_timeout "$@"; return; } ;;
    esac
    _nut_bounded "$@"
}

# _proc_timeout <seconds> <command> [args...] -> as `proc_bounded`, by `timeout`
# In the background and waited for, as the floor runs a command: in front, an
# interrupt would be held back until the limit.
_proc_timeout() {
    local secs="$1" from to rc bin; shift
    bin="$(deps_path timeout)" || return 1
    from="${EPOCHSECONDS:-$(date +%s)}"
    # By its path and not `deps_run`, whose shell would stand between the two and
    # say on stderr what signal ended the command.
    "$bin" -k 1 "$secs" "$@" </dev/null &
    _nut_wait_for "$!"
    rc="$_nwf_rc"
    # 137 is its word for a command it had to kill, and for one that somebody
    # else did. The first had its time and a second more.
    if [ "$rc" = 137 ]; then
        to="${EPOCHSECONDS:-$(date +%s)}"
        [ "$(( to - from ))" -le "$secs" ] || rc=124
    fi
    return "$rc"
}
