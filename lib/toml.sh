#!/usr/bin/env bash
# =============================================================================
# nutshell/core/toml.sh - TOML parsing
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Layer 0 (Core): Depends on validate.sh and deps.sh
#
# The TOML API. `use toml` and call it. The values come from the best reader
# `deps` finds, picked at the first call: taplo where it prints TOML as JSON, else
# mikefarah yq where it reads TOML, else the bash floor in
# `lib/toml/impl/bash.sh`, which reads TOML 1.0 in full or refuses the file and
# needs nothing. Never the python yq. A tool turns the file into JSON once for a
# text, whichever process asks (`lib/toml/cache.sh`), and every reader answers
# from the tree of it through one path language.
#
# JSON has the values and not how the file wrote them, so whatever turns on
# that, a table's header or an inline table, `[[x]]` or an array of inline
# tables, header order, the text of an array as written, is answered by the
# floor, and so is any file a tool refuses: the floor then reads it or names
# why not. Writing is the floor's line editor in `lib/toml/write.sh` whatever
# reads.
#
# A tool that leaves out what the file holds is not taken at its word in
# silence: a key it does not give is looked for by the floor wherever the text
# may hold it, and an empty table for a text that is not empty is no answer.
# Either is said on stderr, with the tool and its path, and the floor's reading
# is the one given. `toml_reader`, in `lib/toml/reader.sh`, names who read a file.
#
# A scalar reads as one text whoever reads it, the floor's:
#   string    the value, decoded
#   integer   decimal, `0xFF` as `255`
#   boolean   `true` or `false`
#   float     as the file wrote it, the underscores and a leading `+` cut, so
#             `3.0`, `1e3`, `1.50`, `-0.0` stay those. A float's spelling is
#             what tells it from an integer, and the shortest text that reads
#             back to the same double needs formatting bash does not have.
#             `toml_to_json` writes the same text, a JSON number.
#   date-time as the file wrote it in RFC 3339's spelling: the separator a
#             `T`, `t` and `z` upper case. Fractions and offsets stay as written.
# yq gives every float's text through a marker in its JSON and refuses the
# date-times it would rewrite. taplo rewrites both, `1e3` as `1000.0`, `+00:00`
# as `Z`: a float, or a string that reads as a date-time, from taplo is answered
# by the floor, and `toml_to_json` takes a file holding one from the floor.
#
# One path language for every function that takes one, the same as json's:
# `a.b.0.c`, where a dot separates segments, a numeric segment indexes an
# array or an array of tables, and `"quoted.key"` in double quotes is one
# segment. A key holding a unit or a record separator is none of a file this
# reads, so a path with one finds nothing.
#
# Return codes, everywhere: 0 found, 1 not there (no file, no such key), 2 the
# file is not TOML this reader accepts, with the line and the construct on
# stderr. A refusal is never reported as a miss.

# Prevent multiple inclusion
# A guard of its own rather than `nut_once`, which reads `BASH_SOURCE`
# and so needs bash. Under a POSIX shell it is not found, the
# `|| return 0` beside it fires on every load, and the module reports
# success having defined nothing.
[ -n "${_NUTSHELL_TOML_SH:-}" ] && return 0
_NUTSHELL_TOML_SH=1

# Declared, not sourced by path. A hand-rolled `source` loads the module and
# hides it from the module-contract check, which reads `use` lines, so the
# dependency would be real and unrecorded at once.
#
# The floor and its path language at load, since every question goes through
# them. `deps`, `validate` and the reader of a tool's JSON where a call first
# needs them: `deps` to pick a backend, which the floor alone never does, and
# `validate` for `toml_is_true`. Loaded here they were 30ms of a 50ms load, and
# the interpreter reads an engine pin through this module before every script
# that sits beside a manifest.
use super::toml::impl::bash super::toml::impl::bash_path super::toml::cache

_TOML_BACKEND=""
_TOML_FROM=""
# A number that may be past 64 bits: a run of 19 digits and underscores or more,
# or a hex, octal or binary one as long as a wide one is. A superset, which only
# sends a file to the floor. With no group in it on purpose: a pattern with
# groups finds its match through a slow submatch search, 2 s in 80 KB of text.
_TOML_RE_WIDE='[0-9_]{19,}|0x[0-9A-Fa-f_]{16,}|0o[0-7_]{21,}|0b[01_]{63,}'

