#!/usr/bin/env bash
# Tests for what a script loads before its first line.
#
# `benches/start-cost` times a start and holds it to a target; these say which
# modules are there when the script's first line runs, which is the mechanism
# under the number and does not depend on the machine. A start that loads
# nothing it was not asked for is what lets a hook on every tool call be a
# nutshell script at all.
#
# Each script runs under `env -i`, so nothing the test process loaded or
# exported reaches it, and from a directory with no `nut.toml` above it unless
# the test writes one.

use test

NUT="${BASH_SOURCE[0]%/*}/../bin/nutshell"

_st_dir() {
    _ST_D="$(mktemp -d "${TMPDIR:-/tmp}/nut-startup.XXXXXX")"
    local d="$_ST_D"
    while [[ -n "$d" ]]; do
        [[ -f "$d/nut.toml" ]] && { rm -rf "$_ST_D"; skip "a nut.toml sits above ${TMPDIR:-/tmp}"; return 1; }
        d="${d%/*}"
    done
    return 0
}

# _st_run <script body> -> what the script printed, run by the interpreter
_st_run() {
    printf '#!/usr/bin/env nutshell\n%s\n' "$1" > "$_ST_D/s.sh"
    env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" \
        XDG_CACHE_HOME="$_ST_D/cache" "$NUT" "$_ST_D/s.sh" 2>&1
}

#[test]
it_loads_no_module_for_a_script_that_asks_for_none() {
    _st_dir || return 0
    local out; out="$(_st_run 'printf "[%s]" "$(nutshell_modules | tr "\n" " ")"')"
    rm -rf "$_ST_D"
    assert_eq "$out" "[]"
}

#[test]
it_loads_neither_extern_nor_log_for_a_script_beside_an_unpinned_manifest() {
    # The interpreter reads the manifest for an engine pin. Where there is none
    # it needs neither the mirror nor anything to warn with.
    _st_dir || return 0
    printf '[package]\nname = "x"\nversion = "0.1.0"\n' > "$_ST_D/nut.toml"
    local out
    out="$(_st_run 'nutshell_loaded extern && printf extern; nutshell_loaded log && printf log; printf done')"
    rm -rf "$_ST_D"
    assert_eq "$out" "done"
}

#[test]
it_runs_a_script_that_asks_for_a_module_after_loading_none() {
    # The positive control: a start that loads nothing still gives the script
    # everything it asks for.
    _st_dir || return 0
    local out; out="$(_st_run 'use log string; str_upper ok')"
    rm -rf "$_ST_D"
    assert_eq "$out" "OK"
}

# --- what was there before the interpreter stopped loading it -------------------
#
# The interpreter used to load `extern` and `log` before every script, and so
# everything they load. A script that called `log_info` with no `use` worked,
# and still does: each such function is a stub that loads its module on the
# first call, so a script that calls none of them loads nothing.

#[test]
it_logs_from_a_script_that_asked_for_no_module() {
    _st_dir || return 0
    local out; out="$(_st_run 'log_info hello')"
    rm -rf "$_ST_D"
    assert_eq "$out" "[INFO] hello"
}

#[test]
it_logs_from_a_capture_in_a_script_that_asked_for_no_module() {
    _st_dir || return 0
    local out; out="$(_st_run 'x="$(log_info hello 2>&1)"; printf "<%s>" "$x"')"
    rm -rf "$_ST_D"
    assert_eq "$out" "<[INFO] hello>"
}

#[test]
it_asks_deps_after_asking_only_for_toml() {
    _st_dir || return 0
    local out
    out="$(_st_run 'use toml; deps_has bash && printf yes; is_truthy true && printf " truthy"')"
    rm -rf "$_ST_D"
    assert_eq "$out" "yes truthy"
}

#[test]
it_asks_deps_from_a_capture_after_asking_only_for_toml() {
    _st_dir || return 0
    local out
    out="$(_st_run 'use toml; printf "<%s>" "$(deps_has bash && printf yes; is_truthy 1 && printf " truthy")"')"
    rm -rf "$_ST_D"
    assert_eq "$out" "<yes truthy>"
}

