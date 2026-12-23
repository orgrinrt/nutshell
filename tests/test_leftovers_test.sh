#!/usr/bin/env bash
# Tests for what the runner does with files a test leaves in the temporary
# directory: they are named, they fail the run, and none outlives it.

use test

# _probe <body line...> -> D, a directory of its own with a test file that has
# one test of those lines, and an empty `tmp` for the run to work in
_probe() {
    D="$(mktemp -d)"; mkdir "$D/tmp"
    { printf '%s\n' 'use test' '#[test]' 'it_probes() {' "$@" '}'
      printf '%s\n' '#[test]' 'it_comes_after() { assert_ok test -d "$TMPDIR"; }'
    } > "$D/probe_test.sh"
}

# _run -> OUT and RC, of the runner over the probe
_run() {
    RC=0
    OUT="$(env -u _TEST_MARK_DIR -u _TEST_MARK -u TEST_FILTER TMPDIR="$D/tmp" \
        "${NUTSHELL_ROOT}/test" "$D/probe_test.sh" 2>&1)" || RC=$?
}

#[test]
it_fails_a_run_that_leaves_a_file_and_names_it() {
    _probe ': > "${TMPDIR:-/tmp}/left-by-a-test"' 'assert_ok true'
    _run
    assert_eq "$RC" "1"
    assert_contains "$OUT" "2 passed" "the tests themselves pass"
    assert_contains "$OUT" "left in the temporary directory: left-by-a-test"
    assert_empty "$(ls -A "$D/tmp")" "it was not removed"
    rm -rf "$D"
}

#[test]
it_passes_a_run_that_leaves_nothing() {
    _probe 'local d; d="$(mktemp -d)"' 'assert_ok test -d "$d"' 'rm -rf "$d"'
    _run
    assert_eq "$RC" "0"
    assert_not_contains "$OUT" "left in the temporary directory"
    assert_empty "$(ls -A "$D/tmp")"
    rm -rf "$D"
}

#[test]
it_keeps_the_directory_past_a_test_that_carries_the_exit_trap_along() {
    # What a helper that adds to the trap of its caller does in a subshell.
    _probe 'local t; t="$(trap -p EXIT)"' '( eval "$t" )' 'assert_ok true'
    _run
    assert_eq "$RC" "0" "$OUT"
    assert_contains "$OUT" "2 passed"
    rm -rf "$D"
}

#[test]
it_removes_the_directory_when_the_run_is_ended() {
    local pid i
    # The test inside outlives its runner, so it ends itself once that has gone.
    _probe ': > "$TMPDIR/left-by-a-test"' 'for i in {1..400}; do [[ -d "$TMPDIR" ]] || break; sleep 0.05; done' 'assert_ok true'
    env -u _TEST_MARK_DIR -u _TEST_MARK -u TEST_FILTER TMPDIR="$D/tmp" \
        "${NUTSHELL_ROOT}/test" "$D/probe_test.sh" >/dev/null 2>&1 &
    pid=$!
    for ((i = 0; i < 400; i++)); do
        compgen -G "$D/tmp/*/left-by-a-test" >/dev/null && break
        sleep 0.05
    done
    assert_ok test "$i" -lt 400
    kill "$pid"; wait "$pid" 2>/dev/null
    assert_empty "$(ls -A "$D/tmp")" "the run's directory outlived it"
    rm -rf "$D"
}
