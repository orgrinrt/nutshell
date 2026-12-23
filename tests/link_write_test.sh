#!/usr/bin/env bash
# Tests that a file edited through a link is the file the link leads to.
#
# A tool that edits in place puts a new file where the path says, and over a link
# that leaves a plain file there and the one it led to as it was. Each way
# `text_replace` can run is asked for by hiding the tools before it, and each
# writes where the link ends, with the mode the file had.

use text extern test

# The tools hidden for each way, and the way that is left.
_LW_WAYS=("grep_sed:" "sed:grep" "perl:grep sed" "awk:grep sed perl")

# _lw_each <body> -> the body once a way, in a directory of its own with `real/f`,
# `l` a link to it and `ll` a link to `l`; prints the way and what it printed
_lw_each() {
    local w d out=""
    for w in "${_LW_WAYS[@]}"; do
        d="$(mktemp -d)"; mkdir "$d/real"
        printf 'abc\nxyz\n' > "$d/real/f"; chmod 644 "$d/real/f"
        ln -s real/f "$d/l"; ln -s l "$d/ll"
        # shellcheck disable=SC2086
        out+="${w%%:*}: $(cd "$d" && deps_hide ${w#*:} && eval "$1" 2>&1)"$'\n'
        rm -rf "$d"
    done
    printf '%s' "$out"
}
_lw_mode() { ls -l "$1" | cut -c1-10; }

# _lw_same <body> <expected> -> every way prints it
_lw_same() {
    local w want=""
    for w in "${_LW_WAYS[@]}"; do want+="${w%%:*}: $2"$'\n'; done
    assert_eq "$(_lw_each "$1")" "${want%$'\n'}"
}

#[test]
it_takes_each_way_it_is_meant_to() {
    # The control: without it four runs of one way would pass for four ways.
    assert_eq "$(_lw_each 'text_replace b X real/f; text_replace_impl')" $'grep_sed: grep_sed\nsed: sed\nperl: perl\nawk: awk'
}

#[test]
it_replaces_in_the_file_a_link_leads_to() {
    _lw_same 'text_replace b X l; echo "$? $(head -n 1 real/f) $([ -L l ] && readlink l)"' "0 aXc real/f"
    _lw_same 'text_replace b X ll; echo "$? $(head -n 1 real/f) $([ -L ll ] && [ -L l ] && echo links)"' "0 aXc links"
}

#[test]
it_keeps_the_mode_of_a_file_it_edits() {
    _lw_same 'text_replace b X real/f; _lw_mode real/f' "-rw-r--r--"
    _lw_same 'text_prepend first l; echo "$(head -n 2 real/f | tr "\n" " ")$([ -L l ] && echo link) $(_lw_mode real/f)"' "first abc link -rw-r--r--"
}

#[test]
it_leaves_nothing_beside_the_file() {
    _lw_same 'text_replace b X l; text_prepend first l; ls real | tr "\n" " "' "f "
}

#[test]
it_filters_and_replaces_through_a_link() {
    # Two ways only: without grep and sed both it is a plain replace.
    assert_contains "$(_lw_each 'text_filtered_replace xyz y Y l; echo "$(tail -n 1 real/f) $([ -L l ] && echo link)"')" "grep_sed: xYz link"
}

#[test]
it_refuses_a_link_that_leads_round_in_a_circle() {
    _lw_same 'ln -s two one; ln -s one two; text_replace b X one; echo "$?"' "1"
}

#[test]
it_writes_the_lock_file_a_link_leads_to() {
    local d; d="$(mktemp -d)"; mkdir "$d/unit" "$d/real"
    printf '[deps.x]\ngit = "file:///nowhere"\n' > "$d/unit/nut.toml"
    printf '' > "$d/real/nut.lock"; ln -s ../real/nut.lock "$d/unit/nut.lock"
    ( unset NUTSHELL_SCRIPT_DIR _NUT_ASKING_FROM; cd "$d/unit" && extern_lock_write x 0123456789abcdef0123456789abcdef01234567 )
    assert_ok test -L "$d/unit/nut.lock"
    assert_contains "$(cat "$d/real/nut.lock")" "0123456789abcdef"
    rm -rf "$d"
}
