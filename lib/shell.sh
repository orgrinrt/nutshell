#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/shell.sh - A bash the library can run on, found by what it can do
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Layer -2, and POSIX: it is read by the interpreter and by `init` before they
# know they are in a bash new enough to read anything else, so every line here
# parses under `sh`, under bash 3 and under bash 5 alike.
#
# The library's bash half needs associative arrays, `declare -g` and namerefs,
# which is bash 4.3 or newer. A script is started by whatever `env bash` gives,
# and that is often older: macOS ships 3.2 as `/bin/bash` and as `/bin/sh`. So
# where the running shell lacks those, a bash that has them is looked for and
# the run moves to it, and only where there is none does it stop, in one line.
#
# A candidate is asked for the features themselves, by running it on a probe
# that uses each one; its name and its version string are not taken on trust.
# The running shell is answered from its version alone, since only bash sets
# `BASH_VERSION`, bash's features follow its version, and the question is asked
# before every script, where a probe would be a fork each time.
#
# Where it looks, in order:
#   NUTSHELL_BASH        the bash a parent run found, or one a person names
#   every `bash` on PATH, not only the first
#   NUT_SHELL_PLACES     directories, separated by spaces; unset, the places a
#                        package manager puts one: Homebrew on both of its
#                        prefixes, MacPorts, Nix, pkgsrc, ~/.local/bin, then
#                        /usr/bin and /bin
# A candidate is given NUT_SHELL_PROBE_S seconds to answer, 5 where unset or
# not a whole number, and one that hangs is given up on.
#
# Usage:
#   nut_shell_full                 0 where the running shell is a bash the library can run on
#   nut_shell_ok /path/to/bash     0 where that binary is one
#   nut_shell_find                 0 with the path in `_nut_shell`, 1 where none is found
#   nut_shell_need                 the one line said where none is found
# =============================================================================

[ -n "${_NUTSHELL_SHELL_SH:-}" ] && return 0
_NUTSHELL_SHELL_SH=1

# What the library needs of bash, as the oldest version that has all of it.
NUT_SHELL_FLOOR="4.3"

# Each feature in one line, so a bash missing any of them fails the probe, and
# the answer is a word printed only once all of them have run: a candidate that
# exits 0 without running it, `true` or a script that prints and exits, never
# prints the word.
_NUT_SHELL_TOKEN="nutshell-bash-ok"
_NUT_SHELL_PROBE='declare -gA _p=([k]=v) || exit 1
_f() { local -n _r=_p; [[ ${_r[k]} == v ]]; }
_f && printf "%s" "nutshell-bash-ok"'

#[pub]
# Whether the running shell is a bash the library can run on.
# Usage: nut_shell_full -> 0 or 1
nut_shell_full() {
    case "${BASH_VERSION:-}" in
        ""|[0-3].*|4.[0-2]|4.[0-2].*) return 1 ;;
    esac
    return 0
}

#[pub]
# Whether a binary is a bash the library can run on, asked by running the probe.
# Usage: nut_shell_ok "/opt/homebrew/bin/bash" -> 0 or 1
nut_shell_ok() {
    [ -n "${1:-}" ] && [ -f "$1" ] && [ -x "$1" ] || return 1
    # The answer is the first line through a pipe, and the asking side ends
    # that line itself once the candidate has answered or been stopped, so the
    # read never waits on a child the candidate left holding the pipe. No
    # temporary file, so nothing here fails where none can be made, and no
    # tool beyond `sleep` and `kill` is run.
    _nso_out="$(_nut_shell_ask "$1" | { IFS= read -r _nso_l || :; printf '%s' "$_nso_l"; })" || :
    [ "$_nso_out" = "$_NUT_SHELL_TOKEN" ]
}

# The candidate run on the probe, its answer on standard output and then a
# newline, and a timer beside it that stops the candidate when the time is up.
# The timer counts whole seconds, one `sleep 1` at a time, so when it is
# stopped once the candidate has answered, what it leaves running ends within
# the second. A candidate still there a second after TERM is sent KILL, which
# it cannot take no notice of. A plain `sleep` takes whole seconds only, and
# macOS has no `timeout`. The timer is stopped before the newline is
# written: once the reader has its line, a write here may end this side on a
# closed pipe.
_nut_shell_ask() {
    "$1" -c "$_NUT_SHELL_PROBE" </dev/null 2>/dev/null &
    _nsa_p=$!
    case "${NUT_SHELL_PROBE_S:-}" in ""|*[!0-9]*) _nsa_n=5 ;; *) _nsa_n="$NUT_SHELL_PROBE_S" ;; esac
    (
        _nsa_i=0
        while [ "$_nsa_i" -lt "$_nsa_n" ]; do
            sleep 1
            _nsa_i=$((_nsa_i + 1))
        done
        kill "$_nsa_p" 2>/dev/null || exit 0
        sleep 1
        kill -s KILL "$_nsa_p" 2>/dev/null
    ) >/dev/null 2>&1 </dev/null &
    _nsa_w=$!
    wait "$_nsa_p" 2>/dev/null
    kill "$_nsa_w" 2>/dev/null
    wait "$_nsa_w" 2>/dev/null
    printf '\n' 2>/dev/null || :
    return 0
}

