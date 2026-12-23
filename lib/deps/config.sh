#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/deps/config.sh - where the manifest is, and which tool a pin names
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Part of `deps`: finds the `nut.toml` of the unit that is running, and resolves
# a tool to a path, a pin in `[deps.paths]` first.

[ -n "${_NUTSHELL_DEPS_CONFIG_SH:-}" ] && return 0
_NUTSHELL_DEPS_CONFIG_SH=1

# What this part stands on.
use super::deps::state

# The manifest follows the unit that is running, and the entry point is only
# known once the interpreter has set it: a module loaded earlier than that sees
# the working directory's answer. So the answer is kept with what it was derived
# from, and looked for again when any of that changes.
#
# When the manifest turns out to be a different file, a tool whose answer was the
# old one's pin, or that the new one pins, is forgotten and looked for when next
# asked, so an entry in the script's own `[deps.paths]` takes effect whatever got
# to the tool first, one of the unit left behind goes with it, and a pin that
# names no file is said by the question that meets it. The modules that picked a
# tool pick again then. Where neither pins a tool that was asked for, every
# answer stands and so does every pick; only a miss is looked for again.
# Usage: _deps_sync_config -> `_DEPS_CONFIG`, the manifest that applies
#[pub(super)]
_deps_sync_config() {
    local IFS="$_DEPS_WS"
    local old="$_DEPS_CONFIG" changed="" t rc
    _DEPS_CONFIG_KEY="${_NUT_ASKING_FROM:-}|${NUTSHELL_SCRIPT_DIR:-}|${PWD}"
    _DEPS_CONFIG=""; _deps_find_config && _DEPS_CONFIG="$_DEPS_FOUND_CONFIG"
    [ "$_DEPS_CONFIG" != "$old" ] || return 0
    _DEPS_TXT_OF="" _DEPS_PIN_CLEAN=""
    for t in $_TOOLS_AVAILABLE $_TOOLS_ABSENT; do
        case " $_DEPS_PINNED " in
            *" $t "*) ;;
            *)  [ -n "$_DEPS_CONFIG" ] || continue
                _deps_may_pin "$_DEPS_CONFIG" "$t" || continue
                # A manifest that is not TOML forgets no tool, so no later question
                # says it. A pin that is refused does, and its question says that.
                _deps_pin_verify "$_DEPS_CONFIG"
                rc=0; _deps_pin "$_DEPS_CONFIG" "$t" 2>/dev/null || rc=$?
                [ "$rc" -eq 1 ] && continue ;;
        esac
        _deps_unlearn "$t"
        changed=1
    done
    for t in $_TOOLS_ABSENT; do _deps_unlearn "$t"; done
    [ -n "$changed" ] || return 0
    _deps_drop_caps
    _deps_reset_modules
}

