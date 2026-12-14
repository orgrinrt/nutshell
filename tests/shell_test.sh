#!/usr/bin/env bash
# Tests for finding a bash the library can run on, and for the floor under a
# bash older than that.
#
# A script is started by whatever `env bash` gives, and on some machines that
# is a bash 3. The interpreter has to end up under a bash with what the library
# needs, found by asking each candidate for those features, or say in one line
# that there is none. The floor modules have to load under such a bash exactly
# as they load under a POSIX shell, since it sets `BASH_VERSION` and a module
# that takes that for "a modern bash" runs code it cannot parse.
#
# The shell that lacks the features is `NUT_TEST_OLD_BASH` where it is set (a
# real bash 3, which is the case that matters), else `dash`. The tests that
# only an old bash can show are skipped without one.

use test

_SH_ROOT="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)"

# A shell lacking the features, as a path; empty where there is none.
_sh_old() {
    if [[ -n "${NUT_TEST_OLD_BASH:-}" ]]; then printf '%s' "$NUT_TEST_OLD_BASH"; return 0; fi
    command -v dash 2>/dev/null
}

# Every file a test makes goes under one directory of its own, made on first
# use and taken by `_sh_end`, so a run leaves nothing behind.
_sh_dir() {
    [[ -n "${_SH_T:-}" && -d "$_SH_T" ]] || _SH_T="$(mktemp -d "${TMPDIR:-/tmp}/nutshell-shell.XXXXXX")" || return 1
    printf '%s' "$_SH_T"
}
_sh_end() { [[ -n "${_SH_T:-}" ]] && rm -rf "$_SH_T"; _SH_T=""; }
# Made in the test's own shell: the helpers run in substitutions, and a directory
# one of them made would be known to nothing after it.
_sh_begin() { _sh_end; _SH_T="$(mktemp -d "${TMPDIR:-/tmp}/nutshell-shell.XXXXXX")"; }

# A PATH standing in for this one, with `bash` and `sh` as the shell lacking
# the features and `nutshell` as this checkout's, first: a directory of this
# PATH holding none of those three, nor any command named to leave out, is kept
# as it is and in its place, and one holding any is replaced there by a
# directory of links to the rest of its commands. Its order is this PATH's, so
# a command that runs the next of its name on PATH, found after its own
# directory, still finds one.
# Usage: p="$(_sh_path [<command to leave out>...])"; PATH="$p" ...
_sh_path() {
    local d dir f n i=0 out x drop=" bash sh nutshell $* " own
    d="$(_sh_dir)/path"; for x in "$@"; do d="$d-$x"; done
    [[ -f "$d/PATH" ]] && { cat "$d/PATH"; return 0; }
    mkdir -p "$d/0" || return 1
    ln -s "$(_sh_old)" "$d/0/bash"
    ln -s "$(_sh_old)" "$d/0/sh"
    ln -s "$_SH_ROOT/bin/nutshell" "$d/0/nutshell"
    out="$d/0"
    local IFS=:
    for dir in $PATH; do
        [[ -d "$dir" ]] || continue
        own=""
        for x in bash sh nutshell "$@"; do [[ -e "$dir/$x" ]] && own=1; done
        [[ -z "$own" ]] && { out="$out:$dir"; continue; }
        i=$((i + 1))
        mkdir -p "$d/$i" || return 1
        for f in "$dir"/*; do
            n="${f##*/}"
            [[ "$drop" == *" $n "* ]] && continue
            [[ -x "$f" && ! -d "$f" ]] && ln -s "$f" "$d/$i/$n"
        done
        out="$out:$d/$i"
    done
    printf '%s' "$out" > "$d/PATH"
    printf '%s' "$out"
}

# A directory holding only a `bash` that is the given shell.
_sh_place() {
    local d; d="$(mktemp -d "$(_sh_dir)/place.XXXXXX")" || return 1
    [[ -n "${1:-}" ]] && ln -s "$1" "$d/bash"
    printf '%s' "$d"
}

