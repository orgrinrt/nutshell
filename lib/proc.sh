#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/proc.sh - A command run for at most so long, or apart from its caller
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
# And for a program the caller does not wait for at all: a refresh, a server, a
# job that outlives the script that started it.
#
# Usage:
#   use proc
#
#   proc_bounded 20 git ls-remote -- "$url" || rc=$?   # 124 where it was stopped
#   pid="$(proc_apart "$log" ./refresh --all)"         # goes on when the script ends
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

#[pub]
# Start a program apart from its caller, and go on at once: it is still there when
# the caller ends, or the terminal does. It has a session of its own where the
# machine has `setsid` or `perl` to give it one, and where it has neither it is one
# that does not heed a hang-up, in the caller's session. Nothing it holds keeps the
# caller's reader waiting: its standard input is empty, what it says is added to the
# file, and of the other descriptors the caller has open it gets none, so a lock
# held by one is not held on by it.
#
# The directory and the environment are the caller's. It does not heed an
# interrupt or a quit from the keyboard, as nothing started in the background by a
# script does, and neither does what it starts; `kill` ends it. A shell sets no trap
# on a signal that was ignored when it started, so a script that is to clean up as it
# ends sets its own on `TERM`.
# It is a program and not a function, which no other process can run. One that is
# there and cannot be run, a script without its interpreter say, has a pid and the
# reason in the file.
# Usage: proc_apart "$log" ./refresh --all -> its pid; 1 where the file cannot be written or nothing started, 2 for no command or one that is no program, 127 where there is none of the name
proc_apart() {
    [ "$#" -gt 1 ] && [ -n "$1" ] && [ -n "$2" ] || { echo "[ERROR] proc_apart: a file for its output and a command are needed" >&2; return 2; }
    local log="$1" at pid way=nohup; shift
    at="$1"
    # The program of the name, whatever builtin or function the caller has of it.
    case "$1" in */*) ;; *) at="$(deps_path "$1")" || at="" ;; esac
    if [ -d "$at" ] || [ ! -x "$at" ]; then
        [ -e "$at" ] || type "$1" >/dev/null 2>&1 || { echo "[ERROR] proc_apart: no '$1' here" >&2; return 127; }
        echo "[ERROR] proc_apart: '$1' is no program, so no other process can run it" >&2; return 2
    fi
    shift; set -- "$at" "$@"
    ( : >> "$log" ) 2>/dev/null || { echo "[ERROR] proc_apart: ${log} cannot be written" >&2; return 1; }
    if deps_has setsid; then way=setsid
    elif deps_has perl; then way=perl; fi
    # The pid comes from the process itself, down a descriptor it closes before it
    # turns into the command: `$!` is the wrong one where `setsid` had to fork.
    pid="$(_proc_apart "$way" "$log" "$@" &)"
    [ -n "$pid" ] || { echo "[ERROR] proc_apart: '$1' did not start" >&2; return 1; }
    printf '%s\n' "$pid"
}

# _proc_apart <setsid|perl|nohup> <file> <command> [args...] -> turns into the
# command, its pid on stdout before it does
_proc_apart() {
    local way="$1" log="$2" fd; shift 2
    exec 3>&1 >> "$log" 2>&1 </dev/null
    for fd in /dev/fd/*; do
        fd="${fd##*/}"
        # A POSIX shell names one digit alone, and what it holds over that it closes
        # by itself; 255 is bash's own, closed so as well.
        case "$fd" in [0-3]|255|*[!0-9]*) continue ;; esac
        [ "${#fd}" -eq 1 ] || [ -n "${BASH_VERSION:-}" ] || continue  # any bash: reads all the digits
        eval "exec $fd>&-"
    done
    # What is ignored stays so in the command. A shell gives what it starts in the
    # background that, and the `exec` here would undo it.
    set -- -c 'trap "" INT QUIT; echo "$$" >&3; exec 3>&-; exec "$@"' sh "$@"
    case "$way" in
        setsid) exec "$(deps_path setsid)" sh "$@" ;;
        perl)   exec "$(deps_path perl)" -MPOSIX -e 'POSIX::setsid(); exec { $ARGV[0] } @ARGV' sh "$@" ;;
        *)      exec nohup sh "$@" ;;
    esac
}
