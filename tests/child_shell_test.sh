#!/usr/bin/env bash
# Tests for what a bash started from a nutshell script finds of nutshell.
#
# Nothing. `use` and what it stands on are functions and tables, and a table is
# a variable no shell hands on, so a child given the functions held half a
# library: a script that asks whether `use` is there, to load nutshell where it
# is not, took it for whole and failed at the first call.

use test

_CS_NAMES="use nut_file nut_dir nutshell_loaded nutshell_modules nutshell_available nut_once nut_reload"

#[test]
it_hands_no_function_to_a_bash_child() {
    local out
    out="$(bash -c '. "$1/init"; use string log; type use >/dev/null && printf "here;"
        bash -c "for f in \$1; do type \"\$f\" >/dev/null 2>&1 && printf \"%s \" \"\$f\"; done; printf done" _ "$2"' _ "$NUTSHELL_ROOT" "$_CS_NAMES")"
    assert_eq "$out" "here;done"
}

#[test]
it_lets_a_child_that_asks_first_load_the_library() {
    local out
    out="$(bash -c '. "$1/init"; use log
        bash -c "type use >/dev/null 2>&1 || . \"\$1/init\"; use string log; log_flat \"\$(str_upper loaded)\" | tr -d \" \"" _ "$1"' _ "$NUTSHELL_ROOT" 2>&1)"
    assert_eq "$out" "LOADED"
}

#[test]
it_keeps_every_one_of_them_in_a_subshell() {
    # A subshell is this shell again, tables and all, and never needed the hand-over.
    local out
    out="$(bash -c '. "$1/init"; ( use string; str_upper in-a-subshell; nutshell_loaded string && printf ":loaded" ); printf ":%s" "$(use log; nutshell_loaded log && printf yes)"' _ "$NUTSHELL_ROOT" 2>&1)"
    assert_eq "$out" $'IN-A-SUBSHELL\n:loaded:yes'
}