# A directory holding only a `bash` that is a script with the given body.
_sh_impostor() {
    local d; d="$(mktemp -d "$(_sh_dir)/impostor.XXXXXX")" || return 1
    printf '#!/bin/sh\n%s\n' "$1" > "$d/bash"; chmod +x "$d/bash"
    printf '%s' "$d"
}

# What a sleeping impostor started, stopped: its body leaves the pid of what it
# started beside it, `<dir>/bash.pid`, and nothing of a test outlives it.
_sh_reap() { [[ -f "$1/bash.pid" ]] && kill -s KILL "$(cat "$1/bash.pid")" 2>/dev/null; return 0; }

_sh_script() {
    local f; f="$(mktemp "$(_sh_dir)/script.XXXXXX")" || return 1
    printf '#!/usr/bin/env nutshell\n%s\n' "$1" > "$f"
    chmod +x "$f"
    printf '%s' "$f"
}

#[test]
# The PATH the tests stand in keeps a command that runs the next of its name on
# PATH, found after its own directory, working: `rm` can be such a command, and
# the interpreter's probe calls it.
it_keeps_a_command_that_runs_the_next_of_its_name_on_the_stand_in_path() {
    local old w r p out
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    w="$(_sh_place)"; r="$(_sh_place "$old")"
    printf '%s\n' '#!/bin/sh' 'left="$PATH:" seen=' \
        'while [ -n "$left" ]; do d="${left%%:*}"; left="${left#*:}"' \
        '  if [ -n "$seen" ] && [ -x "$d/ns-next" ]; then exec "$d/ns-next"; fi' \
        '  [ "$d/ns-next" -ef "$0" ] && seen=1' \
        'done' 'echo "ns-next: none after $0" >&2; exit 127' > "$w/ns-next"
    printf '#!/bin/sh\necho real\n' > "$r/ns-next"
    chmod +x "$w/ns-next" "$r/ns-next"
    p="$(PATH="$w:$r:$PATH" _sh_path)"
    out="$(PATH="$p" ns-next 2>&1)"
    assert_eq "$out" "real"
    out="$(PATH="$p" command -v bash)"
    assert_eq "$out" "$(_sh_dir)/path/0/bash" "the first bash is the old shell"
    _sh_end
}

#[test]
# Started under a shell without the features, the interpreter finds a bash that
# has them and runs the script under it.
it_runs_a_script_under_a_found_bash_when_started_under_an_old_one() {
    local old p good s out
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; good="$(_sh_place "$BASH")"
    s="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    out="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PLACES="$good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}"
    _sh_end
}

#[test]
# Every place is looked in, not the list taken as one directory: the bash that
# can run it sits in the last of three.
it_looks_in_each_of_several_places() {
    local old p good e1 e2 s out
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; good="$(_sh_place "$BASH")"; e1="$(_sh_place)"; e2="$(_sh_place "$old")"
    s="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    out="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PLACES="$e1 $e2 $good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}"
    _sh_end
}

#[test]
# A script a found bash starts through its shebang, with only the old bash on
# PATH and nowhere else to look, runs under the bash its parent found.
it_carries_the_found_bash_to_a_child_script() {
    local old p good empty child s out
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; good="$(_sh_place "$BASH")"; empty="$(_sh_place)"
    child="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    s="$(_sh_script "NUT_SHELL_PLACES=$empty \"$child\"")"
    out="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PLACES="$good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}"
    _sh_end
}

#[test]
# With no bash that has the features anywhere it looks, one line on standard
# error that says what is missing, and exit 1, never a run under the old shell.
it_says_in_one_line_what_is_missing_when_no_bash_is_found() {
    local old p empty s err rc
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; empty="$(_sh_place)"
    s="$(_sh_script 'echo ran')"
    err="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PLACES="$empty" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1 >/dev/null)"; rc=$?
    assert_eq "$rc" "1"
    assert_eq "$(printf '%s\n' "$err" | wc -l | tr -d ' ')" "1" "one line: [$err]"
    assert_contains "$err" "bash 4.3"
    # With no places to look in, the line names none rather than an empty list.
    err="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PLACES= "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1 >/dev/null)"
    assert_contains "$err" "on PATH: install one"
    _sh_end
}