#[test]
it_still_loads_nothing_for_a_script_that_calls_none_of_them() {
    # What the stubs cost: they are there, and no module is.
    _st_dir || return 0
    local out
    out="$(_st_run 'declare -F log_info >/dev/null && printf "stub "; printf "[%s]" "$(nutshell_modules | tr "\n" " ")"')"
    rm -rf "$_ST_D"
    assert_eq "$out" "stub []"
}

#[test]
it_defines_each_stubbed_function_in_the_module_the_stub_names() {
    # A stub naming the wrong module, or a function its module no longer has,
    # would stop at the guard at the first call. Each row is checked in a bash
    # that loaded only that module.
    local table="${NUT%/bin/nutshell}/prelude.nut" init="${NUT%/bin/nutshell}/init"
    local name mod fns bad="" listed want
    [[ -r "$table" ]] || { assert_eq "missing" "$table"; return 0; }
    while read mod fns; do
        case "$mod" in ""|"#"*) continue ;; esac
        for name in $fns; do
            env -i PATH="$PATH" HOME="$HOME" bash -c '. "$1" || exit 1; use "$2" >/dev/null 2>&1; declare -F "$3" >/dev/null' \
                _ "$init" "$mod" "$name" || bad+=" $name($mod)"
        done
    done < "$table"
    assert_eq "$bad" ""
    # The table names exactly the public functions `use extern log` defines,
    # which is what the interpreter loaded before every script on dev: those
    # a bash has after the `use` and did not have after `init` alone.
    local tmp; tmp="$(mktemp -d)"
    listed="$(while read mod fns; do
        case "$mod" in ""|"#"*) continue ;; esac
        printf "%s\n" $fns
    done < "$table" | LC_ALL=C sort)"
    want="$(env -i PATH="$PATH" HOME="$HOME" bash -c '. "$1" || exit 1
        declare -F > "$2.a"; use extern log >/dev/null 2>&1; declare -F > "$2.b"
        LC_ALL=C comm -13 <(LC_ALL=C sort "$2.a") <(LC_ALL=C sort "$2.b") | sed "s/^declare -f //" | grep -v "^_"
        rm -f "$2.a" "$2.b"' _ "$init" "$tmp/f")"
    rm -rf "$tmp"
    assert_eq "$listed" "$want"
    assert_contains "$listed" "log_warn"
}

#[test]
it_keeps_a_function_the_script_defined_over_a_later_use_of_its_module() {
    # On dev, where the interpreter loaded `log` and `extern` first, this
    # printed `my own warn` three times: the later `use`s loaded nothing.
    _st_dir || return 0
    local out
    out="$(_st_run 'log_warn() { printf "my own warn\n"; }
log_warn x
use log
log_warn x
use extern
log_warn x')"
    rm -rf "$_ST_D"
    assert_eq "$out" "$(printf 'my own warn\nmy own warn\nmy own warn')"
}

#[test]
it_replaces_the_stubs_of_a_module_beside_a_function_the_script_kept() {
    # Only the function the script wrote is kept: the module's other stubs give
    # way to the real functions.
    _st_dir || return 0
    local out
    out="$(_st_run 'log_warn() { printf "mine\n"; }
use log
log_warn x
case "$(declare -f log_info)" in *_nut_prelude*) printf "stub\n" ;; *) printf "real\n" ;; esac
log_info hi')"
    rm -rf "$_ST_D"
    assert_eq "$out" "$(printf 'mine\nreal\n[INFO] hi')"
}

#[test]
it_keeps_a_function_defined_before_the_interpreter_is_sourced() {
    local out
    out="$(env -i PATH="$PATH" HOME="$HOME" bash -c 'log_warn() { printf "mine\n"; }; source "$1" >/dev/null 2>&1; log_warn x' _ "$NUT")"
    assert_eq "$out" "mine"
}