# -----------------------------------------------------------------------------
# Internal helpers


# _toml_node_show <node> -> `_tn_out`, the path that names a node
_toml_node_show() {
    local rest="${1#R}" seg
    _tn_out=""
    rest="${rest#"$_TOML_US"}"
    [[ -n "$rest" ]] || return 0
    while :; do
        seg="${rest%%"$_TOML_US"*}"
        _toml_seg_show "$seg"
        _tn_out+="${_tn_out:+.}${_ts_out}"
        [[ "$rest" == *"$_TOML_US"* ]] || return 0
        rest="${rest#*"$_TOML_US"}"
    done
}

# _toml_text <node> -> `_tx_out`, a value as text; rc 1 for a table or an
# array of tables, which have none
# A scalar is its value, decoded. An array or an inline table is what the file
# wrote, so it can be read again by `toml_inline_get` or split by `toml_array`.
_toml_text() {
    local node="$1" i n
    case "${_TOML_T[$node]-}" in
        ''|aot)
            return 1 ;;
        table)
            [[ "${_TOML_F[$node]-}" == *X* && -n "${_TOML_R[$node]+x}" ]] || return 1
            _tx_out="${_TOML_R[$node]}" ;;
        array)
            _tx_out="${_TOML_R[$node]}"
            [[ "$_tx_out" == *$'\n'* ]] || return 0
            # Written over several lines: given back on one, element by element.
            n="${_TOML_N[$node]}"
            _tx_out="["
            for (( i = 0; i < n; i++ )); do
                (( i )) && _tx_out+=", "
                _tx_out+="${_TOML_R[$node$_TOML_US$i]}"
            done
            _tx_out+="]" ;;
        *)
            _tx_out="${_TOML_V[$node]}" ;;
    esac
}

# _toml_open <file> -> the file read; rc 2 also prints why
# A tree kept by an earlier process for the same text is taken before parsing,
# and a tree parsed here is kept for the next one.
_toml_open() {
    local rc=0 c="" miss=0
    if [[ -f "$1" && -r "$1" ]] && ! IFS= read -r -d '' c < "$1" \
        && ! [[ "$_TOML_ID" == "$1" && "$_TOML_SRC" == "$c" ]]; then
        _toml_cache_load "$1" "$c" && return 0
        miss=1
    fi
    _toml_load "$1" || rc=$?
    (( miss && rc == 0 )) && _toml_cache_store "$1" "$c"
    (( rc == 2 )) && printf '%s\n' "$_TOML_ERR" >&2
    return "$rc"
}

# _toml_tool_json <text> -> `_tt_json`, the text as JSON from the backend
# A stub for `_toml_tool_pick` until the first call, which picks the backend,
# whose module rebinds this name, and calls it. `_toml_reset` puts the stub
# back. Where only the floor serves, it is rebound to rc 3, no JSON. In this
# shell, never a subshell, or the pick is lost with it and made again on every
# call. With `--choose` as its only argument it picks and runs nothing, for the
# large-file path, which needs to know the backend before it has anything to ask.
_toml_tool_pick() {
    nut_lazy_guard _toml_tool_json || return 1
    local _NUT_LAZY__toml_tool_json=1
    use deps || return 1
    deps_on_reset _toml_reset
    # By what the tool says it is and not by `deps_can toml_json_taplo` and
    # `deps_can toml_read`, which try it on a line of TOML: a taplo that answers
    # nothing would be passed over in silence there, and picked it is named on
    # stderr at the first file it leaves something out of. It is also one run of
    # the tool less in every process that reads.
    # `deps_has` first, in this shell, so deps reads its manifest here and not
    # in the subshell, where a fault in it would be said again.
    if deps_has taplo >/dev/null && [[ "$(deps_variant taplo)" == taplo ]]; then
        _TOML_TOOL="$(deps_path taplo)"
        nut_reload super::toml::impl::taplo
        _TOML_BACKEND=taplo
    elif deps_has yq >/dev/null && [[ "$(deps_variant yq)" == mikefarah ]]; then
        # FIXME(1d1168da9656): mikefarah yq 4.44.3 reads a key or a table
        # defined twice instead of refusing the file, so where it is the only
        # tool an invalid file reads; taplo goes first for that.
        _TOML_TOOL="$(deps_path yq)"
        nut_reload super::toml::impl::yq
        _TOML_BACKEND=yq
    else
        _toml_tool_json() { return 3; }
        _TOML_BACKEND=bash
    fi
    if [[ "$_TOML_BACKEND" != bash ]]; then
        _TOML_TOOL_SAYS="$("$_TOML_TOOL" --version </dev/null 2>/dev/null)" || _TOML_TOOL_SAYS=""
        _TOML_TOOL_SAYS="${_TOML_TOOL_SAYS%%$'\n'*}"
    fi
    [[ "${1-}" == --choose ]] || _toml_tool_json "$@"
}