#[test]
# A candidate is asked for the features, not taken by its name: a `bash` that
# is an old shell comes first and is passed over for the one after it.
it_passes_over_a_bash_named_candidate_that_lacks_the_features() {
    local old p fake good s out
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; fake="$(_sh_place "$old")"; good="$(_sh_place "$BASH")"
    s="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    out="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PLACES="$fake $good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}"
    _sh_end
}

#[test]
# A candidate that exits 0 without running the probe is no bash: one that does
# nothing, and one that prints and exits 0, each first, are passed over, on the
# places as much as named in NUTSHELL_BASH.
it_passes_over_a_candidate_that_exits_zero_without_running_the_probe() {
    local old p good t1 t2 s out
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; good="$(_sh_place "$BASH")"
    t1="$(_sh_impostor 'exit 0')"; t2="$(_sh_impostor 'echo hello; exit 0')"
    s="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    out="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PLACES="$t1 $t2 $good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}" "an impostor on the places was taken"
    out="$(PATH="$p" NUTSHELL_BASH="$t2/bash" NUT_SHELL_PLACES="$good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}" "an impostor in NUTSHELL_BASH was taken"
    _sh_end
}

#[test]
# Where no temporary file can be made, the candidates are still asked, and the
# one that has the features is taken: a failure of the finder's own tools is
# not an answer from a candidate.
it_asks_the_candidates_where_no_temporary_file_can_be_made() {
    local old p good s out
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    good="$(_sh_place "$BASH")"
    s="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    p="$(_sh_path)"
    out="$(env -u NUTSHELL_BASH PATH="$p" TMPDIR="$(_sh_dir)/none" NUT_SHELL_PLACES="$good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}" "TMPDIR not there"
    p="$(_sh_path mktemp)"
    out="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PLACES="$good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}" "no mktemp on PATH"
    _sh_end
}

#[test]
# With no `rm` on PATH the candidates are asked all the same, and nothing is
# said about it, and the probe leaves no file behind for want of one.
it_asks_the_candidates_with_no_rm_and_says_nothing_of_it() {
    local old p good s out t
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path rm)"; good="$(_sh_place "$BASH")"
    s="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    t="$(_sh_dir)/tmp"; mkdir -p "$t"
    out="$(env -u NUTSHELL_BASH PATH="$p" TMPDIR="$t" NUT_SHELL_PLACES="$good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}"
    assert_eq "$(ls -A "$t")" "" "files left in TMPDIR"
    _sh_end
}

# How many processes hold the given mark in their environment, read by one
# route: `proc` reads /proc, `ps-E` asks a BSD `ps` (macOS, FreeBSD) with `-E`,
# `ps-e` asks a procps `ps` with its `e` modifier. Returns 1 where the route
# cannot be taken here. `ps` is read into a variable before it is searched, so
# the search's own command line, which holds the mark, is never in what it reads.
_sh_tagged() {
    local route="$1" tag="$2" out
    case "$route" in
        proc) [[ -r /proc/$$/environ ]] || return 1
              grep -lsa -- "$tag" /proc/[0-9]*/environ | wc -l | tr -d ' '; return 0 ;;
        ps-E) out="$(ps -A -E -ww -o command 2>&1)" || return 1 ;;
        ps-e) out="$(ps -A -ww -o command e 2>&1)" || return 1 ;;
    esac
    printf '%s\n' "$out" | grep -c -- "$tag"
    return 0
}

