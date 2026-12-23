#!/usr/bin/env bash
# =============================================================================
# nutshell/toml/write.sh - Changing a TOML file without rewriting it
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Reading TOML and editing TOML are different jobs and they live apart, but
# there is one grammar. The writer asks the reader's tree where a key sits, in
# lines, and edits those lines and nothing else. Where the tree cannot vouch
# for a key being on lines of its own, the edit is refused with rc 2.
# =============================================================================

# A guard of its own rather than `nut_once`, for the same reason as every file
# of the module.
[ -n "${_NUTSHELL_TOML_WRITE_SH:-}" ] && return 0
_NUTSHELL_TOML_WRITE_SH=1

# `str_replace` with an out-name, for the escaping below. This file carried its
# own copy of that loop, as did `json.sh` and `extern.sh`; one of the three then
# diverged and shipped an injection hole that the other two did not have.
use string fs super::toml super::toml::impl::bash super::toml::impl::bash_path

# The control characters a basic string escapes, as themselves.
_TW_NL=$'\n'
_TW_CR=$'\r'
_TW_TAB=$'\t'
_TW_BS=$'\b'
_TW_FF=$'\f'
# The ones TOML never takes raw in a string, a line end and a tab apart.
_TW_CTRL=$'[\x01-\x08\x0b-\x1f\x7f]'

# How many rows of the array stand before the lines being edited, where those
# are one row's alone (`lib/toml/rows.sh`), so a refusal names the file's row.
_tw_rows_before=0

# _tw_place <file> <key> <verb> -> where the key goes, or rc 2 and why
# Reads the file through the reader and walks the key's path in its tree.
_tw_place() {
    local file="$1" key="$2" verb="$3"
    _toml_open "$file" || return $?
    _tw_walk "$key"
}

# Where a path goes in the tree now in place, a refusal said of the caller's
# `file`, `key` and `verb`.
# Usage: _tw_walk <path> -> sets where, returns 2 and says why where one line cannot change it
#
# Sets
# `_tw_node`, the key's node, `_tw_parent`, the table it goes in, `_tw_leaf`,
# its last segment as TOML spells it, and `_tw_head`, the header to open when
# the table has no part of the file to add to. The key is not there when
# `_tw_node` is empty. rc 1 for a key the path language cannot
# read.
#
# Refused, because one line cannot change it without breaking the file:
#   a key inside an array of tables that the path does not index, `row.status`
#     where `row.3.status` names one row; a table to open by a header under any
#     row, which a header cannot name by its index;
#   a key inside an inline table, which is one value on one line;
#   a key a dotted key made, or one in a table a dotted key made, which is not
#     on a line of its own and whose table a header would define twice;
#   a key whose path runs into a value or an array;
#   a key to set that holds the unit or record separator, which the reader does
#     not read.
#[pub(lib)]
_tw_walk() {
    local node=R seg t i last shown="" whole="" via=0
    _toml_path_split "$1" || return 1
    last=$(( ${#_tp_pseg[@]} - 1 ))
    # No file holds such a key, so there is nothing to unset, and the walk would
    # take it for the node of another path.
    if [[ "$verb" == unset && "${_tp_pseg[*]}" == *["$_TOML_US$_TOML_RS"]* ]]; then _tw_node=""; return 0; fi
    for (( i = 0; i < last; i++ )); do
        _tw_key "${_tp_pseg[i]}" || return 2
        whole+="${whole:+.}${_twk_out}"
    done
    _tw_key "${_tp_pseg[last]}" || return 2
    _tw_leaf="$_twk_out"
    # Down the tree as far as it goes. Where it stops, the rest is new.
    for (( i = 0; i < last; i++ )); do
        seg="$node$_TOML_US${_tp_pseg[i]}"
        t="${_TOML_T[$seg]-}"
        [[ -n "$t" ]] || break
        _toml_seg_show "${_tp_pseg[i]}"; shown+="${shown:+.}${_ts_out}"
        case "$t" in
            table) node="$seg" ;;
            aot)   _tw_row "$seg" "$i" "$last"
                   case $? in
                       0) node="$_tw_row_node"; i=$(( i + 1 )); via=1 ;;
                       1) _tw_node=""; [[ "$verb" == unset ]]; return $? ;;
                       *) return 2 ;;
                   esac ;;
            *)     _tw_deny "$shown is a value, not a table"; return 2 ;;
        esac
    done
    if [[ "${_TOML_F[$node]-}" == *X* ]]; then
        _tw_deny "it is inside the inline table $shown"; return 2
    fi
    _tw_head="" _tw_parent="$node"
    _tw_node=""
    if (( i < last )); then
        (( via )) && { _tw_deny "a header cannot open a table under one row and not the last"; return 2; }
        _tw_head="$whole"
        return 0
    fi
    if [[ "$node" != R && "${_TOML_F[$node]}" != *[hi]* ]]; then
        _tw_deny "a dotted key, $shown, defines it or a table above it"; return 2
    fi
    if [[ "$node" != R && -z "${_TOML_E[$node]+x}" ]]; then
        (( via )) && { _tw_deny "a header cannot open a table under one row and not the last"; return 2; }
        _tw_head="$whole"
    fi
    seg="$node$_TOML_US${_tp_pseg[last]}"
    [[ -n "${_TOML_T[$seg]-}" ]] || return 0
    case "${_TOML_W[$seg]-}" in
        '')    _tw_deny "it is a table, not a value"; return 2 ;;
        *' '1) _tw_node="$seg" ;;
        *)     _tw_deny "a dotted key defines it, not a line of its own"; return 2 ;;
    esac
}