_toml_tool_json() { _toml_tool_pick "$@"; }

# _toml_taplo_compact <text> -> `_tt_json`, the text as taplo's compact JSON
# The backend is picked first if it has not been. rc 1 where taplo is not the
# backend, or refuses the text. For the large-file path of `toml_to_json`, which
# takes the JSON as it is and builds no tree of it.
_toml_taplo_compact() {
    [[ -n "$_TOML_BACKEND" ]] || _toml_tool_pick --choose
    [[ "$_TOML_BACKEND" == taplo ]] && _toml_tool_compact "$1"
}

# _toml_follow -> the pick dropped where `deps` reads another manifest than the
# one it was made under, whose pins are other tools. Asked before a pick is used,
# since once it is made nothing here asks `deps` again.
_toml_follow() { [[ -z "$_TOML_BACKEND" || -n "${_TOML_FLOOR_ONLY:-}" ]] || _deps_follow; }

# _toml_reset -> the backend dropped, picked again at the next read through one
_toml_reset() {
    _toml_tool_json() { _toml_tool_pick "$@"; }
    _TOML_BACKEND=""
    [[ "$_TOML_ID" == json* ]] && _TOML_ID=""
    # What was read of the kept ones may be the dropped tool's.
    _TOML_CACHE_TEXT=() _TOML_CACHE_KEPT=()
    return 0
}

# _toml_open_values <file> -> the file read for its values, codes as `_toml_open`
# The tree of the backend's JSON, made once while the file's text is the same
# and kept for the next process, a command substitution among them. The floor's
# tree where that is loaded already or kept by an earlier process for the same
# text, since it answers everything, or where the backend cannot serve.
# `_TOML_FROM` says which, `json` or `bash`. Where `_TOML_FLOOR_ONLY` is set, the
# floor alone: deps sets it to read its own pins, since a backend is picked by
# asking deps.
_toml_open_values() {
    local f="$1" c=""
    [[ -f "$f" && -r "$f" ]] || return 1
    # Before anything of the read is set, since `deps` may read its pins through
    # the floor here.
    _toml_follow
    _TOML_FROM=bash
    [[ -z "${_TOML_FLOOR_ONLY:-}" ]] || { _toml_open "$f"; return; }
    IFS= read -r -d '' c < "$f" && { _toml_open "$f"; return; }
    [[ "$_TOML_ID" == "$f" && "$_TOML_SRC" == "$c" ]] && { _toml_open "$f"; return; }
    _TOML_FROM=json
    [[ "$_TOML_ID" == "json$_TOML_US$f" && "$_TOML_SRC" == "$c" ]] && return 0
    # A tree the floor kept for this very text answers everything, so a cold
    # process takes it before any backend is asked.
    _TOML_FROM=bash
    _toml_cache_load "$f" "$c" && return 0
    _TOML_FROM=json
    # A number past 64 bits is not refused by every tool: taplo gives
    # -9223372036854775809 as 0. A file that may hold one goes to the floor.
    # The match is on the text, so 19 digits in a row inside a string, a
    # digest, send the file there too: only slower, never wrong, since the
    # floor reads all of TOML 1.0.
    [[ "$c" =~ $_TOML_RE_WIDE ]] && { _TOML_FROM=bash; _toml_open "$f"; return; }
    # The pick comes before the kept tree is asked for, so what is kept is only
    # ever the answer of the tool that would be run now.
    _TOML_ID=""
    [[ -n "$_TOML_BACKEND" ]] || _toml_tool_pick --choose
    # Set again: the pick may have had deps read its pins through the floor.
    _TOML_FROM=json
    case "$_TOML_BACKEND" in
        taplo|yq) _toml_cache_load "$f" "$c" tool && return 0 ;;
    esac
    local body="$c"; _toml_bom_cut body
    # A NUL escape is one the floor refuses and the parser of the tool's JSON
    # cannot hold, so a JSON with one in it is the floor's to answer, and so, only
    # slower, is one with a backslash and those letters in a string.
    if _toml_tool_json "$body" && [[ "$_tt_json" != *'\u0000'* ]] && use super::toml::impl::from_json super::toml::impl::left_out \
        && _toml_json_tree "$f" "$_tt_json" && { [[ -n "${_TOML_K[R]}" ]] || ! _toml_left_all "$f" "$body"; }; then
        _TOML_ID="json$_TOML_US$f" _TOML_SRC="$c" _TOML_RC=0 _TOML_FROM=json
        _toml_cache_store "$f" "$c" tool
        return 0
    fi
    _TOML_FROM=bash
    _toml_open "$f"
}