# Nothing of a run is left running once it has ended: not the timer beside a
# probe, however soon a candidate answers, and a run of candidates that fail at
# once gives the timer the least time to be ready. Every process the run starts
# carries a mark in its environment, and none holds it two seconds after. The
# route is first shown to see a marked process at all, so a route that sees
# nothing is said and skipped, never taken for an empty count.
_sh_nothing_left() {
    local route="$1" old p good s out fast i tag ctl left
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_tagged "$route" x >/dev/null || { skip "$2"; return 0; }
    ctl="NUT_SHELL_TEST_SEEN=$$.$RANDOM"
    env "$ctl" sleep 5 &
    i=$!
    sleep 1
    left="$(_sh_tagged "$route" "$ctl")"
    kill "$i" 2>/dev/null; wait "$i" 2>/dev/null
    [[ "$left" == 1 ]] || { skip "$2: it did not see a process it was shown, got [$left]"; return 0; }
    _sh_begin
    p="$(_sh_path)"; good="$(_sh_place "$BASH")"
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do fast="${fast:+$fast }$(_sh_impostor "exit 1")"; done
    s="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    tag="NUT_SHELL_TEST_RUN=$$.$RANDOM"
    out="$(env -u NUTSHELL_BASH "$tag" PATH="$p" NUT_SHELL_PROBE_S=600 NUT_SHELL_PLACES="$fast $good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}"
    sleep 2
    left="$(_sh_tagged "$route" "$tag")"
    assert_eq "$left" "0" "processes of the run still running, read by $route"
    _sh_end
}

#[test]
# Nothing of a run is left running, read from /proc.
it_leaves_nothing_running_after_a_probe() {
    _sh_nothing_left proc "no /proc to read the environments from"
}

#[test]
# Nothing of a run is left running, read by a BSD `ps -E`: the route on macOS,
# which has no /proc.
it_leaves_nothing_running_after_a_probe_read_by_bsd_ps() {
    _sh_nothing_left ps-E "this ps has no -E, so what a BSD ps shows is not checked here"
}

#[test]
# Nothing of a run is left running, read by a procps `ps` and its `e`.
it_leaves_nothing_running_after_a_probe_read_by_procps_ps() {
    _sh_nothing_left ps-e "this ps takes no e modifier, so what a procps ps shows is not checked here"
}

#[test]
# A candidate that does not answer is given up on after NUT_SHELL_PROBE_S
# seconds, and the next one is asked.
it_gives_up_on_a_candidate_that_does_not_answer() {
    local old p good slow s out t0
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; good="$(_sh_place "$BASH")"; slow="$(_sh_impostor 'sleep 60 & echo $! > "$0.pid"; wait')"
    s="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    t0=$SECONDS
    out="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PROBE_S=1 NUT_SHELL_PLACES="$slow $good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}"
    (( SECONDS - t0 < 20 )); assert_eq "$?" "0" "the probe waited $(( SECONDS - t0 ))s on a candidate that never answers"
    _sh_reap "$slow"
    _sh_end
}


#[test]
# A candidate that does not answer is given up on whatever the finder can make
# around it: with no temporary file to be had, a hung candidate that has started
# a child of its own is not waited out for as long as that child runs.
it_gives_up_on_a_hung_candidate_with_a_child_where_no_temporary_file_can_be_made() {
    local old p good slow s out t0
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    good="$(_sh_place "$BASH")"; slow="$(_sh_impostor 'sleep 60 & echo $! > "$0.pid"; wait')"
    s="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    p="$(_sh_path)"
    t0=$SECONDS
    out="$(env -u NUTSHELL_BASH PATH="$p" TMPDIR="$(_sh_dir)/none" NUT_SHELL_PROBE_S=1 NUT_SHELL_PLACES="$slow $good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}" "TMPDIR not there"
    (( SECONDS - t0 < 20 )); assert_eq "$?" "0" "TMPDIR not there: waited $(( SECONDS - t0 ))s on the child of a candidate that never answers"
    _sh_reap "$slow"
    p="$(_sh_path mktemp)"
    t0=$SECONDS
    out="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PROBE_S=1 NUT_SHELL_PLACES="$slow $good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}" "no mktemp on PATH"
    (( SECONDS - t0 < 20 )); assert_eq "$?" "0" "no mktemp on PATH: waited $(( SECONDS - t0 ))s on the child of a candidate that never answers"
    _sh_reap "$slow"
    _sh_end
}