#[test]
it_says_a_stub_whose_module_did_not_define_it() {
    # A stub made again after its module loaded: the `use` loads nothing, and
    # the guard stops the stub calling itself.
    local out rc
    out="$(env -i PATH="$PATH" HOME="$HOME" bash -c 'source "$1" >/dev/null 2>&1; use log; unset -f log_warn; _nut_prelude_stubs; log_warn x' _ "$NUT" 2>&1)"; rc=$?
    assert_eq "$rc" "1"
    assert_eq "$out" "[ERROR] log_warn: use log loaded but did not define it"
}

#[test]
it_runs_a_stub_inside_a_subshell_and_leaves_the_parent_unloaded() {
    _st_dir || return 0
    local out
    out="$(_st_run '( log_info hi )
nutshell_loaded log && printf "loaded\n" || printf "not loaded\n"')"
    rm -rf "$_ST_D"
    assert_eq "$out" "$(printf '[INFO] hi\nnot loaded')"
}

#[test]
it_loads_once_in_the_script_a_module_whose_stub_opens_a_capture() {
    # A stub called in `$(...)` loads its module in the subshell, and that is
    # lost with it; where the script's own text opens a `$(` with a function
    # of the table, the module is loaded before the script runs.
    _st_dir || return 0
    local out
    out="$(_st_run 'nutshell_loaded fs && printf "before "
for p in /a/b /c/d; do x="$( fs_basename "$p")"; printf "%s " "$x"; done
nutshell_loaded fs && printf "fs"')"
    rm -rf "$_ST_D"
    assert_eq "$out" "before b d fs"
}

#[test]
it_loads_nothing_ahead_for_a_capture_of_a_function_not_in_the_table() {
    _st_dir || return 0
    local out
    out="$(_st_run 'x="$(printf fs_basename)"; y="$(echo log_info)"; printf "[%s]" "$(nutshell_modules | tr "\n" " ")"')"
    rm -rf "$_ST_D"
    assert_eq "$out" "[]"
}

#[test]
it_keeps_a_function_the_script_defines_over_one_loaded_ahead() {
    _st_dir || return 0
    local out
    out="$(_st_run 'fs_basename() { printf "mine"; }
printf "%s\n" "$(fs_basename /a/b)"')"
    rm -rf "$_ST_D"
    assert_eq "$out" "mine"
}

#[test]
it_keeps_a_function_the_script_defined_in_each_spelling_over_a_later_use() {
    _st_dir || return 0
    local out
    out="$(_st_run 'function log_warn { printf "warn\n"; }
log_error () { printf "error\n"; }
function log_info() { printf "info\n"; }
use log
log_warn x; log_error x; log_info x')"
    rm -rf "$_ST_D"
    assert_eq "$out" "$(printf 'warn\nerror\ninfo')"
}

#[test]
it_starts_with_home_unset() {
    # Some hook runners start a child with no HOME. What needs it, the kept
    # trees of the toml reader, is off, and nothing says so unasked.
    _st_dir || return 0
    printf '#!/usr/bin/env nutshell\nuse json toml\nprintf "a = 1\\n" > "%s/f.toml"\ntoml_get "%s/f.toml" a\njson_get "{\\"b\\":2}" b\nprintf ok\n' "$_ST_D" "$_ST_D" > "$_ST_D/s.sh"
    local out
    out="$(env -i PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" "$NUT" "$_ST_D/s.sh" 2>&1)"
    rm -rf "$_ST_D"
    assert_eq "$out" "$(printf '1\n2\nok')"
}

#[test]
it_says_there_is_no_cache_directory_with_home_unset_only_when_asked() {
    _st_dir || return 0
    printf '#!/usr/bin/env nutshell\nuse xdg\nprintf "start\\n"\nxdg_cache_home || printf "refused\\n"\nXDG_CACHE_HOME=/c xdg_cache_home\n' > "$_ST_D/s.sh"
    local out
    out="$(env -i PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" "$NUT" "$_ST_D/s.sh" 2>&1)"
    rm -rf "$_ST_D"
    assert_eq "$out" "$(printf 'start\nxdg: HOME is not set, so there is no XDG_CACHE_HOME directory\nrefused\n/c')"
}

