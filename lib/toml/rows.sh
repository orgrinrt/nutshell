#!/usr/bin/env bash
# =============================================================================
# nutshell/toml/rows.sh - One row of a large array of tables
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# A file of thousands of `[[task]]` tables is asked for the one whose `id` is a
# value, and for one field of it to be read or set. Reading the whole file for
# that takes seconds a megabyte, so the file's lines are walked once instead:
# where each row starts and ends, and which rows may hold the value. Only those
# are parsed, by the reader every other answer comes from, and an edit goes
# through the writer's own steps over that row's lines alone.
#
# An edit puts back the file it read with one row changed, so the file is looked at
# again before it is replaced. Where another wrote to it since, nothing is written
# and the edit is made anew from what they left, up to fifty times.
#
# `grep` names the lines the walk has to see, the headers, the lines of the key
# and any that is not a plain value on one line, an eighth of a large file;
# without it the walk sees them all, and answers the same.
#
# The walk knows a line that is one whole `key = value` when it sees one, and
# hands every other shape to the reader's cursor: a string or an array over
# several lines, an inline table, a quoted or dotted key, a header. So a header
# or a key inside a string is text to it, as it is to the reader. A file whose
# rows it cannot vouch for, an array named by a path of several keys, a row
# whose tables stand apart from it, a line the reader refuses, is read whole.
#
# What is not parsed is not checked: a fault in another row is not said here,
# where `toml_get` and `toml_set` refuse the file for it.
#
#   toml_row_find   where the rows are whose key holds a value
#   toml_row_get    one field of the one row
#   toml_row_set    the same field, set in place
#   toml_row_append a row put after the last, its fields with it

[ -n "${_NUTSHELL_TOML_ROWS_SH:-}" ] && return 0
_NUTSHELL_TOML_ROWS_SH=1

use super::toml super::toml::find super::toml::write
use super::toml::impl::bash super::toml::impl::bash_lex super::toml::impl::bash_path

# The rows of the last file walked: the line each starts on, the last line of
# its part of the file, and the indexes of those that may hold the value.
declare -ga _trw_from=() _trw_to=() _trw_may=()
# The file's text, in a variable and never an argument, which bash copies at each
# call made under it. Its lines as they are, the last one empty where the file ends in a line
# end, and the indexes of the rows that do hold the value.
_trw_text=""
declare -ga _trw_lines=() _trw_hit=() _trw_see=()
# 1 where the answer came from the walk, 0 where from the whole file's tree.
_trw_walked=0
# The last line the reader's cursor was on in the last row: a string over several
# lines may end on one that looks like a comment, and no line up to it is one.
_trw_low=-1

# _trw_pick <array> <key> -> `_trw_see`, the numbers of the lines that say where a
# row is or what its key holds, or of every line without a `grep`
#
# What it leaves out is a blank line, a comment, and a bare key other than those
# two whose value starts as one that ends on its line does. A line inside a
# string may be picked, and the walk is past it by then.
_trw_pick() {
    local name='[[:blank:]]*[A-Za-z0-9_-]+[[:blank:]]*' re w out rc=0
    re="^[[:blank:]]*[^A-Za-z0-9_#[:blank:]-]|^${name}([^A-Za-z0-9_=[:blank:]-]|\$)|^${name}[[:blank:]][^=[:blank:]]"
    re+="|^${name}=[[:blank:]]*([[{#]|\"\"\"|'''|"$'\r'"?\$)"
    for w in "$@"; do
        [[ "$w" == *[!A-Za-z0-9_-]* ]] || re+="|^[[:blank:]]*${w}[[:blank:]]*="
    done
    _trw_see=() _trw_first=1
    out="$(printf '%s' "$_trw_text" | LC_ALL=C grep -nE -- "$re" 2>/dev/null; exit "${PIPESTATUS[1]}")" || rc=$?
    if (( rc > 1 )); then
        _trw_see=("${!_TL[@]}") _trw_first=0
    elif (( rc == 0 )); then
        mapfile -t _trw_see <<< "$out"
        _trw_see=("${_trw_see[@]%%:*}")
    fi
}