# _toml_full <file> -> where the tree is the backend's, the floor's instead, and
# `_tl_node` found again in it, for an answer that turns on how the file wrote it
_toml_full() {
    [[ "$_TOML_FROM" == json ]] || return 0
    _TOML_FROM=bash
    _toml_open "$1" || return $?
    _toml_lookup
}

# _toml_locate <file> <path> -> `_tl_node`, the node of the path in the tree now
# open or, where a tool's tree lacks it and the file does not, in the floor's;
# rc 1 where the file has none, 2 where the floor refuses the file
_toml_locate() {
    _toml_path_split "$2" || return 1
    _toml_lookup && return 0
    [[ "$_TOML_FROM" == json ]] && use super::toml::impl::left_out && _toml_left_may || return 1
    _toml_full "$1" || return $?
    _toml_left_say "$1" "gives no $2, and the file holds it"
}

# _toml_open_at <file> <path> -> the file read and `_tl_node` the node of the
# path; rc 1 where it has none, 2 where the file is refused
_toml_open_at() {
    _toml_open "$1" || return $?
    _toml_path_split "$2" && _toml_lookup || return 1
}

# _toml_open_rows <file> <path> -> the same, of an array of tables and nothing else
_toml_open_rows() {
    [[ -n "$1" && -n "$2" ]] || return 1
    _toml_open_at "$1" "$2" || return $?
    [[ "${_TOML_T[$_tl_node]}" == aot ]]
}

# _toml_children <node> -> `_tc_keys`, the keys of a table in file order
_toml_children() {
    local k="${_TOML_K[$1]-}"
    _tc_keys=()
    [[ -n "$k" ]] || return 0
    k="${k#"$_TOML_RS"}"
    while :; do
        _tc_keys+=("${k%%"$_TOML_RS"*}")
        [[ "$k" == *"$_TOML_RS"* ]] || return 0
        k="${k#*"$_TOML_RS"}"
    done
}

# -----------------------------------------------------------------------------
# Public API

#[pub]
# Get a value from a TOML file.
#
# The path reaches a key under a header, a dotted key, a key inside an inline
# table and an element of an array alike. A string comes back decoded, a
# number in decimal, an array or an inline table as written. A table that is
# not inline, and an array of tables, have no value: `toml_keys` and
# `toml_tables` read those.
# Usage: toml_get "file.toml" "section.key" -> prints the value
toml_get() {
    _toml_value "${1:-}" "${2:-}" || return $?
    printf '%s\n' "$_tx_out"
}

# _toml_value <file> <path> -> `_tx_out`, what `toml_get` prints, in this shell
# so the backend picked and the tree read outlive the call
_toml_value() {
    local file="$1" key="$2"
    [[ -n "$file" && -n "$key" ]] || return 1
    _toml_open_values "$file" || return $?
    _toml_locate "$file" "$key" || return $?
    # Only a scalar is the same whoever read it; anything else is given as the
    # file wrote it, or not at all, which the floor knows.
    case "${_TOML_T[$_tl_node]}" in
        table|array|aot) _toml_full "$file" || return $? ;;
    esac
    [[ "${_TOML_F[$_tl_node]-}" != L ]] || _toml_full "$file" || return $?
    _toml_text "$_tl_node"
}

#[pub]
# Get a value with a default if not found
# Usage: toml_get_or "file.toml" "key" "default" -> prints the value, or the default when the key is absent
toml_get_or() {
    local file="${1:-}" key="${2:-}" default="${3:-}" rc=0
    toml_get "$file" "$key" || rc=$?
    case "$rc" in
        0) return 0 ;;
        2) return 2 ;;
    esac
    printf '%s\n' "$default"
}