#[test]
it_lists_loaded_modules_by_the_names_a_use_takes() {
    # One line a file, by a name and not by its path or by the key a table has.
    local d out; d="$(mktemp -d)"
    mkdir -p "$d/unit/lib"
    printf '[package]\nname = "unit"\nversion = "0.1.0"\n' > "$d/unit/nut.toml"
    printf 'guard lib/guard.sh\nouter lib/outer.sh\n' > "$d/unit/lib.nut"
    printf 'guard_ok() { :; }\n' > "$d/unit/lib/guard.sh"
    printf 'use super::guard\n' > "$d/unit/lib/outer.sh"
    printf 'use os toml super::outer\nuse super::os 2>/dev/null\ntoml_has "$1" package.name\nnutshell_modules\n' > "$d/unit/s.sh"
    out="$(XDG_CACHE_HOME="$d/cache" "$NUT" "$d/unit/s.sh" "$d/unit/nut.toml")"
    assert_contains $'\n'"$out"$'\n' $'\nos\n'
    assert_contains $'\n'"$out"$'\n' $'\ntoml\n'
    # Reached as `super::` from inside nutshell, and named as its manifest does.
    assert_contains $'\n'"$out"$'\n' $'\ntoml::cache\n'
    # Another unit's own, which no bare name reaches.
    assert_contains $'\n'"$out"$'\n' $'\nsuper::guard\n'
    assert_contains $'\n'"$out"$'\n' $'\nsuper::outer\n'
    assert_not_contains "$out" "/"
    assert_eq "$out" "$(printf '%s\n' "$out" | sort -u)"
    assert_eq "$(bash -c 'set -euo pipefail; . "$1/init"; use os; nutshell_modules; echo reached' _ "$NUTSHELL_ROOT")" $'os\nreached'
    rm -rf "$d"
}

#[test]
it_keeps_a_function_a_sourced_file_defines_over_a_later_use() {
    # The script's own text does not hold the definition, only what brings it
    # in: a file it sources, a module of its unit, or an `eval`.
    _st_dir || return 0
    printf '[package]\nname = "u"\nversion = "0.1.0"\n' > "$_ST_D/nut.toml"
    printf 'mine lib/mine.sh\n' > "$_ST_D/lib.nut"
    mkdir "$_ST_D/lib"
    printf 'log_warn() { printf "mine\\n"; }\n' > "$_ST_D/lib/mine.sh"
    local how out
    for how in '. "${NUTSHELL_SCRIPT_DIR}/lib/mine.sh"' 'if :; then source "${NUTSHELL_SCRIPT_DIR}/lib/mine.sh"; fi' \
        ':;. "${NUTSHELL_SCRIPT_DIR}/lib/mine.sh"' 'use super::mine' 'eval "log_warn() { printf \"mine\\n\"; }"'; do
        out="$(_st_run "$how"$'\nuse log\nlog_warn x\nlog_info y')"
        assert_eq "$out" $'mine\n[INFO] y' "$how"
    done
    # Brought in after the module, it is over it as it always was.
    out="$(_st_run $'use log\n. "${NUTSHELL_SCRIPT_DIR}/lib/mine.sh"\nuse fs\nlog_warn x')"
    assert_eq "$out" "mine"
    rm -rf "$_ST_D"
}