# _trw_scan <array> <key> -> the rows of `_trw_text`; rc 1 where the whole file has
# to be read to know them
# `at` is where the cursor is: `root` above the first header, `row` in a row's
# own keys, `under` in a table under a row, `out` anywhere else.
_trw_scan() {
    local array="$1" key="$2" head="" at=root row=-1 ln=-1 next _trw_first s k h LC_ALL=C
    _trw_from=() _trw_to=() _trw_may=() _trw_low=-1
    [[ "$array" == *[!A-Za-z0-9_-]* ]] || head="[[$array]]"
    # The cursor's values land in the reader's tree, which is no file's then.
    _TOML_ID=""
    _TL=("${_trw_lines[@]}")
    [[ "$_trw_text" != *$'\r'* ]] || _TL=("${_TL[@]%$'\r'}")
    _TL[0]="${_TL[0]#"$_TOML_BOM"}"
    _trw_pick "$array" "$key"
    for next in ${_trw_see[@]+"${_trw_see[@]}"}; do
        next=$(( next - _trw_first ))
        (( next > ln )) || continue
        ln=$next
        s="${_TL[ln]}"
        case "$s" in
            ''|'#'*) continue ;;
            "$head") _trw_open; continue ;;
            [A-Za-z0-9_-]*)
                k="${s%%=*}"
                h="${s:${#k}+1:5}"
                k="${k% }" h="${h# }"
                # A bare key and a value that cannot run past its line.
                case "$k" in *[!A-Za-z0-9_-]*) h="" ;; esac
                case "$h" in
                    ''|[[:blank:]]*|'['*|"$_TOML_LB"*|'"""'*|"'''"*) ;;
                    *)
                        [[ "$at" != root || "$k" != "$array" ]] || return 1
                        [[ "$at" == row && "$k" == "$key" ]] && _tf_may "$s" && _trw_mark
                        continue ;;
                esac ;;
        esac
        _trw_slow || return 1
    done
    ln=${#_TL[@]}
    _trw_close
}

# The row the cursor is in ends on the line above; a new one starts on this.
_trw_close() { [[ "$at" != row && "$at" != under ]] || _trw_to[row]=$(( ln - 1 )); }
_trw_open() { _trw_close; row=$(( row + 1 )); _trw_from[row]=$ln; at=row; }

