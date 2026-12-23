#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/toml/cache.sh - the floor's tree, kept between processes
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Part of `toml`. The floor parses a file into a tree once per process; this
# keeps that tree for the next process that reads the same text, a command
# substitution being one, and beside it the tree made from a tool's JSON, which
# costs a run of the tool and a parse of what it printed. The engine pin
# and the `[deps.paths]` pins each read a manifest before a script's first line,
# and parsing a 332-line one in bash is about 37ms, every start.
#
# Keyed by the file's path and checked against its text, not its mtime: the
# kept tree carries the text it was parsed from and is used only where the file
# still holds exactly that text, so a file replaced with an older mtime, which
# `tar -x` and `rsync -a` both do, is parsed again. It also carries which floor
# and which bash parsed it, and it is not used where the floor's files are newer
# than it, so a changed parser never answers from an older one's tree.
#
# A kept tree is shell, and the reader runs it, so it is taken only where the
# file and every directory from its own up to the cache root are the reader's
# own and nobody else can write any of them, and it runs what was read from the
# file that was checked: anything else is code somebody else chose. Kept under
# `$XDG_CACHE_HOME/nutshell/toml`, or `$HOME/.cache/nutshell/toml`, beside
# `checkcache`'s, and written under a umask of 077. With neither variable there
# is no directory that is the reader's own, so nothing is kept or taken. Where
# the cache cannot be written, or a kept tree cannot be trusted or is cut
# short, the file is parsed as before and nothing is said: the cache saves time
# and is never needed for an answer.

[ -n "${_NUTSHELL_TOML_CACHE_SH:-}" ] && return 0
_NUTSHELL_TOML_CACHE_SH=1

use key super::toml::impl::bash

_TOML_CACHE_FLOOR="${BASH_SOURCE[0]%/*}/impl"
_TOML_CACHE_SELF="${BASH_SOURCE[0]}"

