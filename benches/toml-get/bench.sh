#!/usr/bin/env bash
# =============================================================================
# nutshell/benches/toml-get - What reading one key after another costs
#
# `$(toml_get file key)` is the usual spelling, and a command substitution is a
# process: the reader it picked, the tree it made and the kept trees it checked
# are gone with it. So twenty reads of one file are priced in command
# substitutions, in one shell, and in twenty processes that each start from
# nothing, over a manifest and over the two readers `toml` most often picks.
#
# **Cold and warm.** Cold is a cache directory that does not exist yet, so the
# first read of the arm makes what the other nineteen find. Warm is one an
# earlier process has already filled, `lib/toml/cache.sh`.
#
# Two files in turn is the shape of a check that reads the project's manifest and
# falls back to its own: the shell holds one tree at a time, so every read there
# puts a kept one back in place.
#
# The readers are picked by hiding the others from `deps` through
# `NUT_DEPS_HIDE`. An arm whose tool is absent is left out and the table says so.
#
# Usage:
#   ./bench toml-get [repeats]
# =============================================================================

use bench deps

BENCH_REPEATS="${1:-${BENCH_REPEATS:-5}}"
ROOT="$(CDPATH= cd "${BASH_SOURCE[0]%/*}/../.." && pwd)"

_TG_TMP="$(mktemp -d "${TMPDIR:-/tmp}/nut-tomlget.XXXXXX")"
trap '[[ -n "${_TG_TMP:-}" ]] && rm -rf "$_TG_TMP"' EXIT
mkdir -p "$_TG_TMP/cold"

# Copies, so nothing a process reads for its own pins is one of them.
cp "$ROOT/nut.toml" "$_TG_TMP/a.toml"
cp "$ROOT/nut.toml" "$_TG_TMP/b.toml"

# <hidden tools> <cache directory> <script>, the script with `$a` and `$b` the files
_tg_child() {
    env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" \
        XDG_CACHE_HOME="$2" NUT_DEPS_HIDE="$1" \
        bash -c '. "$1/init" || exit 1; use toml; a="$2/a.toml"; b="$2/b.toml"; eval "$3"' _ "$ROOT" "$_TG_TMP" "$3"
}

_TG_SUB='for (( i = 0; i < 20; i++ )); do v="$(toml_get "$a" package.name)"; done; printf "%s" "$v"'
_TG_ONE='for (( i = 0; i < 20; i++ )); do toml_get "$a" package.name >/dev/null; done; toml_get "$a" package.name'
_TG_TWO='for (( i = 0; i < 10; i++ )); do toml_get "$a" package.name >/dev/null; toml_get "$b" package.name >/dev/null; done; toml_get "$a" package.name'

_tg_cold() { _tg_child "$1" "$_TG_TMP/cold/${SRANDOM:-$RANDOM}.${RANDOM}" "$2"; }
_tg_warm() { _tg_child "$1" "$_TG_TMP/warm" "$2"; }
_tg_starts() { local i; for (( i = 0; i < 20; i++ )); do v="$(_tg_warm "$1" 'toml_get "$a" package.name')"; done; printf '%s' "$v"; }

arm_floor_sub_cold() { _tg_cold "taplo yq" "$_TG_SUB"; }
arm_floor_sub_warm() { _tg_warm "taplo yq" "$_TG_SUB"; }
arm_floor_one()      { _tg_warm "taplo yq" "$_TG_ONE"; }
arm_floor_two()      { _tg_warm "taplo yq" "$_TG_TWO"; }
arm_floor_starts()   { _tg_starts "taplo yq"; }
arm_taplo_sub_cold() { _tg_cold "yq" "$_TG_SUB"; }
arm_taplo_sub_warm() { _tg_warm "yq" "$_TG_SUB"; }
arm_taplo_one()      { _tg_warm "yq" "$_TG_ONE"; }
arm_taplo_two()      { _tg_warm "yq" "$_TG_TWO"; }
arm_taplo_starts()   { _tg_starts "yq"; }
_answer_of() { "$1"; }

_TG_HAS_TAPLO=0
{ deps_has taplo >/dev/null && [[ "$(deps_variant taplo)" == taplo ]]; } && _TG_HAS_TAPLO=1

# _tg_case <reader> <hidden tools>
_tg_case() {
    local r="$1" rc=0
    rm -rf "$_TG_TMP/warm"
    _tg_warm "$2" 'toml_get "$a" package.name; toml_get "$b" package.name' >/dev/null
    bench_case "twenty reads of one key of a manifest, ${r}, ${BENCH_REPEATS} runs per arm"
    bench_size 20
    bench_verify _answer_of
    bench_arm "${r}, command substitutions, cold" "arm_${r}_sub_cold"
    bench_arm "${r}, command substitutions, warm" "arm_${r}_sub_warm"
    bench_arm "${r}, one shell"                   "arm_${r}_one"
    bench_arm "${r}, one shell, two files in turn" "arm_${r}_two"
    bench_arm "${r}, twenty processes, warm"      "arm_${r}_starts"
    bench_run || rc=$?
    bench_reset
    return "$rc"
}

_tg_rc=0
_tg_case floor "taplo yq" || _tg_rc=1
if (( _TG_HAS_TAPLO )); then
    _tg_case taplo yq || _tg_rc=1
else
    printf 'no taplo: its arms are left out\n'
fi
exit "$_tg_rc"