#[pub]
# Check if a key exists in a TOML file
# Usage: toml_has "file.toml" "key" -> returns 0 (true), 1 (false), 2 (not TOML)
toml_has() {
    toml_get "${1:-}" "${2:-}" >/dev/null
}

#[pub]
# List the tables named by a header, in the order the file first names them.
# An array of tables is listed once, and a table under one of its elements by
# the element's index, `servers.0.opts`.
# Usage: toml_sections "file.toml" -> prints section names, one per line
toml_sections() {
    local file="${1:-}" node
    _toml_open "$file" || return $?
    for node in "${_TOML_HDR[@]}"; do
        _toml_node_show "$node"
        printf '%s\n' "$_tn_out"
    done
}

#[pub]
# List the keys that hold values in a table, the root when none is named.
# A table that has a header of its own is a section rather than a key.
# Usage: toml_keys "file.toml" [section] -> prints one key per line, root keys when no section is named
toml_keys() {
    local file="${1:-}" section="${2:-}" node k child f
    _toml_open "$file" || return $?
    node=R
    if [[ -n "$section" ]]; then
        _toml_path_split "$section" || return 1
        _toml_lookup || return 1
        node="$_tl_node"
    fi
    [[ "${_TOML_T[$node]}" == table ]] || return 1
    _toml_children "$node"
    for k in "${_tc_keys[@]}"; do
        child="$node$_TOML_US$k"
        f="${_TOML_F[$child]-}"
        [[ "${_TOML_T[$child]}" == aot ]] && continue
        [[ "${_TOML_T[$child]}" == table && "$f" != *[dX]* ]] && continue
        printf '%s\n' "$k"
    done
}

#[pub]
# Whether a path names a table or an array of tables.
# `[a.b.c]` creates `a` and `a.b` per TOML v1.0.0, so both answer true here,
# which is what `toml_subsections` lists. An inline table is a value, not a
# section.
# Usage: toml_has_section "file.toml" "server" -> returns 0 (true) or 1 (false)
toml_has_section() {
    local file="${1:-}" section="${2:-}"
    [[ -n "$file" && -n "$section" ]] || return 1
    _toml_open_at "$file" "$section" || return $?
    case "${_TOML_T[$_tl_node]}" in
        aot) return 0 ;;
        table) [[ "${_TOML_F[$_tl_node]-}" != *X* ]] ;;
        *) return 1 ;;
    esac
}

#[pub]
# List the tables and arrays of tables directly under a table, each once.
# Usage: toml_subsections "file.toml" "kind.gpg" -> child names, one per line
toml_subsections() {
    local file="${1:-}" parent="${2:-}" k child
    [[ -n "$file" && -n "$parent" ]] || return 1
    _toml_open_at "$file" "$parent" || return $?
    [[ "${_TOML_T[$_tl_node]}" == table ]] || return 1
    _toml_children "$_tl_node"
    for k in "${_tc_keys[@]}"; do
        child="$_tl_node$_TOML_US$k"
        case "${_TOML_T[$child]}" in
            aot) ;;
            table) [[ "${_TOML_F[$child]-}" != *X* ]] || continue ;;
            *) continue ;;
        esac
        _toml_seg_show "$k"
        printf '%s\n' "$_ts_out"
    done
}

#[pub]
# Read an array into a bash array, one element each.
# A string element comes back decoded, a nested array or an inline table as
# written, which `toml_inline_get` reads further. A value that is not an array
# comes back as the one element. An array of tables has no text; `toml_tables`
# reads it.
# Usage: toml_array "file.toml" "key" arr -> fills arr, returns 1 when the key is absent
toml_array() {
    local __toml_file="${1:-}" __toml_key="${2:-}"
    local -n _arr="${3:-_toml_array_result}"
    _arr=()
    [[ -n "$__toml_file" && -n "$__toml_key" ]] || return 1
    _toml_open_values "$__toml_file" || return $?
    _toml_locate "$__toml_file" "$__toml_key" || return $?
    local __toml_n __toml_i
    # From the JSON only for scalars, alone or in an array, as `toml_get`.
    case "${_TOML_T[$_tl_node]}" in
        table|aot) _toml_full "$__toml_file" || return $? ;;
        array)
            __toml_n="${_TOML_N[$_tl_node]}"
            for (( __toml_i = 0; __toml_i < __toml_n; __toml_i++ )); do
                case "${_TOML_T[$_tl_node$_TOML_US$__toml_i]}" in
                    table|array|aot) _toml_full "$__toml_file" || return $?; break ;;
                esac
                [[ "${_TOML_F[$_tl_node$_TOML_US$__toml_i]-}" != L ]] \
                    || { _toml_full "$__toml_file" || return $?; break; }
            done ;;
        *) [[ "${_TOML_F[$_tl_node]-}" != L ]] || _toml_full "$__toml_file" || return $? ;;
    esac
    if [[ "${_TOML_T[$_tl_node]}" == array ]]; then
        __toml_n="${_TOML_N[$_tl_node]}"
        for (( __toml_i = 0; __toml_i < __toml_n; __toml_i++ )); do
            _toml_text "$_tl_node$_TOML_US$__toml_i" || return 1
            _arr+=("$_tx_out")
        done
        return 0
    fi
    _toml_text "$_tl_node" || return 1
    _arr=("$_tx_out")
}