# Usage: _tw_key <segment> -> `_twk_out`, the segment as TOML spells a key, bare where it
# may be; rc 2 and why where the reader could not read it back
#[pub(lib)]
_tw_key() {
    local LC_ALL=C
    case "$1" in
        *"$_TOML_US"*|*"$_TOML_RS"*) _tw_deny "a key holding a unit or record separator is not read"; return 2 ;;
        ''|*[!A-Za-z0-9_-]*) _tw_string "$1"; _twk_out="$_tws_out" ;;
        *) _twk_out="$1" ;;
    esac
}

# _tw_row <array node> <i> <last> -> `_tw_row_node`, the row the segment after
# the array's name indexes, and the index added to `shown`
# rc 1 where the array has no such row, 2 where the segment is not an index or
# is the last one, so that it would be the row as a value.
_tw_row() {
    local idx="${_tp_pseg[$2 + 1]-}"
    if (( $2 + 1 >= $3 )) || ! [[ "$idx" =~ ^[0-9]{1,9}$ ]]; then
        _tw_deny "it is inside the array of tables [[$shown]]"; return 2
    fi
    idx=$(( 10#$idx ))
    if (( idx >= ${_TOML_N[$1]} )); then
        [[ "$verb" == unset ]] || _tw_deny "[[$shown]] has no row $idx"
        return 1
    fi
    _tw_row_node="$1$_TOML_US$idx"
    shown+=".$(( idx + _tw_rows_before ))"
}

# Usage: _tw_deny <why> -> says on stderr that the caller's `verb` of its `key` is refused
#[pub(lib)]
_tw_deny() {
    printf 'toml: %s: cannot %s %s: %s\n' "$file" "$verb" "$key" "$1" >&2
}

# Usage: _tw_read <file> -> `_tw_lines`, and `_tw_end`, the line end the last line has
# in the file, empty where it has none
#[pub(lib)]
_tw_read() {
    local c=""
    mapfile -t _tw_lines < "$1"
    # No NUL to stop at, so the read of a whole file fails, which is no failure.
    IFS= read -r -d '' c < "$1" || true
    _tw_end="$_TW_NL"
    [[ -z "$c" || "${c: -1}" == "$_TW_NL" ]] || _tw_end=""
}

# `_tw_lines` written to the file, through a rename.
# Usage: _tw_out <file> [name of a variable] -> returns 1 where it could not be written, 3 where the file is no longer the text in that variable, the file as it was
#
# Through a draft of the file, so a reader never sees a half-written one, a crash
# partway leaves the original intact, and its mode and a link to it stay. Its last
# line ends as it did.
#
# What an edit was worked out from is named where another's write since is not to be
# lost, and is looked at last, with the draft written: what is left of the time
# another could write in is that between one read and the rename.
#[pub(lib)]
_tw_out() {
    local _fsl _fsd _fsw _two_now="" n=${#_tw_lines[@]}
    fs_draft "$1" || return 1
    {
        (( n < 2 )) || printf '%s\n' "${_tw_lines[@]:0:n-1}"
        (( n < 1 )) || printf '%s%s' "${_tw_lines[n-1]}" "$_tw_end"
    } >| "$_fsd" || { rm -f "$_fsd"; return 1; }
    if [[ -n "${2:-}" ]]; then
        IFS= read -r -d '' _two_now < "$1" || true
        [[ "$_two_now" == "${!2}" ]] || { rm -f "$_fsd"; return 3; }
    fi
    fs_draft_put
}

# _tw_edit <first> <last> [text...] -> `_tw_lines` with lines <first> to <last>
# swapped for the texts, or dropped without one; <last> one before <first> puts
# them in between. Each is one entry, over as many lines as it takes.
#
# Every line of it ends in `\r` where the line before it does, or the line after
# where none is before, and the file's BOM stays at the head of the file, alone
# where nothing else is left. A text put after a last line with no end gives that
# one an end, spelled as on the line above it.
# A text with a string over several lines in it keeps its inner line ends, which
# are the string's own.
_tw_edit() {
    local a="$1" b="$2" new=("${@:3}") bom=$'\xef\xbb\xbf' n=${#_tw_lines[@]} cr="" end="" text i
    if (( ${#new[@]} )); then
        if [[ "${_tw_lines[b < 0 ? 0 : b]-}" == *$'\r' ]]; then
            cr=$'\r' end=$'\r'
        elif (( b > 0 && b == n - 1 )) && [[ -z "$_tw_end" && "${_tw_lines[b-1]}" == *$'\r' ]]; then
            cr=$'\r'
            (( a <= b )) || _tw_lines[b]+=$'\r'
        fi
        for i in "${!new[@]}"; do
            text="${new[i]}"
            [[ -z "$cr" || "$text" != *"$_TW_NL"* ]] || _tw_holds_ml "$text" || str_replace "$text" "$_TW_NL" $'\r\n' text
            # The last one has the end of the line it comes after.
            if (( i + 1 < ${#new[@]} )); then new[i]="$text$cr"; else new[i]="$text$end"; fi
        done
    fi
    if (( a == 0 )) && [[ "${_tw_lines[0]-}" == "$bom"* ]]; then
        _tw_lines[0]="${_tw_lines[0]#"$bom"}"
        if (( ${#new[@]} )); then new[0]="$bom${new[0]}"
        elif (( b + 1 < n )); then _tw_lines[b+1]="$bom${_tw_lines[b+1]}"
        else new=("$bom") _tw_end=""
        fi
    fi
    _tw_lines=(${_tw_lines[@]+"${_tw_lines[@]:0:a}"} ${new[@]+"${new[@]}"} ${_tw_lines[@]+"${_tw_lines[@]:b+1}"})
}

# _tw_append <text> -> `_tw_lines` with the text after the last of them
_tw_append() { _tw_edit "${#_tw_lines[@]}" "$(( ${#_tw_lines[@]} - 1 ))" "$1"; }

#[pub]
# Write a value, leaving the rest of the file as it was.
#
# Editing a config file is not the same as generating one. A person wrote the
# comments in it, chose the order, put a blank line where they wanted a pause,
# and a setter that rewrites the file from a parsed model throws all of that
# away the first time anything saves. So: find the line, change the line, and
# touch nothing else.
#
# The key is a path, the same as `toml_get` takes. A key that is there has its
# value replaced, over every line the value spans, and keeps its indent, its
# spelling and its comment. A key that is not there goes in after the last line
# of its table's part of the file, so a root key lands above the first header;
# a table with no part of its own gets a header at the end.
#
# A number, `true`, `false` and an array are written as they are where the text
# is one TOML has. The lines of an array end as the file's do, unless three
# quotes stand in it: a string over several lines keeps the line ends it has. Any other text is a string and reads back as given: `01`, a
# number past 64 bits, `[x] done, see [y]`. So is an array with a control
# character raw in it.
#
# A row of an array of tables is reached by its index, `row.3.status`. A row
# that is not there is rc 1.
# Usage: toml_set "file.toml" "section.key" "value" -> returns 2 for a shape one line cannot change
toml_set() {
    local file="${1:-}" key="${2:-}" value="${3-}" verb=set IFS=$' \t\n'
    [[ -n "$file" && -n "$key" ]] || return 1
    [[ -f "$file" ]] || { : > "$file" 2>/dev/null || return 1; }
    _tw_place "$file" "$key" set || return $?
    _tw_read "$file"
    _tw_put "$value"
    _tw_out "$file"
}

# The key `_tw_walk` placed, holding a value.
# Usage: _tw_put <value> -> changes `_tw_lines`
#[pub(lib)]
_tw_put() {
    local written span e
    # In a subshell, since asking whether the text is a value reads it over the tree.
    written="$(_toml_write_value "$1")"
    if [[ -n "$_tw_node" ]]; then
        read -r -a span <<< "${_TOML_W[$_tw_node]}"
        _tw_edit "${span[0]}" "${span[1]}" "${_TOML_P[$_tw_node]}${written}${_TOML_C[$_tw_node]}"
    elif [[ -z "$_tw_head" ]]; then
        e="${_TOML_E[$_tw_parent]}"
        _tw_edit $(( e + 1 )) "$e" "${_tw_leaf} = ${written}"
    else
        (( ! ${#_tw_lines[@]} )) || _tw_append ""
        _tw_append "[${_tw_head}]"
        _tw_append "${_tw_leaf} = ${written}"
    fi
}

# _tw_holds_ml <text> -> whether a string over several lines may stand in it
_tw_holds_ml() { [[ "$1" == *'"""'* || "$1" == *"'''"* ]]; }

# _toml_write_value <text> -> prints it as TOML writes it: bare where it is a
# number, a bool or an array, a basic string otherwise. The tree in place is lost.
_toml_write_value() {
    local v="$1" lf="$1"
    # The reader drops the `\r` of a line's end, so it is asked without them.
    if [[ "$v" == '['*']' ]]; then str_replace "$v" $'\r\n' "$_TW_NL" lf; fi
    if _tw_bare "$lf"; then
        _tw_holds_ml "$v" || v="$lf"
        printf '%s' "$v"
        return 0
    fi
    _tw_string "$v"
    printf '%s' "$_tws_out"
}

# _tw_bare <text> -> whether the reader reads the whole text as one number of
# plain digits, bool or array
# The text has to come back whole as the one value: `[1]` with a line `b = [2]`
# under it, or a comment after it, starts and ends as an array and is none.
_tw_bare() {
    local LC_ALL=C
    case "$1" in
        true|false) return 0 ;;
        '['*']') [[ "$1" != *$_TW_CTRL* ]] || return 1 ;;
        *) [[ "$1" =~ ^-?[0-9]+(\.[0-9]+)?$ ]] || return 1 ;;
    esac
    _toml_parse_text value "v = $1" && [[ "${_TOML_R[R${_TOML_US}v]}" == "$1" ]]
}

# _tw_string <text> -> `_tws_out`, the text as a basic string
#
# Every control character goes in as an escape. Without them a value with a
# newline in it wrote a file that no longer parses at all, which loses every
# other key in it rather than the one being written.
_tw_string() {
    local esc c i LC_ALL=C
    # Backslash first. Any other order escapes the backslashes this step adds.
    str_replace "$1" '\' '\\' esc
    str_replace "$esc" '"' '\"' esc
    str_replace "$esc" "$_TW_NL" '\n' esc
    str_replace "$esc" "$_TW_CR" '\r' esc
    str_replace "$esc" "$_TW_TAB" '\t' esc
    str_replace "$esc" "$_TW_BS" '\b' esc
    str_replace "$esc" "$_TW_FF" '\f' esc
    if [[ "$esc" == *$_TW_CTRL* ]]; then
        for i in {1..31} 127; do
            printf -v c '\\x%02x' "$i"
            printf -v c '%b' "$c"
            [[ "$esc" != *"$c"* ]] || str_replace "$esc" "$c" "\\u00$(printf '%02X' "$i")" esc
        done
    fi
    _tws_out="\"$esc\""
}

#[pub]
# Remove a key, leaving everything else alone.
#
# The key is a path, as for `toml_set`. Every line its value spans goes, and
# nothing else. A key that is not there leaves the file as it was.
# Usage: toml_unset "file.toml" "section.key" -> returns 2 for a shape one line cannot change
toml_unset() {
    local file="${1:-}" key="${2:-}" verb=unset span IFS=$' \t\n'
    [[ -f "$file" && -n "$key" ]] || return 1
    _tw_place "$file" "$key" unset || return $?
    [[ -n "$_tw_node" ]] || return 0
    _tw_read "$file"
    read -r -a span <<< "${_TOML_W[$_tw_node]}"
    # The line above a last line that goes was ended, and stays so.
    (( span[1] < ${#_tw_lines[@]} - 1 )) || _tw_end="$_TW_NL"
    _tw_edit "${span[0]}" "${span[1]}"
    _tw_out "$file"
}

#[pub]
# Append a new table to an array of tables, and print its path.
#
# The `[[path]]` header goes after the last line of the array's last row,
# including the tables under that row, so the rows stay together; an array the
# file has not got yet is opened at the end of the file. The new row is empty,
# `toml_set` fills it by the path this prints, `row.3`. Nothing else in the
# file moves.
#
# A path through an array of tables names its last row, since a header can say
# nothing else; an index in it is refused, with a path that is a table, a
# value, or inside an inline table.
# Usage: toml_append_table "file.toml" "row" -> prints row.3, returns 2 for a path one header cannot add to
toml_append_table() { _tw_add_row "${1:-}" "${2:-}"; }

# A row put after the others of an array of tables, and its path printed.
# Usage: _tw_add_row <file> <path> [line of a key...] -> returns as `toml_append_table` does
#[pub(lib)]
_tw_add_row() {
    local file="$1" key="$2" body=("${@:3}") verb="append a table to" node=R seg t i last e k n=0 addr="" whole="" IFS=$' \t\n'
    [[ -n "$file" && -n "$key" ]] || return 1
    [[ -f "$file" ]] || { : > "$file" 2>/dev/null || return 1; }
    _toml_open "$file" || return $?
    _toml_path_split "$key" || return 1
    last=$(( ${#_tp_pseg[@]} - 1 ))
    for (( i = 0; i <= last; i++ )); do
        _tw_key "${_tp_pseg[i]}" || return 2
        whole+="${whole:+.}${_twk_out}"
    done
    for (( i = 0; i <= last; i++ )); do
        seg="$node$_TOML_US${_tp_pseg[i]}"
        t="${_TOML_T[$seg]-}"
        _toml_seg_show "${_tp_pseg[i]}"; addr+="${addr:+.}${_ts_out}"
        # Not there, and nothing under it is: its steps are the path's own.
        [[ -n "$t" ]] || { node="$seg"; continue; }
        case "$t" in
            aot)
                if (( i == last )); then
                    n="${_TOML_N[$seg]}"
                    node="$seg$_TOML_US$(( n - 1 ))"
                elif [[ "${_tp_pseg[i+1]}" =~ ^[0-9]{1,9}$ ]]; then
                    _tw_deny "a header names the last row, not row ${_tp_pseg[i+1]}"; return 2
                else
                    addr+=".$(( ${_TOML_N[$seg]} - 1 ))"
                    node="$seg$_TOML_US$(( ${_TOML_N[$seg]} - 1 ))"
                fi ;;
            table)
                if (( i == last )); then _tw_deny "it is a table, not an array of tables"; return 2; fi
                if [[ "${_TOML_F[$seg]}" == *X* ]]; then _tw_deny "it is inside the inline table $addr"; return 2; fi
                node="$seg" ;;
            *)
                _tw_deny "$addr is a value, not an array of tables"; return 2 ;;
        esac
    done
    _tw_read "$file"
    e=-1
    if (( n )); then
        for k in "${!_TOML_E[@]}"; do
            [[ "$k" == "$node" || "$k" == "$node$_TOML_US"* ]] && (( _TOML_E[$k] > e )) && e="${_TOML_E[$k]}"
        done
    fi
    _tw_row_in "$e" "[[${whole}]]" ${body[@]+"${body[@]}"}
    _tw_out "$file" || return 1
    printf '%s.%s\n' "$addr" "$n"
}

# A row's text put into `_tw_lines`, a blank line before it, after the last line
# that holds a header or a key of the row above it: at the end of the file where
# nothing but blanks and comments is left, or where there is no row above, -1.
# Usage: _tw_row_in <line> <header> [line of a key...] -> changes `_tw_lines`
#[pub(lib)]
_tw_row_in() {
    local e="$1" k n=${#_tw_lines[@]}
    if (( e >= 0 )); then
        for (( k = e + 1; k < n; k++ )); do
            [[ "${_tw_lines[k]%$'\r'}" =~ $_TOML_RE_BLANK ]] || break
        done
        (( k < n )) || e=-1
    fi
    if (( e >= 0 )); then
        _tw_edit $(( e + 1 )) "$e" "${@:2}"
        _tw_edit $(( e + 1 )) "$e" ""
    else
        _tw_edit "$n" $(( n - 1 )) "${@:2}"
        (( n == 0 )) || [[ "${_tw_lines[n-1]%$'\r'}" =~ ^[[:blank:]]*$ ]] || _tw_edit "$n" $(( n - 1 )) ""
    fi
}

# Keys and values as the lines of a table, each value as `toml_set` writes it. The
# tree in place is lost.
# Usage: _tw_fields <key> <value>... -> `_twf_out`, one entry a key; returns 2 and says why for a key without a value, one given twice and one no file can hold
#[pub(lib)]
_tw_fields() {
    local out="" written lines=()
    _twf_out=()
    while (( $# )); do
        (( $# > 1 )) || { _tw_deny "the field $1 has no value"; return 2; }
        _tw_key "$1" || return 2
        written="$(_toml_write_value "$2")"
        lines+=("$_twk_out = $written")
        out+="${out:+$_TW_NL}$_twk_out = $written"
        shift 2
    done
    # The reader says what two of a name are, and any other fault there might be.
    _TOML_ID=""
    _toml_parse_text fields "$out" || { _tw_deny "${_TOML_ERR#toml: fields:*: }"; return 2; }
    _twf_out=(${lines[@]+"${lines[@]}"})
}
