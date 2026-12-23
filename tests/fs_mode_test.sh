#!/usr/bin/env bash
# Tests for what a file's mode and owner are, through each tool that tells them.
#
# GNU stat, BSD stat and perl spell the question three ways and answer it in two,
# so every tool here is asked, and the BSD one through a stand-in that answers as
# its manual says, since no machine has both.

use fs deps test

# _fm_through <tools to hide> <code over $1> <file> -> what it printed, in a shell of
# its own
_fm_through() {
    NUT_DEPS_HIDE="$1" bash -c '. "$1/init" || exit 1; use fs; shift; eval "$1"' _ "$NUTSHELL_ROOT" "$2" "$3" 2>&1
}

_fm_table() {
    local hide="$1" by="$2" d m; d="$(mktemp -d)"
    for m in 644 600 7 0 4755 2750 1777; do
        printf x > "$d/f"; chmod "$m" "$d/f"
        assert_eq "$(_fm_through "$hide" 'fs_mode "$2"' "$d/f")" "$m" "$by, $m"
    done
    ln -s f "$d/link"; mkdir "$d/dir"; chmod 1777 "$d/dir"
    assert_eq "$(_fm_through "$hide" 'fs_mode "$2"; fs_mode "$2/../dir"' "$d/link/")" "" "$by, a file is no directory"
    assert_eq "$(_fm_through "$hide" 'fs_mode "$2"' "$d/link")" "1777" "$by, through a link"
    assert_eq "$(_fm_through "$hide" 'fs_mode "$2"' "$d/dir")" "1777" "$by, a directory"
    assert_eq "$(_fm_through "$hide" 'fs_owner "$2"' "$d/f")" "$(id -u)" "$by, the owner"
    assert_eq "$(_fm_through "$hide" 'fs_mode "$2"; echo $?; fs_owner "$2"; echo $?' "$d/none")" $'1\n1' "$by, none"
    # A name that reads as an option is a file.
    ( cd "$d" && printf x > -L && chmod 640 -- -L
      assert_eq "$(_fm_through "$hide" 'fs_mode "$2"' -L)" "640" "$by, a name with a dash" ) || fail "$by, a name with a dash"
    rm -rf "$d"
}

#[test]
it_tells_a_mode_and_an_owner_through_the_stat_here() {
    deps_has stat || { skip "no stat on this machine"; return 0; }
    _fm_table "perl" stat
}

#[test]
it_tells_a_mode_and_an_owner_through_perl() {
    deps_has perl || { skip "no perl on this machine"; return 0; }
    _fm_table "stat" perl
}

#[test]
it_reads_the_two_parts_bsd_stat_gives_a_mode_in() {
    # `-f %Mp%Lp` is the bits above the rest and the rest: 0644, 4755 and, for a file
    # nobody may read, 00.
    local d out; d="$(mktemp -d)"
    printf '#!/bin/sh\ncase "$*" in\n  *%%Mp*) cat "%s/mode" ;;\n  *%%u*) echo 501 ;;\n  *) exit 1 ;;\nesac\n' "$d" > "$d/stat"
    chmod +x "$d/stat"
    use super::fs::impl::stat_bsd
    deps_run() { shift; "$d/stat" "$@"; }
    for out in 0644:644 4755:4755 00:0 0007:7; do
        printf '%s\n' "${out%:*}" > "$d/mode"
        assert_eq "$(_fs_mode "$d")" "${out#*:}"
    done
    assert_eq "$(_fs_owner "$d")" "501"
    rm -rf "$d"
}

#[test]
it_says_so_where_nothing_here_tells_it() {
    local d; d="$(mktemp -d)"
    assert_eq "$(_fm_through "stat perl" 'fs_mode "$2"; echo $?' "$d")" $'[ERROR] fs_mode: no stat tool available\n1'
    assert_eq "$(_fm_through "stat perl" 'fs_size "$2"; echo $?' "$d")" $'[ERROR] fs_size: no stat tool available\n1'
    rm -rf "$d"
}