# The row the cursor is in, among those that may hold the value, once
_trw_mark() {
    (( ${#_trw_may[@]} && _trw_may[${#_trw_may[@]} - 1] == row )) || _trw_may+=("$row")
}

# _trw_slow -> the line under the cursor read by the reader's own cursor, and
# `ln` moved to the last line of what stands on it; rc 1 where that is refused,
# or says the rows are not where this walk can find them
_trw_slow() {
    _tp_ln=$ln _tp_s="$s"
    _tp_skip_ws
    [[ -n "$_tp_s" && "$_tp_s" != '#'* ]] || return 0
    [[ "$_tp_s" != '['* ]] || { _trw_header; return; }
    _tp_key || return 1
    _tp_skip_ws
    [[ "$_tp_s" == '='* ]] || return 1
    _tp_s="${_tp_s:1}"
    _tp_skip_ws
    [[ "$at" != root || "${_tp_kseg[0]}" != "$array" ]] || return 1
    [[ "$at" == row && ${#_tp_kseg[@]} -eq 1 && "${_tp_kseg[0]}" == "$key" ]] && _trw_mark
    _tv_value "row$_TOML_US$ln" && _tp_eol || return 1
    ln=$_tp_ln
    [[ "$at" != row && "$at" != under ]] || _trw_low=$ln
}

# A header: of a row, of a table under the row, or of anything else.
_trw_header() {
    local shut=']'
    _tp_s="${_tp_s:1}"
    [[ "$_tp_s" != '['* ]] || { shut=']]'; _tp_s="${_tp_s:1}"; }
    _tp_key || return 1
    _tp_skip_ws
    [[ "$_tp_s" == "$shut"* ]] || return 1
    _tp_s="${_tp_s:${#shut}}"
    _tp_eol || return 1
    if [[ "${_tp_kseg[0]}" != "$array" ]]; then
        _trw_close
        at=out
    elif (( ${#_tp_kseg[@]} > 1 )); then
        # Under the row above it, and so on that row's lines only straight after.
        [[ "$at" == row || "$at" == under ]] || return 1
        at=under
    else
        [[ "$shut" == ']]' ]] || return 1
        _trw_open
    fi
}

# _trw_parse <file> <row> -> the tree of that row's lines, the row its only one;
# rc 2 and why
_trw_parse() {
    local text from="${_trw_from[$2]}"
    printf -v text '%s\n' "${_trw_lines[@]:from:_trw_to[$2]-from+1}"
    _TOML_ID=""
    _toml_parse_text "$1" "$text" "$from" || { printf '%s\n' "$_TOML_ERR" >&2; return 2; }
}

# _trw_rows <file> <array> <key> <value> -> `_trw_hit`, the rows whose key holds
# the value; rc 1 where there is none, 2 where the reader refuses what it read
_trw_rows() {
    local f="$1" i n node seg LC_ALL=C
    _trw_hit=() _trw_walked=0
    [[ -f "$f" && -r "$f" ]] || return 1
    _toml_path_split "$2" || return 1
    seg="${_tp_pseg[0]}"
    _tf_look_for "$4"
    if ! IFS= read -r -d '' _trw_text < "$f"; then
        _tf_may "$_trw_text" || return 1
        mapfile -t _trw_lines <<< "$_trw_text"
        if (( ${#_tp_pseg[@]} == 1 )) && _trw_scan "$seg" "$3"; then
            _trw_walked=1
            for i in ${_trw_may[@]+"${_trw_may[@]}"}; do
                _trw_parse "$f" "$i" || return 2
                _trw_holds "R$_TOML_US$seg${_TOML_US}0" "$3" "$4" && _trw_hit+=("$i")
            done
            (( ${#_trw_hit[@]} ))
            return
        fi
    fi
    _toml_open_rows "$f" "$2" || return $?
    node="$_tl_node" n="${_TOML_N[$_tl_node]}"
    for (( i = 0; i < n; i++ )); do
        _trw_holds "$node$_TOML_US$i" "$3" "$4" && _trw_hit+=("$i")
    done
    (( ${#_trw_hit[@]} ))
}

# _trw_holds <row's node> <key> <value> -> whether that key of the row reads so
# One with a separator in it, which no file holds, would name a key further down.
_trw_holds() {
    [[ "$2" != *["$_TOML_US$_TOML_RS"]* ]] || return 1
    [[ -n "${_TOML_T[$1$_TOML_US$2]-}" ]] && _toml_text "$1$_TOML_US$2" && [[ "$_tx_out" == "$3" ]]
}

# _trw_one <file> <array> <key> <value> -> `_trw_at`, the index of the one row
# that holds the value, and `_trw_path`, the row's path in the tree now in place
_trw_one() {
    _trw_rows "$@" || return $?
    if (( ${#_trw_hit[@]} > 1 )); then
        printf 'toml: %s: %s rows of [[%s]] have %s = %s: %s\n' "$1" "${#_trw_hit[@]}" "$2" "$3" "$4" \
            "${_trw_hit[*]}" >&2
        return 2
    fi
    _trw_at="${_trw_hit[0]}"
    _trw_path="$2.$_trw_at"
    (( _trw_walked )) || return 0
    _trw_path="$2.0"
    _trw_parse "$1" "$_trw_at"
}

#[pub]
# Print where the rows of an array of tables are whose key holds a value: the
# file, a tab, and the row's path, which `toml_get` and `toml_set` take with a
# key after it. The rows of a file in its order, the files in the order given.
#
# The array is a path, as `toml_tables` takes one. The key is one key of the row
# itself, taken as it is, dots and all, and the value is the text `toml_get`
# prints for it, however the file spells it. A file that is not there, or has no
# such array, has no such row. A row that may hold the value and is not TOML is
# named on stderr and makes the return 2, whatever else matched.
# Usage: toml_row_find task id T-4 a.toml b.toml -> prints b.toml, a tab and task.17; returns 1 when no row matches, 2 when a candidate is not TOML
toml_row_find() {
    local array="${1:-}" key="${2:-}" want="${3-}" f i r rc=0 found=0 IFS=$' \t\n'
    [[ -n "$array" && -n "$key" ]] || return 1
    shift 3 || return 1
    for f in "$@"; do
        r=0
        _trw_rows "$f" "$array" "$key" "$want" || r=$?
        case "$r" in
            0) for i in "${_trw_hit[@]}"; do printf '%s\t%s.%s\n' "$f" "$array" "$i"; done
               found=1 ;;
            2) rc=2 ;;
        esac
    done
    (( rc )) && return "$rc"
    (( found ))
}

#[pub]
# Print one field of the one row whose key holds a value.
#
# The array, the key and the value are as for `toml_row_find`, the field is a
# path in the row and its value is printed as `toml_get` prints it. Two rows
# that hold the value are an ambiguity, refused with both named.
# Usage: toml_row_get "tasks.toml" task id T-4 note -> prints the value; returns 1 when the row or the field is not there, 2 when two rows match
toml_row_get() {
    local IFS=$' \t\n'
    [[ -n "${1:-}" && -n "${2:-}" && -n "${3:-}" && -n "${5:-}" ]] || return 1
    _trw_one "$1" "$2" "$3" "$4" || return $?
    _toml_path_split "$_trw_path.$5" && _toml_lookup && _toml_text "$_tl_node" || return 1
    printf '%s\n' "$_tx_out"
}

# _trw_until_kept <function> [args...] -> the edit it makes to `file`, made again for
# as long as it answers 3, that another wrote there meanwhile; rc 1 where they never stop
_trw_until_kept() {
    local rc left=50
    while (( left-- )); do
        rc=0; "$@" || rc=$?
        (( rc == 3 )) || return "$rc"
    done
    printf 'toml: %s: not written, it changed at each of 50 tries\n' "$file" >&2
    return 1
}

#[pub]
# Append a row to an array of tables with its fields, in one write, and print its
# path.
#
# The row goes where `toml_append_table` puts one, and the fields are written in the
# order given. A field is one key of the row, taken as it is, dots and all, and its
# value is as `toml_set` takes one. An array the file has not got yet is opened at
# its end, and so is a file that is not there. A field without a value, or given
# twice, is refused with the file as it was.
#
# The file is walked and not parsed where the array is named by one key, so a row
# goes onto thousands in the time of one read and one write. What is not parsed is not
# checked, as in `toml_row_set`: a file that is no TOML somewhere else gets its row all
# the same, where `toml_append_table` refuses it, and so does this for a path.
#
# A row another call adds meanwhile is kept, and the path is the one this row has
# after it. That is not a lock: a write in the moment between the last look at the
# file and the rename is lost, where two calls begun together may meet, so a caller
# with several writers at once has a lock of its own. An array named by a path is
# written as `toml_append_table` writes, which does not look again.
# Usage: toml_row_append "tasks.toml" task id T-5 status open -> prints task.17; returns 2 for a path one header cannot add to or fields that make no table
toml_row_append() {
    local file="${1:-}" array="${2:-}" key="${2:-}" verb="append a row to" IFS=$' \t\n'
    local _twf_out=()
    [[ -n "$file" && -n "$array" ]] || return 1
    shift 2
    _tw_fields "$@" || return 2
    _trw_until_kept _trw_put_row
}

# _trw_put_row -> one time through `toml_row_append`, its `file`, `array` and
# `_twf_out`; rc 3 where another wrote to the file meanwhile
_trw_put_row() {
    local e i n _twk_out _ts_out
    if [[ -f "$file" && -r "$file" ]] && _toml_path_split "$array" && (( ${#_tp_pseg[@]} == 1 )) \
        && ! IFS= read -r -d '' _trw_text < "$file"; then
        mapfile -t _trw_lines <<< "$_trw_text"
        _tf_look_for ""
        if _trw_scan "${_tp_pseg[0]}" ""; then
            i=$(( ${#_trw_from[@]} - 1 )) e=-1
            if (( i >= 0 )); then
                # Up from where the row's part of the file ends to its last key.
                e="${_trw_to[i]}"
                while (( e > _trw_low )) && [[ "${_TL[e]}" =~ $_TOML_RE_BLANK ]]; do e=$(( e - 1 )); done
            fi
            # The lines the place was found in, and not the file again.
            _tw_lines=("${_trw_lines[@]}") _tw_end="" n=$(( ${#_trw_lines[@]} - 1 ))
            [[ -n "${_tw_lines[n]}" ]] || { unset "_tw_lines[n]"; _tw_end=$'\n'; }
            _tw_key "${_tp_pseg[0]}" || return 2
            _tw_row_in "$e" "[[$_twk_out]]" ${_twf_out[@]+"${_twf_out[@]}"}
            _toml_seg_show "${_tp_pseg[0]}"
            _tw_out "$file" _trw_text || return $?
            printf '%s.%s\n' "$_ts_out" "$(( i + 1 ))"
            return 0
        fi
    fi
    _tw_add_row "$file" "$array" ${_twf_out[@]+"${_twf_out[@]}"}
}

#[pub]
# Set one field of the one row whose key holds a value, and touch no byte of the
# file outside that row.
#
# The row is named as for `toml_row_get`, and the field and the value are as
# `toml_set` takes them: a field that is there keeps its place, its spelling and
# its comment, and one that is not goes after the row's last key. The row is read
# again before the file is written, and an edit that would leave it no TOML is
# refused with the file as it was. Another's write meanwhile is kept, as in
# `toml_row_append`, and the row is looked for again in what they left.
# Usage: toml_row_set "tasks.toml" task id T-4 status done -> returns 1 when no row matches, 2 when two do or one line cannot change it
toml_row_set() {
    local file="${1:-}" IFS=$' \t\n'
    [[ -n "$file" && -n "${2:-}" && -n "${3:-}" && -n "${5:-}" ]] || return 1
    _trw_until_kept _trw_put_field "$@"
}

# _trw_put_field <file> <array> <key> <value> <field> <new value> -> one time through
# `toml_row_set`; rc 3 where another wrote to the file meanwhile
_trw_put_field() {
    local file="$1" key verb=set from rest text _tw_rows_before=0
    _trw_one "$file" "$2" "$3" "$4" || return $?
    key="$2.$_trw_at.$5"
    # The row's lines, or every line where the whole file was read for it.
    from=0 rest=${#_trw_lines[@]}
    if (( _trw_walked )); then
        _tw_rows_before="$_trw_at"
        from="${_trw_from[_trw_at]}" rest=$(( _trw_to[_trw_at] + 1 ))
    fi
    _tw_walk "$_trw_path.$5" || return $?
    _tw_lines=("${_trw_lines[@]:from:rest-from}")
    _tw_end="$_TW_NL"
    (( rest < ${#_trw_lines[@]} )) || _tw_end=""
    _tw_put "${6-}"
    printf -v text '%s\n' "${_tw_lines[@]}"
    # The tree in place is of a text no file holds yet.
    _TOML_ID=""
    _toml_parse_text "$file" "$text" "$from" || { _tw_deny "the row would not be TOML, $_TOML_ERR"; return 2; }
    _tw_lines=("${_trw_lines[@]:0:from}" "${_tw_lines[@]}" "${_trw_lines[@]:rest}")
    # The empty line after the last line end is that line end.
    _tw_end=""
    _tw_out "$file" _trw_text
}
