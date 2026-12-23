#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/deps/probe.sh - which capabilities a tool has
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Part of `deps`: the capabilities worked out from the tools that were found, and
# the lazy probe that learns one by running the tool.

[ -n "${_NUTSHELL_DEPS_PROBE_SH:-}" ] && return 0
_NUTSHELL_DEPS_PROBE_SH=1

# What this part stands on.
use super::deps::state

# _deps_probe_toml <capability> <tool> <arguments> <required variant or empty>
#
# Whether the tool turns `a=1` into the json `{"a": 1}`, which is what a
# backend needs of it. The variant is checked first where it decides, so a
# python `yq` is refused without being asked to parse anything. The caller has
# asked `deps_has` for the tool already, so a tool that is there has a path.
# Usage: _deps_probe_toml <capability> <tool> <arguments> <variant> -> sets the capability to 0 or 1
#[pub(super)]
_deps_probe_toml() {
    local IFS="$_DEPS_WS"
    local _cap="$1" _tool="$2" _args="$3" _want="$4" _p _v _out
    _deps_get _p PATH "$_tool"
    _deps_get _v VARIANT "$_tool"
    if [ -n "$_p" ]; then
        if [ -z "$_want" ] || [ "$_v" = "$_want" ]; then
            # `$_args` is words of ours with no spaces inside any of them.
            _out="$(printf 'a = 1\n' | "$_p" $_args 2>/dev/null)" || _out=""
            _out="$(printf '%s' "$_out" | tr -d ' \t\r\n')"
            if [ "$_out" = '{"a":1}' ]; then
                _deps_can_set "$_cap" 1
                return 0
            fi
        fi
    fi
    _deps_can_set "$_cap" 0
}

# _deps_cap_if <capability> <command...> -> 1 where the command succeeds, else 0
_deps_cap_if() {
    local _cap="$1"; shift
    if "$@" >/dev/null 2>&1; then _deps_can_set "$_cap" 1; else _deps_can_set "$_cap" 0; fi
}

# _deps_cap_of_variant <variant it is> <variant wanted> <capability...> -> 1 where
# the two are the same, else 0
_deps_cap_of_variant() {
    local _is=0 _cap
    [ "$1" != "$2" ] || _is=1
    shift 2
    for _cap in "$@"; do _deps_can_set "$_cap" "$_is"; done
}

# The capabilities of one tool `deps` has found, and of no other. A probe reads
# nothing of the caller's: its input is a file of ours or empty.
# Usage: _deps_caps_of <tool> -> sets the tool's capabilities; a tool with none sets nothing
#[pub(super)]
_deps_caps_of() {
    local _p _v
    _deps_get _p PATH "$1"
    _deps_get _v VARIANT "$1"
    [ -n "$_p" ] || return 0
    _DEPS_PROBED="${_DEPS_PROBED} $1"
    case "$1" in
        sed)
            # In place is `-i 'cmd' file` for GNU and `-i '' 'cmd' file` for BSD.
            # Both take -E now, and -r is the older GNU spelling of it.
            _deps_can_set sed_inplace 1
            _deps_cap_if sed_extended "$_p" -E 's/a/b/' /dev/null
            _deps_cap_of_variant "$_v" gnu sed_regex_r ;;
        grep)
            _deps_can_set grep_extended 1
            # -P is mainly GNU's.
            echo "test" | "$_p" -P "t.st" >/dev/null 2>&1 \
                && _deps_can_set grep_pcre 1 || _deps_can_set grep_pcre 0
            case "$("$_p" --help </dev/null 2>&1)" in
                *--include*) _deps_can_set grep_include 1 ;;
                *)           _deps_can_set grep_include 0 ;;
            esac
            echo "test" | "$_p" -o "es" >/dev/null 2>&1 \
                && _deps_can_set grep_only_matching 1 || _deps_can_set grep_only_matching 0 ;;
        awk)
            _deps_can_set awk_regex 1
            _deps_cap_of_variant "$_v" gawk awk_nextfile awk_strftime awk_gensub ;;
        stat)
            case "$_v" in gnu|bsd) _deps_can_set stat_format 1 ;; *) _deps_can_set stat_format 0 ;; esac ;;
        perl)
            _deps_can_set perl_regex 1
            _deps_can_set perl_inplace 1
            _deps_cap_if perl_json "$_p" -MJSON -e 1 ;;
        find)
            # Both take -maxdepth now, and -printf is GNU's.
            _deps_can_set find_maxdepth 1
            _deps_cap_of_variant "$_v" gnu find_printf ;;
    esac
}