# _toml_cache_at <file> -> `_tca`, where the tree of a file is kept, and `_tcr`
# the cache root it is under; rc 1 where it has no place
_toml_cache_at() {
    local f="$1" root
    _tca="" _tcr=""
    if [[ "${XDG_CACHE_HOME:-}" == /* ]]; then root="$XDG_CACHE_HOME"
    elif [[ "${HOME:-}" == /* ]]; then root="${HOME}/.cache"
    else return 1
    fi
    while [[ "$root" == ?*/ ]]; do root="${root%/}"; done
    [[ "$f" == /* ]] || f="${PWD}/${f}"
    nut_key "$f" || return 1
    _tcr="$root"
    _tca="${root}/nutshell/toml/${_nk}"
}

# What parsed a kept tree: the floor's directory and the bash that ran it, and,
# for a tree made from a tool's JSON, the tool, its path and the version it says.
# _toml_cache_by [tool] -> `_tcb`
_toml_cache_by() {
    _tcb="${_TOML_CACHE_FLOOR}|${BASH_VERSION}"
    [[ -z "${1-}" ]] || _tcb+="|${_TOML_BACKEND}|${_TOML_TOOL}|${_TOML_TOOL_SAYS-}"
}

# What this process has already read and trusted, by the kept file's path: the
# text it was kept for and what was kept. Asked again for the same text, the
# process answers from here, so nothing is opened, checked or forked for it a
# second time, and what runs is still what was checked, whatever stands at the
# path by then. No descriptor stays open for it: bash cannot mark one to be
# closed at an exec, so each would be handed to every program run after. Bounded
# in entries and in the size of one, both texts together, and a subshell's additions are gone with it.
declare -gA _TOML_CACHE_TEXT=() _TOML_CACHE_KEPT=()
_TOML_CACHE_ENTRIES=32
_TOML_CACHE_CHARS=131072

# _toml_cache_recall <kept file> <text> -> `_tcm`, what was read from it for that text
_toml_cache_recall() {
    [[ -n "${_TOML_CACHE_KEPT[$1]+x}" && "${_TOML_CACHE_TEXT[$1]}" == "$2" ]] || return 1
    _tcm="${_TOML_CACHE_KEPT[$1]}"
}

# _toml_cache_remember <kept file> <text> <what was kept>
_toml_cache_remember() {
    (( ${#2} + ${#3} <= _TOML_CACHE_CHARS )) || return 0
    if [[ -z "${_TOML_CACHE_KEPT[$1]+x}" ]] && (( ${#_TOML_CACHE_KEPT[@]} >= _TOML_CACHE_ENTRIES )); then
        _TOML_CACHE_TEXT=() _TOML_CACHE_KEPT=()
    fi
    _TOML_CACHE_TEXT[$1]="$2" _TOML_CACHE_KEPT[$1]="$3"
}

# _toml_cache_trusted <file> <fd> <root> -> rc 0 where the file open on <fd> is
# the one at <file>, and it and every directory from its own up to <root> are
# the reader's own and neither group- nor other-writable, none of them below
# the root a link
#
# The open file is what is checked, by bash's tests on `/dev/fd/N`, which bash
# answers from the descriptor itself: a plain file, the reader's, and still the
# one the path names. Its mode is read through `/proc/<pid>/fd/N` where there
# is one, else through the path, which that same-file test has just tied to it.
# A directory others can write anywhere on the way is one where the file, or a
# directory, could be swapped, so each is checked. Ownership is bash's own
# test; the mode has no builtin, and `find -perm` is the POSIX spelling of it,
# `-H` so a `/proc` entry is read as the file it opens. A `find` that fails
# trusts nothing. One `find` takes the file and the directories together.
_toml_cache_trusted() {
    local p="$1" fd="/dev/fd/$2" root="$3" d open
    local -a list=()
    [[ -f "$fd" && -O "$fd" && ! -L "$p" && "$fd" -ef "$p" ]] || return 1
    if [[ -e "/proc/${BASHPID:-$$}/fd/$2" ]]; then list=("/proc/${BASHPID:-$$}/fd/$2")
    else list=("$p")
    fi
    d="${p%/*}"
    while [[ "$d" != "$root" ]]; do
        [[ "$d" == "$root"/* && -d "$d" && ! -L "$d" && -O "$d" ]] || return 1
        list+=("$d")
        d="${d%/*}"
    done
    [[ -d "$d" && -O "$d" ]] || return 1
    list+=("$d")
    open="$(find -H "${list[@]}" -prune \( -perm -020 -o -perm -002 \) -print 2>/dev/null)" || return 1
    [[ -z "$open" ]]
}

# The tree kept for a file's text, put in place of the one the floor holds.
# Usage: _toml_cache_load <file> <text> [tool] -> 0 with the tree of that text in place, 1 where
# none is kept for it
# With `tool`, the tree of the JSON the picked tool gave for the text, which is
# kept beside the floor's under the tool's name. The tool is picked before this
# is asked, so a tool that is hidden or pinned elsewhere never answers from here.
# Read whole from one open descriptor first, then that descriptor's file
# checked, then what was read run: a tree swapped in after the check is never
# the one that runs.
#[pub(super)]
_toml_cache_load() {
    local f="$1" _tc_src="$2" kind="${3-}" _tcb _tca _tcr _tcm g fd ok=1 fresh=0
    _toml_cache_at "$f" || return 1
    _tca+="${kind:+.${_TOML_BACKEND}}"
    _toml_cache_by "$kind"
    local _tc_by="$_tcb"
    if ! _toml_cache_recall "$_tca" "$_tc_src"; then
        # A regular file and no link before the open: opening a FIFO blocks until
        # a writer comes, and a device never ends. The checks after the open still
        # catch a file swapped in between.
        [[ -f "$_tca" && ! -L "$_tca" && -r "$_tca" ]] || return 1
        local -a from=("${_TOML_CACHE_FLOOR}/bash.sh" "${_TOML_CACHE_FLOOR}/bash_lex.sh" \
            "${_TOML_CACHE_FLOOR}/bash_path.sh" "$_TOML_CACHE_SELF")
        [[ -z "$kind" ]] || from+=("${_TOML_CACHE_FLOOR}/${_TOML_BACKEND}.sh" "${_TOML_CACHE_FLOOR}/strict.sh" "${_TOML_CACHE_FLOOR}/from_json.sh" \
            "${_TOML_CACHE_FLOOR}/../../json/impl/bash_parse.sh" "${_TOML_CACHE_FLOOR}/../../toml.sh" "$_TOML_TOOL")
        for g in "${from[@]}"; do
            [[ "$_tca" -nt "$g" ]] || return 1
        done
        { exec {fd}< "$_tca"; } 2>/dev/null || return 1
        IFS= read -r -d '' _tcm <&"$fd"
        _toml_cache_trusted "$_tca" "$fd" "$_tcr" || ok=0
        exec {fd}<&-
        [[ "$ok" == 1 ]] || return 1
        fresh=1
    fi
    # The first line returns from here where the text or the parser differ,
    # before a single array is touched. One cut short or garbled stops part of
    # the way, quietly, and the tree it left half in place is no file's.
    # One cut short at the end of a line runs without a fault, so the last line of
    # a whole one says it was reached.
    local _tc_whole=0
    eval "$_tcm" 2>/dev/null && (( _tc_whole )) || { _TOML_ID=""; return 1; }
    (( ! fresh )) || _toml_cache_remember "$_tca" "$_tc_src" "$_tcm"
    _TOML_ID="${kind:+json$_TOML_US}$f" _TOML_SRC="$_tc_src" _TOML_RC=0 _TOML_ERR=""
    return 0
}

# The tree now in place, kept for the next process that reads the same text.
# Usage: _toml_cache_store <file> <text> [tool] -> 0 always; the cache is never needed for an answer
# Written beside its place and moved in, so a reader never sees half of one,
# in a subshell for its umask: the load trusts nothing others can write.
#[pub(super)]
_toml_cache_store() {
    local f="$1" src="$2" kind="${3-}" _tcb _tca tmp a k
    _toml_cache_at "$f" || return 0
    _tca+="${kind:+.${_TOML_BACKEND}}"
    _toml_cache_by "$kind"
    tmp="${_tca}.${BASHPID:-$$}"
    (
        umask 077
        [[ -d "${_tca%/*}" ]] || mkdir -p "${_tca%/*}" || exit 0
        {
            printf '[[ "$_tc_by" == %q && "$_tc_src" == %q ]] || return 1\n' "$_tcb" "$src"
            for a in _TOML_T _TOML_V _TOML_R _TOML_K _TOML_N _TOML_F _TOML_W _TOML_P _TOML_C _TOML_E; do
                local -n _tcs_arr="$a"
                printf '%s=(' "$a"
                for k in "${!_tcs_arr[@]}"; do
                    printf '[%q]=%q ' "$k" "${_tcs_arr[$k]}"
                done
                printf ')\n'
                unset -n _tcs_arr
            done
            printf '_TOML_HDR=('
            for k in "${_TOML_HDR[@]}"; do printf '%q ' "$k"; done
            printf ') _TOML_JL=%d\n_tc_whole=1\n' "${_TOML_JL:-0}"
        } > "$tmp" || { rm -f "$tmp"; exit 0; }
        mv -f "$tmp" "$_tca" || rm -f "$tmp"
    ) 2>/dev/null
    return 0
}

# The JSON of a large file, kept beside its tree under the same key with `.json`
# on the end, for `toml_to_json`. The same rules: kept for the file's text and
# not its mtime, taken only where the file and every directory to the cache root
# are the reader's own and nobody else can write, and not taken where the files
# that write it are newer, `lib/toml.sh` among them. The file is a line of the
# floor's version, bash's and the byte lengths of the text and the JSON, a line of
# the path of the taplo that wrote the JSON and one of the version it said, both
# empty where none did, then the text, then the JSON. A kept JSON a taplo wrote is
# taken only where the tool picked now is that one, saying that version and no
# newer than the JSON: what the file names is compared and never run. Nor is one
# taken where the JSON is not its length.
#
# The text and the JSON are read each from the one descriptor, the text by its
# length, rather than read whole and cut apart: taking a 4 MB text and a 4 MB
# JSON out of one 8 MB string copies megabytes four times over and cost more
# than reading the file did.

# _toml_jcache_stands <tool> <version> -> 0 where the tool picked now is the one
# that wrote the JSON at `_tca`
_toml_jcache_stands() {
    [[ -z "${_TOML_FLOOR_ONLY:-}" ]] || return 1
    [[ "$_TOML_BACKEND" == taplo && "$1" == "$_TOML_TOOL" && "$2" == "${_TOML_TOOL_SAYS-}" && "$_tca" -nt "$1" ]]
}

# Usage: _toml_jcache_load <file> <text> -> `_tj_json`, the JSON kept for that text; rc 1 where none is,
# 2 where a tool wrote it and none is picked yet, which the caller does and asks again
#[pub(super)]
_toml_jcache_load() {
    local f="$1" src="$2" _tcb _tca _tcr _tcm hdr kept json="" g fd tool="" says="" ok=1 LC_ALL=C
    _toml_cache_at "$f" || return 1
    _tca="${_tca}.json"
    ! _toml_cache_recall "$_tca" "$src" || { _tj_json="$_tcm"; return 0; }
    [[ -f "$_tca" && ! -L "$_tca" && -r "$_tca" ]] || return 1
    for g in "${_TOML_CACHE_FLOOR}/bash.sh" "${_TOML_CACHE_FLOOR}/bash_lex.sh" \
        "${_TOML_CACHE_FLOOR}/bash_path.sh" "${_TOML_CACHE_FLOOR}/taplo.sh" "${_TOML_CACHE_FLOOR}/strict.sh" \
        "${_TOML_CACHE_FLOOR}/../emit.sh" "${_TOML_CACHE_FLOOR}/../large.sh" \
        "${_TOML_CACHE_FLOOR}/../../toml.sh" "$_TOML_CACHE_SELF"; do
        [[ "$_tca" -nt "$g" ]] || return 1
    done
    _toml_cache_by
    { exec {fd}< "$_tca"; } 2>/dev/null || return 1
    IFS= read -r hdr <&"$fd"
    if [[ "$hdr" == "${_tcb}|${#src}|"* ]]; then
        IFS= read -r tool <&"$fd"
        IFS= read -r says <&"$fd"
        if [[ -n "$tool" && -z "$_TOML_BACKEND" && -z "${_TOML_FLOOR_ONLY:-}" ]]; then exec {fd}<&-; return 2; fi
        IFS= read -r -N "${#src}" kept <&"$fd"
        IFS= read -r -d '' json <&"$fd"
    else
        ok=0
    fi
    _toml_cache_trusted "$_tca" "$fd" "$_tcr" || ok=0
    exec {fd}<&-
    (( ok )) || return 1
    [[ "$kept" == "$src" && "$hdr" == "${_tcb}|${#src}|${#json}" ]] || return 1
    [[ -z "$tool" ]] || _toml_jcache_stands "$tool" "$says" || return 1
    _toml_cache_remember "$_tca" "$src" "$json"
    _tj_json="$json"
}

# Usage: _toml_jcache_store <file> <text> <json> [<taplo path>] -> 0 always; the cache is never needed for an answer
#[pub(super)]
_toml_jcache_store() {
    local f="$1" src="$2" json="$3" by="${4-}" _tcb _tca tmp LC_ALL=C
    _toml_cache_at "$f" || return 0
    _tca="${_tca}.json"
    _toml_cache_by
    tmp="${_tca}.${BASHPID:-$$}"
    (
        umask 077
        [[ -d "${_tca%/*}" ]] || mkdir -p "${_tca%/*}" || exit 0
        printf '%s|%d|%d\n%s\n%s\n%s%s' "$_tcb" "${#src}" "${#json}" "$by" "${by:+${_TOML_TOOL_SAYS-}}" "$src" "$json" > "$tmp" || { rm -f "$tmp"; exit 0; }
        mv -f "$tmp" "$_tca" || rm -f "$tmp"
    ) 2>/dev/null
    return 0
}
