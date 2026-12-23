#!/usr/bin/env bash
# =============================================================================
# nutshell/benches/toml-json - What `toml_to_json` costs on a large file
#
# The workspace's task tracker reads about 4 MB of TOML per run, thousands of
# `[[action]]` tables of string keys and long strings. Converting that to JSON
# cost about 1.2 s per MB, which kept a port of the tracker from python blocked.
# So this bench prices the conversion on the tracker's shape at two sizes, 1 MB
# and 4 MB, on one inline table of 900 KB on one line, and on one string of 900 KB
# that is all escapes, by each way a file can take, each in a fresh process under
# `env -i` because the cost is paid once per process.
#
# **Cold and warm are different questions.** Cold is a process that has never
# seen the file's text: something reads it. Warm is a process that finds what
# an earlier process kept for the same text, `lib/toml/cache.sh`. The tracker
# runs warm nearly always and cold once per edit, so both are arms; each cold
# start gets a cache directory of its own that does not exist yet.
#
# The ways are picked by hiding tools from `deps` through `NUT_DEPS_HIDE`, the way
# the hide list is meant to be used, so the arm is the pick `toml` itself makes:
# the floor with no tool at all, awk with no reader of TOML, and what the machine
# has. An arm whose tool is absent is left out of the agreement and the timing, and
# the table says so.
#
# The file is generated here, deterministically, in the tracker's shape: an
# `[[action]]` table of six or seven string keys, a note of about 700 bytes
# written as one basic string with `\n` and `\"` escapes, and every seventh
# entry a `"""` string over several lines.
#
# The targets were stated before the work on the conversion: 4 MB under 2 s on
# the floor alone, and under 0.5 s where a tool is present, on an idle machine.
#
# Usage:
#   ./bench toml-json [repeats] [sizes in KB, "4 1000 4000 line string" by default,
#   `line` and `string` the one line and the one string]
# =============================================================================

use bench deps

BENCH_REPEATS="${1:-${BENCH_REPEATS:-3}}"
SIZES="${2:-4 1000 4000 line string}"
ROOT="$(CDPATH= cd "${BASH_SOURCE[0]%/*}/../.." && pwd)"

_TJ_TMP="$(mktemp -d "${TMPDIR:-/tmp}/nut-tomljson.XXXXXX")"
trap '[[ -n "${_TJ_TMP:-}" ]] && rm -rf "$_TJ_TMP"' EXIT
mkdir -p "$_TJ_TMP/cold"
. "$ROOT/benches/toml-json/shape.sh"


# One start of `toml_to_json` over a file, as the answer's checksum.
# <hidden tools> <cache directory> <file>
_tj_child() {
    env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" \
        XDG_CACHE_HOME="$2" NUT_DEPS_HIDE="$1" \
        bash -c '. "$1/init" || exit 1; use toml::json; toml_to_json "$2" | cksum' _ "$ROOT" "$3"
}
_tj_cold() { _tj_child "$1" "$_TJ_TMP/cold/${SRANDOM:-$RANDOM}.${RANDOM}" "$2"; }

_TJ_FILE=""
arm_floor_cold()  { _tj_cold "taplo yq awk" "$_TJ_FILE"; }
arm_awk_cold()    { _tj_cold "taplo yq" "$_TJ_FILE"; }
arm_found_cold()  { _tj_cold "" "$_TJ_FILE"; }
arm_warm()        { _tj_child "" "$_TJ_TMP/warm" "$_TJ_FILE"; }
_answer_of() { "$1"; }

_TJ_HAS_AWK=0
deps_has awk >/dev/null && _TJ_HAS_AWK=1

# _tj_declare <arm> <label> <present> <why absent>
_tj_declare() {
    if (( $3 )); then
        bench_arm "$2" "$1"
    else
        eval "$1() { printf SKIP; }"
        bench_arm "$2" "$1" 1 "$4"
    fi
}

# _tj_case <label> <file> <KB> <1 for the size the targets are for> <1 to run the floor>
_tj_case() {
    local label="$1" file="$2" kb="$3" top="$4" floor="$5" rc=0
    _TJ_FILE="$file"
    rm -rf "$_TJ_TMP/warm"
    # Kept by one start before any is timed: what a warm start finds.
    arm_warm >/dev/null
    bench_case "toml_to_json over ${label}, ${BENCH_REPEATS} starts per arm"
    bench_size "$kb"
    bench_verify _answer_of
    bench_arm "the tools here, cold"       arm_found_cold
    bench_arm "the tools here, warm"       arm_warm
    _tj_declare arm_awk_cold   "awk, cold"   "$_TJ_HAS_AWK" "no awk"
    _tj_declare arm_floor_cold "floor, cold" "$floor" "not run: a line costs the floor its square"
    if (( top )); then
        (( _TJ_HAS_AWK )) && bench_target arm_found_cold 500
        bench_target arm_warm 500
        bench_target arm_floor_cold 2000
    fi
    bench_run || rc=$?
    bench_reset
    return "$rc"
}

# Every size in kilobytes, the smallest of them the one that decides where
# `_TOML_JSON_LARGE` sits: below it a tool's start is the larger cost.
_tj_rc=0
for _tj_kb in $SIZES; do
    _tj_file="$_TJ_TMP/${_tj_kb}kb.toml"
    if [[ "$_tj_kb" == line ]]; then
        { printf 'a = {'; printf 'k%s = "value", ' {1..58000}; printf 'z = 1}\n'; } > "$_tj_file"
        _tj_case "900 KB, one inline table on one line" "$_tj_file" 900 0 0 || _tj_rc=1
        continue
    fi
    if [[ "$_tj_kb" == string ]]; then
        { printf 'a = "'; printf 'x\\n%.0s' {1..300000}; printf '"\n'; } > "$_tj_file"
        _tj_case "900 KB, one string of 300000 escapes" "$_tj_file" 900 0 0 || _tj_rc=1
        continue
    fi
    bench_tracker_toml "$(( _tj_kb * 1000 ))" "$_tj_file"
    _tj_top=0 _tj_label="${_tj_kb} KB"
    (( _tj_kb >= 4000 )) && _tj_top=1
    (( _tj_kb >= 1000 )) && _tj_label="$(( _tj_kb / 1000 )) MB"
    _tj_case "$_tj_label of tracker-shaped TOML" "$_tj_file" "$_tj_kb" "$_tj_top" 1 || _tj_rc=1
done
exit "$_tj_rc"