#[pub]
# Read a key out of an inline table given as text, as `toml_array` and
# `toml_get` hand one back. The key is one key, taken as it is, dots and all.
#
# Returns 1 when the key is absent, which is how an optional field is read:
# `type` is missing on most of a dotfiles registry's config rows and means
# file, and asking for it should say "not there" rather than print nothing and
# claim success. Returns 2 when the text is not an inline table TOML accepts.
# Usage: toml_inline_get '{ a = "1", b = "2" }' b -> prints 2
toml_inline_get() {
    local table="${1:-}" want="${2:-}" node
    [[ -n "$want" && "$want" != *["$_TOML_US$_TOML_RS"]* ]] || return 1
    _toml_trim_into table "$table"
    [[ "$table" == "$_TOML_LB"* ]] || return 1
    _TOML_ID=""
    if ! _toml_parse_text "inline" "_x = ${table}"; then
        printf '%s\n' "$_TOML_ERR" >&2
        return 2
    fi
    node="R${_TOML_US}_x"
    [[ "${_TOML_T[$node]}" == table ]] || return 1
    node+="$_TOML_US$want"
    [[ -n "${_TOML_T[$node]-}" ]] || return 1
    _toml_text "$node" || return 1
    printf '%s\n' "$_tx_out"
}

#[pub]
# Whether an inline table carries a key at all.
# Usage: toml_inline_has '{ a = "1" }' a -> returns 0 (true) or 1 (false)
toml_inline_has() { toml_inline_get "${1:-}" "${2:-}" >/dev/null 2>&1; }

#[pub]
# How many tables an array of tables holds.
# Fails where the path names anything other than an array of tables.
# Usage: toml_table_count "file.toml" "products" -> prints 3
toml_table_count() {
    _toml_open_rows "${1:-}" "${2:-}" || return $?
    printf '%s\n' "${_TOML_N[$_tl_node]}"
}

#[pub]
# The path of every table in an array of tables, one per line, each ready to
# be extended with a key and handed to `toml_get`.
# Usage: toml_tables "file.toml" "products" -> prints products.0, products.1, ...
toml_tables() {
    local path="${2:-}" i n
    _toml_open_rows "${1:-}" "$path" || return $?
    n="${_TOML_N[$_tl_node]}"
    for (( i = 0; i < n; i++ )); do
        printf '%s.%s\n' "$path" "$i"
    done
}

#[pub]
# Check if a TOML value is true (handles various boolean representations)
# Usage: toml_is_true "file.toml" "key" -> returns 0 (true) or 1 (false)
toml_is_true() {
    use validate || return 1
    _toml_value "${1:-}" "${2:-}" || return 1
    is_truthy "$_tx_out"
}

#[pub]
# Get the keys of a table that hold values, as "key=value" lines. A table
# under it is left out, as `toml_keys` would.
# Usage: toml_section_pairs "file.toml" "section" -> prints one key=value per line, values already unquoted
toml_section_pairs() {
    local file="${1:-}" section="${2:-}" k child
    [[ -n "$file" && -n "$section" ]] || return 1
    _toml_open_at "$file" "$section" || return $?
    [[ "${_TOML_T[$_tl_node]}" == table ]] || return 1
    _toml_children "$_tl_node"
    for k in "${_tc_keys[@]}"; do
        child="$_tl_node$_TOML_US$k"
        _toml_text "$child" || continue
        printf '%s=%s\n' "$k" "$_tx_out"
    done
}