#[test]
it_loads_once_a_module_whose_stub_a_capture_calls_later_on() {
    _st_dir || return 0
    local text out
    while IFS= read -r text; do
        [ -n "$text" ] || continue
        printf -v text '%b' "$text"
        out="$(_st_run 'nutshell_loaded fs && printf "before "'$'\n'"$text")"
        assert_eq "$out" "before b" "$text"
    done <<'CASES'
x="$(printf /a/b | { read -r p; fs_basename "$p"; })"; printf "%s" "$x"
x="$(printf '' ; fs_basename /a/b)"; printf "%s" "$x"
x="$(true &&\nfs_basename /a/b)"; printf "%s" "$x"
x="$(p="$(printf /a/b)"; fs_basename "$p")"; printf "%s" "$x"
x="$(if fs_exists /; then printf b; fi)"; printf "%s" "$x"
x="$( (true); ! fs_exists / || printf b)"; printf "%s" "$x"
CASES
    # A name that is an argument there, or a call outside, loads nothing.
    while IFS= read -r text; do
        [ -n "$text" ] || continue
        out="$(_st_run "$text"$'\nprintf "[%s]" "$(nutshell_modules | tr "\\n" " ")"')"
        assert_eq "$out" "[]" "$text"
    done <<'CASES'
x="$(printf fs_basename; echo log_info)"
x="$(echo a)"; false && fs_basename /a
x="$(echo "$(echo a) fs_basename" b)"; false && fs_exists /
CASES
    rm -rf "$_ST_D"
}

#[test]
it_loads_no_module_beside_a_manifest_that_pins_no_engine() {
    # One read of the manifest says that it holds no pin. One that names the key in
    # a comment is asked about through the module.
    _st_dir || return 0
    printf '[package]\nname = "x"\n[deps.paths]\nsed = "/nowhere"\n' > "$_ST_D/nut.toml"
    assert_eq "$(_st_run 'printf "[%s]" "$(nutshell_modules)"')" "[]"
    printf '# no nutshell_branch here\n[package]\nname = "x"\n' > "$_ST_D/nut.toml"
    assert_contains "$(_st_run 'printf "[%s]" "$(nutshell_modules)"')" "toml"
    rm -rf "$_ST_D"
}

#[test]
it_starts_a_long_script_in_a_time_that_does_not_grow_with_it() {
    # Only the beginning of the text is read for what it defines. What is past it
    # is the script's own all the same: a later `use` does not go over it.
    _st_dir || return 0
    local long out t0 i
    long="$(for i in {1..20000}; do printf 'f_%s() { x="$(true)"; }\n' "$i"; done)"
    out="$(_st_run "$long"$'\nlog_warn() { printf "mine "; }\nuse log\nlog_warn x\nprintf done')"
    assert_eq "$out" "mine done"
    # Against the same text read by bash alone, which parses it as well.
    printf '%s\n' "$long" > "$_ST_D/plain.sh"
    t0="${EPOCHREALTIME/./}"; bash "$_ST_D/plain.sh"; i=$(( ${EPOCHREALTIME/./} - t0 ))
    t0="${EPOCHREALTIME/./}"; _st_run "$long" >/dev/null; out=$(( ${EPOCHREALTIME/./} - t0 ))
    assert_ok test "$out" -lt "$(( i * 2 + 300000 ))"
    rm -rf "$_ST_D"
}

#[test]
it_reads_a_name_in_a_comment_a_string_or_a_text_for_no_more_than_a_name() {
    # What the text only mentions neither replaces a function nor breaks a start.
    _st_dir || return 0
    local out
    out="$(_st_run $'# log_warn() is described here, and $(fs_basename x) too\nx="log_error() {"\n: <<\'T\'\nlog_info() { nothing\nT\nlog_warn a\nlog_error b\nlog_info c')"
    assert_eq "$out" $'[WARN] a\n[ERROR] b\n[INFO] c'
    # Bytes that are no UTF-8, and a NUL, which bash drops from a script.
    printf '#!/usr/bin/env nutshell\n# \xff\xfe ( \x00 (\nprintf ok\nlog_warn x\n' > "$_ST_D/b.sh"
    assert_eq "$("$NUT" "$_ST_D/b.sh" 2>&1)" 'ok[WARN] x'
    rm -rf "$_ST_D"
}
