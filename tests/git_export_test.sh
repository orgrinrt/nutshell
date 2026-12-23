#!/usr/bin/env bash
# Tests for reading a commit that is not checked out: its files under a directory,
# and what a TOML file of it holds.
#
# Each repository is made here, with a home of its own, so nothing of whoever runs
# this is read.

use git toml::refs deps test

# _ge_repo -> a repository in `$_GE` with a branch `old`, whose files the worktree has
# moved on from, and one uncommitted change
_ge_repo() {
    _GE="$(mktemp -d)"
    export HOME="$_GE/home" TMPDIR="$_GE/tmp" GIT_CONFIG_NOSYSTEM=1
    mkdir -p "$HOME" "$TMPDIR" "$_GE/r/tickets/sub" "$_GE/r/lanes"
    cd "$_GE/r" || return 1
    git init -q . 2>/dev/null
    git config user.name t; git config user.email t@example.invalid
    printf 'id = "T-1"\nstate = "open"\n' > tickets/a.toml
    printf 'id = "T-2"\n' > "tickets/sub/b c.toml"
    printf 'id = "T-1"\n' > tickets/note.txt
    printf '[[task]]\nid = "x"\n[[task]]\nid = "y"\n' > lanes/l.toml
    printf 'x\0y' > bin; chmod +x bin; ln -s tickets/a.toml link
    git add tickets lanes bin link && git commit -qm one && git branch old
    printf 'id = "T-9"\n' > tickets/a.toml
    git add tickets/a.toml && git commit -qm two
    printf 'id = "dirty"\n' > tickets/a.toml
}

#[test]
it_writes_the_files_of_a_commit_and_leaves_the_worktree() {
    _ge_repo
    local before; before="$(git status --porcelain; git rev-parse HEAD; cksum .git/index)"
    assert_ok git_export old "$_GE/out"
    assert_eq "$(cat "$_GE/out/tickets/a.toml")" $'id = "T-1"\nstate = "open"'
    assert_eq "$(cksum < "$_GE/out/bin")" "$(cksum < bin)" "a file of any bytes"
    assert_ok test -x "$_GE/out/bin"
    assert_ok test -L "$_GE/out/link"
    assert_eq "$(git status --porcelain; git rev-parse HEAD; cksum .git/index)" "$before" "the worktree"
    assert_eq "$(ls -A "$TMPDIR")" "" "its index is gone"
    rm -rf "$_GE"
}

#[test]
it_writes_only_the_paths_asked_for_from_anywhere_in_the_repository() {
    _ge_repo
    cd tickets/sub || return 1
    assert_ok git_export old ../../../out tickets/sub "lanes/l.toml"
    assert_eq "$(cd "$_GE/out" && find . -type f | LC_ALL=C sort)" $'./lanes/l.toml\n./tickets/sub/b c.toml'
    assert_fails git_export old "$_GE/out2" "tickets/*.toml" 2>/dev/null
    assert_fails git_export old "$_GE/out2" lanes tickets/none 2>/dev/null
    rm -rf "$_GE"
}

#[test]
it_writes_a_commit_of_a_bare_repository() {
    _ge_repo
    git clone -q --bare . "$_GE/bare" 2>/dev/null; cd "$_GE/bare" || return 1
    assert_ok git_export old "$_GE/out" tickets
    assert_eq "$(sed -n 1p "$_GE/out/tickets/a.toml")" 'id = "T-1"'
    rm -rf "$_GE"
}

#[test]
it_says_which_ref_it_does_not_know_and_gives_git_no_option() {
    _ge_repo
    local rc=0 out
    out="$(git_export nosuch "$_GE/out" 2>&1)" || rc=$?
    assert_eq "$rc" "1"; assert_contains "$out" "nosuch"
    assert_fails git_export --output=x "$_GE/out" 2>/dev/null
    mkdir "$_GE/none"; cd "$_GE/none" || return 1
    rc=0; GIT_CEILING_DIRECTORIES="$_GE" git_export old "$_GE/out" 2>/dev/null || rc=$?
    assert_eq "$rc" "2"
    rm -rf "$_GE"
}

#[test]
it_asks_a_commit_whatever_the_temporary_directory_is_called() {
    _ge_repo
    local t
    for t in "it's" 'x $(touch made) y' relative; do
        mkdir "$t"; TMPDIR="$PWD/$t"; [[ "$t" != relative ]] || TMPDIR="$t"
        assert_ok git_export old "$_GE/at-$t" lanes
        assert_eq "$(toml_find_at old id T-1 tickets 2>&1)" "tickets/a.toml" "$t"
        assert_eq "$(ls -A "$t")" "" "$t, nothing left in it"
    done
    assert_fails test -e made
    rm -rf "$_GE"
}

#[test]
it_puts_a_file_of_a_commit_where_a_directory_stands_and_leaves_the_rest() {
    _ge_repo
    mkdir -p "$_GE/out/bin"; : > "$_GE/out/bin/keep"; : > "$_GE/out/mine"
    assert_ok git_export old "$_GE/out"
    assert_eq "$(cksum < "$_GE/out/bin")" "$(cksum < bin)"
    assert_ok test -e "$_GE/out/mine"
    mkdir "$_GE/-"
    ( cd "$_GE/r" && mkdir -- - && git_export old - lanes ) || fail "a directory called -"
    assert_ok test -f "$_GE/r/-/lanes/l.toml"
    rm -rf "$_GE"
}

#[test]
it_finds_a_key_in_the_toml_files_of_a_commit() {
    _ge_repo
    assert_eq "$(toml_find_at old id T-1 tickets)" "tickets/a.toml" "of the commit, and no text file"
    assert_eq "$(toml_find_at old id T-1)" "tickets/a.toml" "of all of it"
    assert_eq "$(toml_find_at old id T-2 tickets lanes)" "tickets/sub/b c.toml"
    assert_eq "$(toml_find_at HEAD id T-9 tickets/a.toml)" "tickets/a.toml"
    assert_fails toml_find_at old id T-9 tickets
    assert_fails toml_find_at old id dirty
    assert_eq "$(toml_row_find_at old task id y lanes)" $'lanes/l.toml\ttask.1'
    assert_fails toml_row_find_at old task id z lanes
    local rc=0; toml_find_at old id T-1 nowhere 2>/dev/null || rc=$?
    assert_eq "$rc" "1"
    rm -rf "$_GE"
}

#[test]
it_names_a_file_of_a_commit_that_is_not_toml_by_its_path_and_keeps_nothing() {
    _ge_repo
    printf 'id = "T-3"\nid = "T-3"\n' > tickets/bad.toml
    git add tickets/bad.toml && git commit -qm three
    local rc=0 out
    export XDG_CACHE_HOME="$_GE/cache"
    out="$(toml_find_at HEAD id T-3 tickets 2>&1)" || rc=$?
    assert_eq "$rc" "2"
    assert_contains "$out" "toml: tickets/bad.toml:2:"
    toml_find_at HEAD id T-2 tickets >/dev/null
    assert_eq "$(find "$_GE/cache" -type f 2>/dev/null | grep -c .)" "0" "a tree of a file that is gone"
    assert_eq "$(ls -A "$TMPDIR")" ""
    rm -rf "$_GE"
}