#[test]
# A library's own suite, started through `#!/usr/bin/env nutshell` with the old
# shell first on PATH, runs under the bash that is found, assertions and all.
it_runs_a_library_suite_under_a_found_bash_when_started_under_an_old_one() {
    local old p good lib out rc
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; good="$(_sh_place "$BASH")"
    lib="$(_sh_dir)/lib"; mkdir -p "$lib/tests"
    printf '%s\n' '#!/usr/bin/env nutshell' 'use test' \
        'test_run "${BASH_SOURCE[0]%/*}/tests/floor_test.sh"' 'test_summary' > "$lib/test"
    chmod +x "$lib/test"
    printf '%s\n' '#[test]' 'it_runs_on_a_full_bash() {' \
        '    declare -A m=([k]=v); local -n r=m' \
        '    assert_eq "${r[k]}" "v"' '}' > "$lib/tests/floor_test.sh"
    out="$(cd "$lib" && env -u NUTSHELL_BASH -u NUTSHELL_ROOT -u TEST_FILTER PATH="$p" NUT_SHELL_PLACES="$good" ./test 2>&1)"; rc=$?
    assert_eq "$rc" "0" "$out"
    assert_contains "$out" "1 passed"
    # And with no such bash anywhere, the one line, before any test runs.
    out="$(cd "$lib" && env -u NUTSHELL_BASH -u NUTSHELL_ROOT PATH="$p" NUT_SHELL_PLACES= ./test 2>&1)"; rc=$?
    assert_eq "$rc" "1"
    assert_eq "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" "1" "one line: [$out]"
    assert_contains "$out" "install one, or name it in NUTSHELL_BASH"
    _sh_end
}

#[test]
# A candidate that does not answer is given up on even where it takes no
# notice of being asked to stop.
it_gives_up_on_a_candidate_that_ignores_being_asked_to_stop() {
    local old p good slow s out t0
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; good="$(_sh_place "$BASH")"; slow="$(_sh_impostor "trap '' TERM; sleep 40 & echo \$! > \"\$0.pid\"; wait")"
    s="$(_sh_script 'printf "%s\n" "${BASH_VERSINFO[0]}"')"
    t0=$SECONDS
    out="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PROBE_S=1 NUT_SHELL_PLACES="$slow $good" "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1)"
    assert_eq "$out" "${BASH_VERSINFO[0]}"
    (( SECONDS - t0 < 20 )); assert_eq "$?" "0" "the probe waited $(( SECONDS - t0 ))s on a candidate that takes no notice of TERM"
    _sh_reap "$slow"
    _sh_end
}
#[test]
# A `NUTSHELL_BASH` that lacks the features is not run in a loop: the run ends
# in the same one line.
it_refuses_a_named_bash_that_lacks_the_features() {
    local old p empty s err rc
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; empty="$(_sh_place)"
    s="$(_sh_script 'echo ran')"
    err="$(PATH="$p" NUTSHELL_BASH="$old" NUT_SHELL_PLACES="$empty" timeout 20 "$old" "$_SH_ROOT/bin/nutshell" "$s" 2>&1 >/dev/null)"; rc=$?
    assert_eq "$rc" "1"
    assert_eq "$(printf '%s\n' "$err" | wc -l | tr -d ' ')" "1" "one line: [$err]"
    _sh_end
}

#[test]
# An entry point run by an old bash, `install` first since it is the first thing
# a new machine runs, moves to a found bash as the interpreter does: it neither
# runs on past `init`'s refusal nor stops where a bash is to be had.
it_moves_an_entry_point_started_under_an_old_bash() {
    local old p good out rc
    old="$(_sh_old)"; [[ -n "$old" ]] || { skip "no shell without the features here"; return 0; }
    _sh_begin
    p="$(_sh_path)"; good="$(_sh_place "$BASH")"
    out="$(env -u NUTSHELL_BASH PATH="$p" NUT_SHELL_PLACES="$good" "$old" "$_SH_ROOT/install" --help 2>&1)"; rc=$?
    assert_eq "$rc" "0" "$out"
    assert_contains "$out" "./install --uninstall" "it did not reach its own help"
    assert_eq "${out#*command not found}" "$out" "it ran on past the refusal"
    assert_eq "${out#*unbound variable}" "$out" "it ran on past the refusal"
    _sh_end
}

