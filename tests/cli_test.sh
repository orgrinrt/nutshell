#!/usr/bin/env bash
# Tests for subcommand dispatch.

use cli test

setup() {
    # Through the container API. It reset with bash array syntax, which after
    # the conversion assigned an empty string to three names that are now a
    # list and two maps, so it silently stopped resetting anything. The tests
    # still passed, because registering the same two commands twice is deduped
    # now, which is exactly the kind of pass that means nothing.
    list_new _CLI_ORDER
    map_new _CLI_SUMMARY
    map_new _CLI_HANDLER
    cli_name "demo"
    cli_command "build" "compile it" handler_build
    cli_command "check" "verify it"  handler_check
}
handler_build() { echo "built:$*"; }
handler_check() { echo "checked"; }

#[test]
it_dispatches_to_the_handler() {
    setup
    assert_eq "$(cli_run build --fast)" "built:--fast"
}

#[test]
it_lists_every_command_in_the_usage() {
    setup
    local out; out="$(cli_run help)"
    assert_contains "$out" "build"
    assert_contains "$out" "check"
}

#[test]
it_suggests_the_nearest_command() {
    setup
    assert_eq "$(cli_nearest buld)" "build"
}

#[test]
it_suggests_nothing_for_an_unrelated_word() {
    # The threshold has to refuse as well as accept, or every typo gets a
    # confident wrong answer.
    setup
    assert_empty "$(cli_nearest zzzzzz)"
}

#[test]
it_fails_with_a_usage_code_on_an_unknown_command() {
    setup
    # EX_USAGE. The code, not merely non-zero: a command that refuses because
    # it crashed is a different bug from one that refuses because it did not
    # recognise the word.
    assert_exits 64 cli_run nonsense >/dev/null 2>&1
}

#[test]
it_resets_between_setups() {
    # The property the old reset stopped having. Without it every test in this
    # file inherits whatever the last one registered, and a test that checks
    # what is listed cannot mean anything.
    setup
    cli_command "extra" "only here" handler_check
    assert_contains "$(cli_run help)" "extra"
    setup
    assert_not_contains "$(cli_run help)" "extra"
    assert_contains "$(cli_run help)" "build"
}

#[test]
it_keeps_one_entry_when_a_command_is_registered_twice() {
    # The second registration wins the dispatch, and the help lists the command
    # once. Before, the order list took the name twice and the help printed a
    # duplicate row while the second handler ran.
    setup
    cli_command "build" "compile it again" handler_check
    local out; out="$(cli_run help)"
    assert_eq "$(printf '%s\n' "$out" | grep -c '^  build ')" "1"
    assert_contains "$out" "compile it again"
    assert_eq "$(cli_run build)" "checked"
}

#[test]
it_takes_a_command_name_that_is_not_a_variable_name() {
    # Command names are map keys and go through the map's encoding, so a dash
    # or a dot is a key like any other. A tool with `foo-bar` subcommands is
    # the normal case rather than an exotic one.
    setup
    cli_command "git-lfs" "hyphenated" handler_check
    cli_command "a.b" "dotted" handler_build
    assert_eq "$(cli_run git-lfs)" "checked"
    assert_eq "$(cli_run a.b x)" "built:x"
    local out; out="$(cli_run help)"
    assert_contains "$out" "git-lfs"
    assert_contains "$out" "a.b"
    # And the two do not collide, which is what the encoding is for.
    assert_contains "$out" "hyphenated"
    assert_contains "$out" "dotted"
}

#[test]
it_pads_the_column_to_the_longest_name() {
    # The width goes into the format string because POSIX `printf` has no `*`
    # field width. A width that stopped being applied would leave the summaries
    # unaligned, which nothing else here would notice.
    setup
    cli_command "a" "short" handler_check
    cli_command "a-very-long-command" "long" handler_check
    local out; out="$(cli_run help)"
    # Both summaries start at the same column.
    local c1 c2
    c1="$(printf '%s\n' "$out" | grep '^  a  *short' | head -1)"
    c2="$(printf '%s\n' "$out" | grep '^  a-very-long-command  *long' | head -1)"
    assert_ne "$c1" ""
    assert_ne "$c2" ""
    # The column the summary starts at, which is the length of what precedes
    # it. Two earlier versions of this assertion were wrong rather than the
    # padding: comparing whole line lengths fails because the summaries differ
    # in length, and comparing the prefixes as strings fails because each holds
    # its own command name. Stripped from the end, since `%%long*` would cut at
    # the `long` inside `a-very-long-command`.
    local p1="${c1%short}" p2="${c2%long}"
    assert_eq "${#p1}" "${#p2}" "both summaries start at the same column"
}

