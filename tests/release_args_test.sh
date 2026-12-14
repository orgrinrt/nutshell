#!/usr/bin/env bash
# Tests for what `release` is given on its command line.
#
# It takes nothing. Asked for help, it says so and does nothing; given anything
# else, it refuses in one line and does nothing, rather than cut a release.

use test

_RA_ROOT="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)"

# A PATH whose `git` writes each call to a file and fails: a run that reaches
# git leaves the file behind.
_ra_path() {
    local d="$1"
    mkdir -p "$d/bin"
    printf '#!/bin/sh\necho "$@" >> "%s/git-calls"\nexit 1\n' "$d" > "$d/bin/git"
    chmod +x "$d/bin/git"
    printf '%s' "$d/bin:$PATH"
}

#[test]
it_says_what_it_takes_and_does_nothing_when_asked_for_help() {
    local d p out rc; d="$(mktemp -d)"; p="$(_ra_path "$d")"
    out="$(PATH="$p" "$_RA_ROOT/release" --help 2>&1)"; rc=$?
    assert_eq "$rc" "0" "$out"
    assert_contains "$out" "./release"
    [[ ! -e "$d/git-calls" ]]; assert_eq "$?" "0" "it ran git while asked for help"
    rm -rf "$d"
}

#[test]
it_refuses_an_argument_in_one_line_and_does_nothing() {
    local d p err rc; d="$(mktemp -d)"; p="$(_ra_path "$d")"
    err="$(PATH="$p" "$_RA_ROOT/release" --dry-run 2>&1 >/dev/null)"; rc=$?
    assert_eq "$rc" "2" "$err"
    assert_eq "$(printf '%s\n' "$err" | wc -l | tr -d ' ')" "1" "one line: [$err]"
    assert_contains "$err" "--dry-run"
    [[ ! -e "$d/git-calls" ]]; assert_eq "$?" "0" "it ran git for an argument it does not take"
    rm -rf "$d"
}