# The places looked in after PATH, one line of directories.
_nut_shell_places() {
    if [ -n "${NUT_SHELL_PLACES+x}" ]; then
        printf '%s' "$NUT_SHELL_PLACES"
        return 0
    fi
    printf '%s' "/opt/homebrew/bin /usr/local/bin /opt/local/bin /home/linuxbrew/.linuxbrew/bin \
${HOME:+$HOME/.nix-profile/bin} /run/current-system/sw/bin /nix/var/nix/profiles/default/bin \
/usr/pkg/bin ${HOME:+$HOME/.local/bin} /usr/bin /bin"
}

#[pub]
# A bash the library can run on, into `_nut_shell`; 1 where there is none.
# Usage: nut_shell_find && exec "$_nut_shell" "$0" "$@"
nut_shell_find() {
    _nut_shell=""
    _nsf_seen=" "
    if nut_shell_ok "${NUTSHELL_BASH:-}"; then _nut_shell="$NUTSHELL_BASH"; return 0; fi
    # PATH split on `:` and the places on blanks, with globbing off so a
    # directory holding a `*` is taken as written; both put back as they were.
    _nsf_ifs="${IFS-}" _nsf_ifs_set="${IFS+x}" _nsf_rc=1 _nsf_glob=""
    case "$-" in *f*) _nsf_glob=1 ;; esac
    set -f
    IFS=:
    for _nsf_d in ${PATH:-}; do
        _nut_shell_try "${_nsf_d:-.}/bash" && { _nsf_rc=0; break; }
    done
    unset IFS
    if [ "$_nsf_rc" = 1 ]; then
        for _nsf_d in $(_nut_shell_places); do
            _nut_shell_try "$_nsf_d/bash" && { _nsf_rc=0; break; }
        done
    fi
    if [ -n "$_nsf_ifs_set" ]; then IFS="$_nsf_ifs"; else unset IFS; fi
    [ -n "$_nsf_glob" ] || set +f
    return "$_nsf_rc"
}

# One candidate, each path once.
_nut_shell_try() {
    case "$_nsf_seen" in *" $1 "*) return 1 ;; esac
    _nsf_seen="$_nsf_seen$1 "
    nut_shell_ok "$1" || return 1
    _nut_shell="$1"
}

#[pub]
# The line said where no bash the library can run on is found.
# Usage: nut_shell_need >&2
nut_shell_need() {
    _nsn_this="not bash"
    [ -z "${BASH_VERSION:-}" ] || _nsn_this="bash $BASH_VERSION"  # any bash: names it
    _nsn_where="$(_nut_shell_places)"
    _nsn_where="${_nsn_where:+ or in $_nsn_where}"
    printf 'nutshell needs bash %s or newer and this is %s; none was found in NUTSHELL_BASH, on PATH%s: install one, or name it in NUTSHELL_BASH\n' \
        "$NUT_SHELL_FLOOR" "$_nsn_this" "$_nsn_where"
}

#[pub]
# Moves the running script to a bash the library can run on, where the running
# shell is not one, and returns where it already is. The bash it runs under is
# left exported in `NUTSHELL_BASH`, so a nutshell script started from it runs
# under the same one whatever PATH holds. Where none is found, or the one moved
# to is still not one, it says so in one line and exits 1.
# Usage: nut_shell_ensure "$0" "$@"
nut_shell_ensure() {
    if nut_shell_full; then
        unset _NUT_SHELL_MOVED
        [ -n "${NUTSHELL_BASH:-}" ] || NUTSHELL_BASH="${BASH:-}"
        export NUTSHELL_BASH
        return 0
    fi
    if [ -n "${_NUT_SHELL_MOVED:-}" ] || ! nut_shell_find; then
        nut_shell_need >&2
        exit 1
    fi
    NUTSHELL_BASH="$_nut_shell" _NUT_SHELL_MOVED=1
    export NUTSHELL_BASH _NUT_SHELL_MOVED
    exec "$_nut_shell" "$@"
}