# Find nut.toml, walking up from the unit that is running, the way `extern`
# finds a script's manifest: the asking file, the entry point, then the working
# directory, each searched upward. A script's tool paths belong to the script,
# so one run against another repository still reads its own `[deps.paths]`.
# Nutshell's own manifest is the last resort.
#
# Into a variable rather than printed: the capture around it was a fork on the
# first tool question of every process.
# Usage: _deps_find_config -> `_DEPS_FOUND_CONFIG`, the nut.toml that applies, rc 1 when there is none
#[pub(super)]
_deps_find_config() {
    local start dir
    _DEPS_FOUND_CONFIG=""
    for start in "${_NUT_ASKING_FROM:-}" "${NUTSHELL_SCRIPT_DIR:-}" "${PWD}"; do
        [ -n "$start" ] || continue
        dir="$start"
        while [ -n "$dir" ] && [ "$dir" != "/" ]; do
            if [ -f "${dir}/nut.toml" ]; then
                _DEPS_FOUND_CONFIG="${dir}/nut.toml"
                return 0
            fi
            case "$dir" in */*) dir="${dir%/*}" ;; *) break ;; esac
        done
    done
    if [ -n "${NUTSHELL_ROOT:-}" ] && [ -f "${NUTSHELL_ROOT}/nut.toml" ]; then
        _DEPS_FOUND_CONFIG="${NUTSHELL_ROOT}/nut.toml"
        return 0
    fi
    return 1
}

# -----------------------------------------------------------------------------
# Internal: Path resolution
# -----------------------------------------------------------------------------

# Find tool path using resolution order:
# 1. User config (nut.toml [deps.paths])
# 2. The first executable file of that name on PATH, as `which` finds it
# 3. Common locations, verified for executability
#
# Returns 1 for a tool that is not there and 2 for an entry in `[deps.paths]`
# that names something which is not an executable file. The second is a fault
# in the manifest, said once on stderr, and it never falls through to PATH: an
# override that silently pins nothing is worse than having none.
#
# The answer goes into a variable, and PATH is walked here rather than by
# running `which`: `deps_has` captured this, so each tool a process asked about
# cost a fork and an exec, and the first one also loaded `deps::pins` and read
# the manifest inside the capture, where all of it was thrown away.
# Usage: _deps_find_tool <tool> <config file> -> `_DEPS_FOUND`, and `_DEPS_BY_PIN` where the manifest decided; rc 1 when absent, rc 2 on a refused pin
#[pub(super)]
_deps_find_tool() {
    local tool="$1"
    local config_file="$2"
    _DEPS_FOUND="" _DEPS_BY_PIN=""

    # 1. Check user config first
    if [ -n "$config_file" ]; then
        local user_path rc=0
        _deps_pin "$config_file" "$tool" || rc=$?
        [ "$rc" -eq 1 ] || _DEPS_BY_PIN=1
        [ "$rc" -eq 2 ] && return 2
        if [ "$rc" -eq 0 ]; then
            user_path="$_DEPS_PIN"
            if [ -f "$user_path" ] && [ -x "$user_path" ]; then
                _DEPS_FOUND="$user_path"
                return 0
            fi
            printf '[ERROR] deps: [deps.paths] %s = "%s" is not an executable file (%s)\n' \
                "$tool" "$user_path" "$config_file" >&2
            return 2
        fi
    fi

    # 2. PATH, element by element. An empty element is the working directory.
    local rest="${PATH:-}:" dir
    while [ -n "$rest" ]; do
        dir="${rest%%:*}"; rest="${rest#*:}"
        [ -n "$dir" ] || dir="."
        if [ -f "${dir}/${tool}" ] && [ -x "${dir}/${tool}" ]; then
            _DEPS_FOUND="${dir}/${tool}"
            return 0
        fi
    done

    # 3. Check common locations
    # The prefixes rather than the joined paths, so the list is words with no
    # spaces in any of them and splitting it is safe. A tool name with a space
    # in it is not a tool name.
    for dir in /usr/bin /bin /usr/local/bin /opt/homebrew/bin; do
        if [ -x "${dir}/${tool}" ]; then
            _DEPS_FOUND="${dir}/${tool}"
            return 0
        fi
    done

    # Not found
    return 1
}

# Which functions answer `[deps.paths]`, by name. That is `deps::pins`, which is
# bash and reads the manifest through the toml API; a POSIX shell refuses it at
# parse time, and a `use` of it from `deps` would take every closure that holds
# `deps` off the POSIX floor. So `init` names two functions that load it on the
# first pin asked for, and every script that loads nutshell has its pins read.
# `deps.sh` sourced bare has none: no tool is pinned and each is resolved from
# PATH.
: "${_DEPS_PIN_GET:=}"
: "${_DEPS_PIN_CHECK:=}"
_DEPS_PIN_SAID="" _DEPS_PIN_CLEAN="" _DEPS_TXT_OF="" _DEPS_TXT=""
_DEPS_PIN=""

# The two pin functions are `deps::pins`', handed over by name when it is
# loaded. Called through these, which answer "no pin" and "fine" where it is not.
# Usage: _deps_pin <file> <tool> -> `_DEPS_PIN`; rc 0 pinned, 1 no pin, 2 refused
#[pub(super)]
_deps_pin() {
    _DEPS_PIN=""
    [ -n "$_DEPS_PIN_GET" ] || return 1
    _deps_may_pin "$1" "$2" || return 1
    _deps_pin_verify "$1"
    "$_DEPS_PIN_GET" "$1" "$2"
}

# What a manifest's text rules out before any reader is loaded. A key that pins
# a tool spells the tool's name in the text, or writes it with a `\u` or `\U`
# escape in a quoted key; text with neither cannot pin the tool, whatever else
# it says. A hook asking for jq on every tool call then pays a read of the
# file, not a load of the toml reader and a check of its kept tree. Text that
# could pin goes to the reader, which decides; this only ever says "cannot".
# The text is kept for the file it was read from, dropped when the manifest
# changes (`_deps_sync_config`).
# Usage: _deps_may_pin <file> <tool> -> rc 1 where the text cannot pin the tool
#[pub(super)]
_deps_may_pin() {
    local _l
    if [ "${_DEPS_TXT_OF:-}" != "$1" ]; then
        _DEPS_TXT=""
        [ -r "$1" ] || return 0
        if [ -n "${BASH_VERSION:-}" ]; then  # any bash: read -d ''
            IFS= read -r -d '' _DEPS_TXT < "$1" || true
        else
            while IFS= read -r _l || [ -n "$_l" ]; do _DEPS_TXT="${_DEPS_TXT}${_l}
"; done < "$1"
        fi
        _DEPS_TXT_OF="$1"
    fi
    case "$_DEPS_TXT" in
        *"$2"* | *'\u'* | *'\U'*) return 0 ;;
    esac
    return 1
}

# Once for a file and a shell, however often a script moves away from it and back:
# `_DEPS_PIN_SAID` holds the ones that were said, one a line. One that was fine is
# looked at again after a move, as it may have changed since. What a capture
# finds is lost with it, so a question first asked in captures is answered in each.
# Usage: _deps_pin_verify <file> -> says on stderr when the manifest cannot be read
#[pub(super)]
_deps_pin_verify() {
    [ -n "$_DEPS_PIN_CHECK" ] || return 0
    case "$_DEPS_PIN_SAID" in *"
$1
"*) return 0 ;; esac
    [ "$1" != "$_DEPS_PIN_CLEAN" ] || return 0
    if "$_DEPS_PIN_CHECK" "$1"; then
        _DEPS_PIN_CLEAN="$1"
    else
        _DEPS_PIN_SAID="${_DEPS_PIN_SAID}
$1
"
    fi
}