# --- the usage in a script's header -------------------------------------------

# _cli_file <name> <text> -> a file of that name in a scratch directory, `_CLI_AT` its path
_cli_file() { _CLI_T="${_CLI_T:-$(mktemp -d)}"; _CLI_AT="$_CLI_T/$1"; printf '%s\n' "$2" > "$_CLI_AT"; }

#[test]
it_prints_the_usage_line_of_a_header_and_what_is_indented_under_it() {
    _cli_file tool '#!/usr/bin/env nutshell

# tool: does the thing
#
# Usage: tool [--fast] <file>
#   --fast   not slow,
#            at least
#
#   <file>   what it is done to
#
# Another paragraph, of no use to a caller.
#   tool in an example

# Usage: not this one
echo "# Usage: nor this"'
    assert_eq "$(cli_header_usage "$_CLI_AT")" "Usage: tool [--fast] <file>
  --fast   not slow,
           at least

  <file>   what it is done to"
    _cli_file tool '# Usage:
#   tool a
#	tool b'
    assert_eq "$(cli_header_usage "$_CLI_AT")" "Usage:
  tool a
$(printf '\t')tool b" "with the calls on lines of their own"
    _cli_file tool '# Usage: tool a
# Usage: tool b
#   and more of b
# Not this.'
    assert_eq "$(cli_header_usage "$_CLI_AT")" "Usage: tool a
Usage: tool b
  and more of b" "with a line for each call"
    rm -rf "$_CLI_T"
}

#[test]
it_prints_the_lines_of_a_header_that_name_the_file_where_it_has_no_usage_line() {
    _cli_file 'my*tool' '#!/bin/sh
# my*tool: does the thing. A tool like
#   mytool no, another one
#   my*tool-more nor this
#
#   my*tool <file>        do it
#     --fast              not slow
#   my*tool --list
#
#   my*tool -h
# Said of it:
#   my*tool is not usage here'
    assert_eq "$(cli_header_usage "$_CLI_AT")" "my*tool <file>        do it
  --fast              not slow
my*tool --list

my*tool -h"
    rm -rf "$_CLI_T"
}

#[test]
it_says_by_its_status_that_a_header_has_no_usage_and_that_there_is_no_file() {
    local rc out
    _cli_file tool '#!/bin/sh
# tool: does the thing
echo hello
# Usage: tool'
    rc=0; out="$(cli_header_usage "$_CLI_AT" 2>&1)" || rc=$?
    assert_eq "$rc:$out" "1:"
    rc=0; out="$(cli_header_usage "$_CLI_T/gone" 2>&1)" || rc=$?
    assert_eq "$rc" "2"; assert_contains "$out" "$_CLI_T/gone"
    rc=0; out="$(cli_header_usage "$_CLI_T" 2>&1)" || rc=$?
    assert_eq "$rc" "2" "a directory is no file to read"
    _cli_file empty ''; rc=0; out="$(cli_header_usage "$_CLI_AT" 2>&1)" || rc=$?
    assert_eq "$rc:$out" "1:"
    rm -rf "$_CLI_T"
}

#[test]
it_reads_the_header_of_the_script_that_runs_where_no_file_is_named() {
    _cli_file inner '#!/usr/bin/env bash
# Usage: inner <file>
. "$1/init"; use cli; cli_header_usage'
    local inner="$_CLI_AT"
    _cli_file outer '#!/usr/bin/env nutshell
# Usage: outer
use cli
set -eu; IFS=/
cli_header_usage
bash "$1" "$2"'
    assert_eq "$("$NUTSHELL_ROOT/bin/nutshell" "$_CLI_AT" "$inner" "$NUTSHELL_ROOT")" "Usage: outer
Usage: inner <file>"
    rm -rf "$_CLI_T"
}
