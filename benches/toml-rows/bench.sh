#!/usr/bin/env bash
# =============================================================================
# nutshell/benches/toml-rows - What one row of a large array of tables costs
#
# A file of thousands of `[[action]]` tables, each with a `key` of its own, is
# asked two things all day: where is the row whose key is this, and set one
# field of that row. Two cases, one a question each, and every arm a fresh
# process under `env -i`, since a tool that asks pays it once per process.
#
# The arms are what a caller has: the whole file as JSON and jq, the writer by
# the row's index, a line scan in awk that knows how this one file is spelled
# and nothing about TOML, and `lib/toml/rows.sh`. Cold is a process that finds
# nothing an earlier one kept for the file's text, warm one that does. An edit
# changes the text, so the edit after an edit is a cold one.
#
# The row asked for is the one in the middle of the file.
#
# Usage:
#   ./bench toml-rows [repeats] [sizes in KB, "100 4000" by default]
#   ./bench toml-rows <repeats> <file.toml> <array> <key> <field>
# =============================================================================

use bench json

BENCH_REPEATS="${1:-${BENCH_REPEATS:-3}}"
ROOT="$(CDPATH= cd "${BASH_SOURCE[0]%/*}/../.." && pwd)"

_TR_TMP="$(mktemp -d "${TMPDIR:-/tmp}/nut-tomlrows.XXXXXX")"
trap '[[ -n "${_TR_TMP:-}" ]] && rm -rf "$_TR_TMP"' EXIT
mkdir -p "$_TR_TMP/cold"
. "$ROOT/benches/toml-json/shape.sh"

# The file asked, the one edited, and the row: its array, its key, that key's
# value, its index, and the field to set.
_TR_FILE="" _TR_EDIT="$_TR_TMP/edited.toml"
_TR_ARR="" _TR_KEY="" _TR_VAL="" _TR_AT="" _TR_FIELD=""
_TR_NEW='set by the bench, with a "quote" in it'

# _tr_child <cache directory> <script> <args...> -> the script in a process of its own
_tr_child() {
    local cache="$1" body="$2"; shift 2
    env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" XDG_CACHE_HOME="$cache" \
        bash -c '. "$1/init" || exit 1; shift; '"$body" _ "$ROOT" "$@"
}
_tr_fresh() { printf '%s/cold/%s.%s' "$_TR_TMP" "${SRANDOM:-$RANDOM}" "$RANDOM"; }

_TR_JSON='use toml::json; toml_to_json "$1" > "$5" && jq -r --arg a "$2" --arg k "$3" --arg v "$4" ".[\$a] | map(.[\$k]) | index(\$v)" "$5"'
_tr_json() { _tr_child "$1" "$_TR_JSON" "$_TR_FILE" "$_TR_ARR" "$_TR_KEY" "$_TR_VAL" "$_TR_TMP/doc.json"; }
arm_json_cold() { _tr_json "$(_tr_fresh)"; }
arm_json_warm() { _tr_json "$_TR_TMP/warm"; }
arm_awk_find() {
    awk -v h="[[$_TR_ARR]]" -v l="$_TR_KEY = \"$_TR_VAL\"" \
        'BEGIN { n = -1 } $0 == h { n++ } $0 == l { print n; exit }' "$_TR_FILE"
}
arm_rows_find() {
    local at
    at="$(_tr_child "$(_tr_fresh)" 'use toml::rows; toml_row_find "$@"' "$_TR_ARR" "$_TR_KEY" "$_TR_VAL" "$_TR_FILE")"
    printf '%s\n' "${at##*.}"
}

_TR_SET='use toml::write; toml_set "$@"'
arm_set_cold() {
    cp "$_TR_FILE" "$_TR_EDIT"
    _tr_child "$(_tr_fresh)" "$_TR_SET" "$_TR_EDIT" "$_TR_ARR.$_TR_AT.$_TR_FIELD" "$_TR_NEW"
}
arm_set_warm() {
    cp "$_TR_FILE" "$_TR_EDIT"
    _tr_child "$_TR_TMP/warm" "$_TR_SET" "$_TR_EDIT" "$_TR_ARR.$_TR_AT.$_TR_FIELD" "$_TR_NEW"
}
arm_awk_set() {
    awk -v h="[[$_TR_ARR]]" -v l="$_TR_KEY = \"$_TR_VAL\"" -v f="$_TR_FIELD = " \
        -v v="${_TR_NEW//\"/\\\\\"}" \
        '$0 == h { r = 0 } $0 == l { r = 1 } r && index($0, f) == 1 { print f "\"" v "\""; next } { print }' \
        "$_TR_FILE" > "$_TR_EDIT"
}
arm_rows_set() {
    cp "$_TR_FILE" "$_TR_EDIT"
    _tr_child "$(_tr_fresh)" 'use toml::rows; toml_row_set "$@"' \
        "$_TR_EDIT" "$_TR_ARR" "$_TR_KEY" "$_TR_VAL" "$_TR_FIELD" "$_TR_NEW"
}

_answer_of() { "$1"; }
_edited_by() { "$1" >/dev/null; cksum < "$_TR_EDIT"; }

# _tr_rows_arm <label> <arm> -> the arm of `toml::rows`, where the module is there
_tr_rows_arm() {
    if [[ -f "$ROOT/lib/toml/rows.sh" ]]; then bench_arm "$1" "$2"
    else
        eval "$2() { printf SKIP; }"
        bench_arm "$1" "$2" 1 "no such module"
    fi
}

# _tr_cases <KB> -> both questions of the file the globals name
# A record is named by the second it was taken in, hence the waits between.
_tr_cases() {
    local rc=0
    rm -rf "$_TR_TMP/warm"
    arm_json_warm >/dev/null
    bench_case "one row of a ${1} KB array of tables found by its key, ${BENCH_REPEATS} starts per arm"
    bench_size "$1"
    bench_verify _answer_of
    bench_arm "the whole file as JSON, cold" arm_json_cold
    bench_arm "the whole file as JSON, warm" arm_json_warm
    bench_arm "awk over the lines" arm_awk_find
    _tr_rows_arm "toml_row_find" arm_rows_find
    bench_run || rc=1
    bench_reset
    sleep 1
    arm_set_warm >/dev/null
    bench_case "one field of one row of a ${1} KB array of tables set, ${BENCH_REPEATS} starts per arm"
    bench_size "$1"
    bench_verify _edited_by
    bench_arm "toml_set by the row's index, cold" arm_set_cold
    bench_arm "toml_set by the row's index, warm" arm_set_warm
    bench_arm "awk over the lines" arm_awk_set
    _tr_rows_arm "toml_row_set" arm_rows_set
    bench_run || rc=1
    bench_reset
    sleep 1
    return "$rc"
}

_tr_rc=0
if [[ -f "${2:-}" ]]; then
    _TR_FILE="$2" _TR_ARR="$3" _TR_KEY="$4" _TR_FIELD="$5"
    mapfile -t _tr_vals < <(awk -v k="$_TR_KEY = \"" \
        'index($0, k) == 1 { print substr($0, length(k) + 1, length($0) - length(k) - 1) }' "$_TR_FILE")
    _TR_AT=$(( ${#_tr_vals[@]} / 2 ))
    _TR_VAL="${_tr_vals[_TR_AT]}"
    _tr_cases "$(( $(wc -c < "$_TR_FILE") / 1000 ))" || _tr_rc=1
else
    for _tr_kb in ${2:-100 4000}; do
        _TR_FILE="$_TR_TMP/${_tr_kb}kb.toml" _TR_ARR=action _TR_KEY=key _TR_FIELD=note
        bench_tracker_toml "$(( _tr_kb * 1000 ))" "$_TR_FILE"
        _TR_AT=$(( $(grep -c '^\[\[action\]\]$' "$_TR_FILE") / 2 ))
        _TR_VAL="a_ticket_about_thing_number_${_TR_AT}_in_the_storage_part_"
        _tr_cases "$_tr_kb" || _tr_rc=1
    done
fi
exit "$_tr_rc"
