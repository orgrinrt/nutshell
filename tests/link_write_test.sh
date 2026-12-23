#!/usr/bin/env bash
# Tests that a file edited through a link is the file the link leads to.
#
# A tool that edits in place puts a new file where the path says, and over a link
# that leaves a plain file there and the one it led to as it was. Each way
# `text_replace` can run is asked for by hiding the tools before it, and each
# writes where the link ends, with the mode the file had.

use text extern fs test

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
    # Asked of the two that look at no file first: `text_replace` says it is none
    # before it follows anything.
    local d rc=0; d="$(mktemp -d)"
    ln -s two "$d/one"; ln -s one "$d/two"
    local _fsl _fsd _fsw
    fs_draft "$d/one" || rc=$?
    assert_eq "$rc" "1"
    printf '[deps.x]\ngit = "file:///nowhere"\n' > "$d/nut.toml"; ln -s nut.lock "$d/nut.lock"
    rc=0; ( unset NUTSHELL_SCRIPT_DIR _NUT_ASKING_FROM; cd "$d" && extern_lock_write x 0123456789abcdef0123456789abcdef01234567 ) || rc=$?
    assert_ne "$rc" "0"
    assert_eq "$(ls "$d" | tr '\n' ' ')" "nut.lock nut.toml one two "
    rm -rf "$d"
}

#[test]
it_drafts_a_file_and_puts_it_in_place() {
    local d _fsl _fsd _fsw; d="$(mktemp -d)"
    printf 'old' > "$d/f"; chmod 640 "$d/f"; ln -s f "$d/l"
    assert_ok fs_draft "$d/l"
    fs_draft "$d/l"; printf 'new' >| "$_fsd"
    assert_eq "$(cat "$d/f")" "old" "not before it is put"
    assert_ok fs_draft_put
    assert_eq "$(cat "$d/f")$(_lw_mode "$d/f")" "new-rw-r-----"
    assert_ok test -L "$d/l"
    assert_fails fs_draft "$d/not-there"
    rm -rf "$d"
}

#[test]
it_edits_where_there_is_no_mktemp() {
    _lw_same 'mktemp() { echo "not through deps"; return 1; }; deps_hide mktemp; text_replace b X l; text_prepend first l; echo "$? $(tr "\n" " " < real/f)$(ls real | tr "\n" " ")"' "0 first aXc xyz f "
}

#[test]
it_leaves_the_mode_of_a_file_somebody_else_owns() {
    # The one who edits may replace a file it cannot write, where the directory is
    # its own. As root every file is writable, so this drops to somebody else.
    [ "$(id -u)" = 0 ] && deps_has setpriv || { skip "needs root and setpriv"; return 0; }
    local d; d="$(mktemp -d /tmp/nutshell-link.XXXXXX)"
    chmod 777 "$d"; cp -r "$NUTSHELL_ROOT/lib" "$NUTSHELL_ROOT/init" "$NUTSHELL_ROOT/lib.nut" "$NUTSHELL_ROOT/nut.toml" "$d/" && chmod -R a+rX "$d"
    printf 'a = 1\n' > "$d/f.toml"; chmod 644 "$d/f.toml"
    printf 'a = 1\n' > "$d/ro.toml"; chmod 444 "$d/ro.toml"
    deps_run setpriv --reuid=65534 --regid=65534 --clear-groups env HOME="$d" XDG_CACHE_HOME="$d/c" bash -c '. "$1/init"; use toml::write text; toml_set "$1/f.toml" a 2; text_prepend "# top" "$1/ro.toml"' _ "$d" 2>/dev/null
    assert_eq "$(cat "$d/f.toml") $(_lw_mode "$d/f.toml")" "a = 2 -rw-r--r--"
    assert_eq "$(head -n 1 "$d/ro.toml") $(_lw_mode "$d/ro.toml")" "# top -r--r--r--"
    rm -rf "$d"
}

#[test]
it_leaves_no_draft_behind_a_replace_that_fails() {
    local d; d="$(mktemp -d)"; printf 'abc\n' > "$d/f"
    local w
    for w in "grep sed" "grep sed perl"; do
        # shellcheck disable=SC2086
        ( cd "$d" && deps_hide $w && set -e && text_replace '(' X f ) >/dev/null 2>&1
        assert_ne "$?" "0" "without $w"
        assert_eq "$(ls "$d")" "f" "without $w"
        assert_eq "$(cat "$d/f")" "abc" "without $w"
    done
    rm -rf "$d"
}

#[test]
it_keeps_the_mode_of_the_lock_file() {
    local d; d="$(mktemp -d)"
    printf '[deps.x]\ngit = "file:///nowhere"\n' > "$d/nut.toml"; : > "$d/nut.lock"; chmod 600 "$d/nut.lock"
    ( unset NUTSHELL_SCRIPT_DIR _NUT_ASKING_FROM; cd "$d" && extern_lock_write x 0123456789abcdef0123456789abcdef01234567 )
    assert_eq "$(_lw_mode "$d/nut.lock")" "-rw-------"
    rm "$d/nut.lock"
    ( unset NUTSHELL_SCRIPT_DIR _NUT_ASKING_FROM; cd "$d" && extern_lock_write x 0123456789abcdef0123456789abcdef01234567 )
    assert_contains "$(cat "$d/nut.lock")" "0123456789abcdef" "and where there was none"
    assert_eq "$(ls "$d" | tr '\n' ' ')" "nut.lock nut.toml "
    rm -rf "$d"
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