#[test]
# Every entry point that sources `init` moves to a found bash before it does,
# so none of them is left to `init`'s refusal under a bash it could leave.
it_moves_every_entry_point_before_it_sources_init() {
    local f init_at move_at n=0
    for f in "$_SH_ROOT"/* "$_SH_ROOT"/bin/*; do
        [[ -f "$f" && -x "$f" ]] || continue
        init_at="$(grep -n '^[.] .*/init"\|^source .*/init"' "$f" | head -1)"; init_at="${init_at%%:*}"
        [[ -n "$init_at" ]] || continue
        n=$((n + 1))
        move_at="$(grep -n 'nut_shell_ensure' "$f" | head -1)"; move_at="${move_at%%:*}"
        [[ -n "$move_at" && "$move_at" -lt "$init_at" ]]
        assert_eq "$?" "0" "${f#"$_SH_ROOT"/} sources init at line $init_at with no move before it"
    done
    assert_ne "$n" "0"
}

# The modules of lib.nut a POSIX shell loads with nothing on standard error,
# loaded under the given shell with a `use` that reads lib.nut, one line each:
# `<module> <what it printed, on one line>`.
_sh_loads() {
    local sh="$1" m f
    while read -r m f _; do
        case "$m" in ""|"#"*) continue ;; esac
        printf '%s %s\n' "$m" "$(cd "$_SH_ROOT" && timeout 20 "$sh" -c '
            use() { for m in "$@"; do m="${m#super::}"
                f="$(while read -r a b c; do [ "$a" = "$m" ] && { echo "$b"; break; }; done < lib.nut)"
                [ -n "$f" ] || return 1; . "./$f" || return 1; done; }
            use "$1"' x "$m" 2>&1 | tr '\n' ' ')"
    done < "$_SH_ROOT/lib.nut"
}

#[test]
# Every module a POSIX shell loads cleanly, an old bash loads cleanly too. It
# sets `BASH_VERSION`, and a module that reads that as "bash 4" runs code an
# old bash refuses.
it_loads_the_floor_under_an_old_bash_as_under_a_posix_shell() {
    [[ -n "${NUT_TEST_OLD_BASH:-}" ]] || { skip "NUT_TEST_OLD_BASH names no bash older than 4.3"; return 0; }
    command -v dash >/dev/null || { skip "no POSIX shell to compare with"; return 0; }
    local m out n=0
    declare -A bad=()
    while read -r m out; do [[ -n "$out" ]] && bad[$m]=1; done < <(_sh_loads dash)
    while read -r m out; do
        [[ -n "${bad[$m]:-}" ]] && continue
        n=$((n + 1))
        assert_eq "$out" "" "$m under $NUT_TEST_OLD_BASH" || return 1
    done < <(_sh_loads "$NUT_TEST_OLD_BASH")
    assert_ne "$n" "0"
}

#[test]
# A key made under an old bash is the key made here, byte for byte.
it_keys_the_same_under_an_old_bash() {
    [[ -n "${NUT_TEST_OLD_BASH:-}" ]] || { skip "NUT_TEST_OLD_BASH names no bash older than 4.3"; return 0; }
    use key
    local name out
    for name in pkg-config /usr/local/bin/x.y git-lfs 7z; do
        nut_key "$name"
        out="$("$NUT_TEST_OLD_BASH" -c '. "$1"; nut_key "$2"; printf %s "$_nk"' x "$_SH_ROOT/lib/key.sh" "$name" 2>&1)"
        assert_eq "$out" "$_nk" "$name" || return 1
    done
}
