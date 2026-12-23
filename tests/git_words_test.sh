#!/usr/bin/env bash
# Tests that no word a manifest or a caller gives is read by git as an option.
#
# `--upload-pack=<command>` where git expects a url runs the command, and
# `--output=<file>` where it expects a revision writes the file. So a url, a
# remote or a ref that begins with `-` is refused by name before git is started,
# and every call ends git's options before the word all the same. The words here
# would each leave a file behind, and the controls show that they do in a call
# that does neither.

use git extern test

# The identity is pinned in the environment, since one the machine exports wins
# over the repository's config.
_gw_commit() {
    GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t git -C "$_GW/r" commit "$@"
}

# _gw_repo -> `_GW`, a scratch directory with `r`, a repository of two commits
# with an `origin` that is itself, and `ran`, which nothing has made yet
_gw_repo() {
    _GW="$(mktemp -d)"
    git init -q -b main "$_GW/r"
    git -C "$_GW/r" config commit.gpgsign false
    printf 'one\n' > "$_GW/r/a.txt"; git -C "$_GW/r" add -A; _gw_commit -qm "feat: one"
    printf 'two\n' >> "$_GW/r/a.txt"; git -C "$_GW/r" add -A; _gw_commit -qm "feat: two"
    git -C "$_GW/r" remote add origin "$_GW/r"
    _GW_RUN="--upload-pack=touch $_GW/ran;:"
}

_gw_ran() { [ -e "$_GW/ran" ]; }

#[test]
it_shows_the_command_runs_where_nothing_stops_it() {
    _gw_repo
    git -C "$_GW/r" ls-remote --heads "$_GW_RUN" >/dev/null 2>&1
    assert_ok _gw_ran
    git -C "$_GW/r" diff "--output=$_GW/wrote" >/dev/null 2>&1
    assert_ok test -e "$_GW/wrote"
    rm -rf "$_GW"
}

#[test]
it_refuses_a_word_git_would_read_as_an_option_and_names_it() {
    local out rc=0
    out="$(git_word_ok "the url of x" "--upload-pack=y" 2>&1)" || rc=$?
    assert_eq "$rc" "1"
    assert_contains "$out" "the url of x"
    assert_contains "$out" "--upload-pack=y"
    assert_ok git_word_ok "the url of x" "https://example.com/a-b.git"
    assert_ok git_word_ok "the ref of x" "feat/-dash"
    assert_empty "$(git_word_ok "the ref of x" "main" 2>&1)"
}

# --- a dependency's url and ref -----------------------------------------------

# _gw_declared <url> <ref> -> what resolving `evil` says, with git counted
_gw_declared() {
    mkdir -p "$_GW/unit" "$_GW/bin"
    printf '[deps.evil]\ngit = "%s"\nref = "%s"\n' "$1" "$2" > "$_GW/unit/nut.toml"
    # A git that writes down that it was started, ahead of the real one.
    printf '#!/bin/sh\necho "$*" >> "%s/git-calls"\nexec "%s" "$@"\n' "$_GW" "$(command -v git)" > "$_GW/bin/git"
    chmod +x "$_GW/bin/git"
    ( unset NUTSHELL_SCRIPT_DIR _NUT_ASKING_FROM; cd "$_GW/unit" && NUTSHELL_STORE="$_GW/store" PATH="$_GW/bin:$PATH" extern_path evil 2>&1 )
}

#[test]
it_refuses_a_declared_url_that_begins_with_a_dash() {
    _gw_repo
    local out rc=0; out="$(_gw_declared "$_GW_RUN" main)" || rc=$?
    assert_eq "$rc" "1"
    assert_contains "$out" "url"
    assert_contains "$out" "evil"
    assert_contains "$out" "$_GW/unit/nut.toml"
    assert_contains "$out" "$_GW_RUN"
    assert_fails test -e "$_GW/git-calls"
    assert_fails _gw_ran
    rm -rf "$_GW"
}

#[test]
it_refuses_a_declared_ref_that_begins_with_a_dash() {
    _gw_repo
    local out rc=0; out="$(_gw_declared "$_GW/r" "$_GW_RUN")" || rc=$?
    assert_eq "$rc" "1"
    assert_contains "$out" "ref"
    assert_contains "$out" "evil"
    assert_fails test -e "$_GW/git-calls"
    assert_fails _gw_ran
    # The control: the same unit with a ref that is one does start git.
    out="$(_gw_declared "$_GW/r" main | tail -n 1)"
    assert_ok test -e "$_GW/git-calls"
    assert_ok test -f "$out/a.txt"
    rm -rf "$_GW"
}

#[test]
it_refuses_a_url_or_a_ref_given_to_a_call() {
    _gw_repo
    local out rc
    export NUTSHELL_STORE="$_GW/store"
    rc=0; out="$(extern_path_url "$_GW_RUN" main 2>&1)" || rc=$?
    assert_eq "$rc" "1"; assert_contains "$out" "$_GW_RUN"
    rc=0; out="$(extern_path_url "$_GW/r" "$_GW_RUN" 2>&1)" || rc=$?
    assert_eq "$rc" "1"; assert_contains "$out" "$_GW_RUN"
    rc=0; out="$(extern_resolve_ref "$_GW_RUN" main 2>&1)" || rc=$?
    assert_eq "$rc" "1"; assert_contains "$out" "$_GW_RUN"
    rc=0; out="$(extern_resolve_ref "$_GW/r" "$_GW_RUN" 2>&1)" || rc=$?
    assert_eq "$rc" "1"; assert_contains "$out" "$_GW_RUN"
    assert_fails _gw_ran
    unset NUTSHELL_STORE
    rm -rf "$_GW"
}

# --- the remote, the refs and the ranges of the git module --------------------

#[test]
it_refuses_a_remote_that_begins_with_a_dash_live_or_not() {
    _gw_repo
    local out rc=0
    out="$(git_trunk -C "$_GW/r" --remote="$_GW_RUN" --live main 2>&1)" || rc=$?
    assert_eq "$rc" "1"
    assert_contains "$out" "$_GW_RUN"
    assert_fails _gw_ran
    rc=0; out="$(git_trunk -C "$_GW/r" --remote="$_GW_RUN" --live --or-head nope 2>&1)" || rc=$?
    assert_eq "$rc" "1"
    assert_fails _gw_ran
    rc=0; out="$(git_trunk -C "$_GW/r" --remote=-x main 2>&1)" || rc=$?
    assert_eq "$rc" "1"; assert_contains "$out" "-x"
    assert_eq "$(git_trunk -C "$_GW/r" --remote --live dev main)" "main" "the control"
    rm -rf "$_GW"
}

#[test]
it_refuses_a_branch_that_begins_with_a_dash() {
    _gw_repo
    local out rc=0
    out="$(git_trunk -C "$_GW/r" --git-dir main 2>&1)" || rc=$?
    assert_eq "$rc" "1"
    assert_contains "$out" "--git-dir"
    rm -rf "$_GW"
}

#[test]
it_writes_no_file_for_a_base_or_a_range_that_is_an_option() {
    _gw_repo
    local out rc f
    # Each names the option it was given, and none of them made the file.
    for f in "git_changed_files --output=$_GW/wrote" "git_added_lines --output=$_GW/wrote a.txt" \
             "git_subjects --output=$_GW/wrote" "git_trailers --output=$_GW/wrote" "git_identities --output=$_GW/wrote"; do
        rc=0
        # shellcheck disable=SC2086
        out="$(cd "$_GW/r" && $f 2>&1)" || rc=$?
        assert_ne "$rc" "0" "$f"
        assert_contains "$out" "--output=$_GW/wrote" "$f"
        assert_empty "$(cd "$_GW" && ls -d wrote* 2>/dev/null)" "$f"
    done
    rm -rf "$_GW"
}

#[test]
it_refuses_a_head_that_is_an_option() {
    _gw_repo
    local out rc f
    for f in "git_changed_files HEAD~1" "git_added_lines HEAD~1 a.txt" "git_subjects HEAD~1" "git_file_age_days a.txt" "git_tracked"; do
        rc=0
        # shellcheck disable=SC2086
        out="$(cd "$_GW/r" && NUT_GIT_HEAD="--output=$_GW/wrote" $f 2>&1)" || rc=$?
        assert_ne "$rc" "0" "$f"
        assert_contains "$out" "NUT_GIT_HEAD" "$f"
        assert_empty "$(cd "$_GW" && ls -d wrote* 2>/dev/null)" "$f"
    done
    rm -rf "$_GW"
}

#[test]
it_answers_as_before_for_words_that_are_none() {
    _gw_repo
    cd "$_GW/r" || return 1
    assert_eq "$(git_changed_files HEAD~1)" "a.txt"
    assert_eq "$(git_changed_files HEAD~1 a.txt)" "a.txt"
    assert_empty "$(git_changed_files HEAD~1 b.txt)"
    assert_eq "$(git_added_lines HEAD~1 a.txt)" "+two"
    assert_eq "$(git_subjects HEAD~1 | cut -f2)" "feat: two"
    assert_eq "$(git_trailers | wc -l | tr -d ' ')" "2"
    assert_eq "$(git_trailers --all | wc -l | tr -d ' ')" "2"
    assert_eq "$(git_trailers HEAD~1..HEAD | wc -l | tr -d ' ')" "1"
    assert_eq "$(git_identities)" "t <t@t>"
    assert_eq "$(git_identities HEAD)" "t <t@t>"
    assert_eq "$(git_file_age_days a.txt)" "0"
    assert_eq "$(git_tracked)" "a.txt"
    assert_eq "$(git_tracked '*.txt')" "a.txt"
    assert_empty "$(git_tracked '*.sh')"
    assert_eq "$(NUT_GIT_HEAD=HEAD~1 git_tracked '*.txt')" "a.txt"
    assert_eq "$(git_trunk nope main)" "main"
    # A pattern is a pattern whatever it begins with.
    printf x > ./-dash.txt; git add -- -dash.txt
    assert_eq "$(git_tracked '-dash.txt')" "-dash.txt"
    cd / && rm -rf "$_GW"
}

# --- the finder's own remote and ref ------------------------------------------

#[test]
it_refuses_a_remote_of_the_finder_that_begins_with_a_dash() {
    _gw_repo
    local out rc=0
    mkdir -p "$_GW/bin"
    printf '#!/bin/sh\necho "$*" >> "%s/git-calls"\nexit 1\n' "$_GW" > "$_GW/bin/git"; chmod +x "$_GW/bin/git"
    out="$(NUTSHELL_TOOLCHAINS="$_GW/tc" NUTSHELL_REMOTE="$_GW_RUN" PATH="$_GW/bin:$PATH" bash -c '
        . "$1/find-nutshell" >/dev/null 2>&1; _nutshell_fetch 9.9.9; _nutshell_branch dev' _ "$NUTSHELL_ROOT" 2>&1)" || rc=$?
    assert_ne "$rc" "0"
    assert_contains "$out" "NUTSHELL_REMOTE"
    assert_contains "$out" "$_GW_RUN"
    assert_fails test -e "$_GW/git-calls"
    rm -rf "$_GW"
}

#[test]
it_takes_no_ref_for_the_finder_that_begins_with_a_dash() {
    local rc=0
    bash -c '. "$1/find-nutshell" >/dev/null 2>&1; _nutshell_safe_name --upload-pack=x' _ "$NUTSHELL_ROOT" 2>/dev/null || rc=$?
    assert_eq "$rc" "1"
    bash -c '. "$1/find-nutshell" >/dev/null 2>&1; _nutshell_safe_name 0.4.0' _ "$NUTSHELL_ROOT" 2>/dev/null
    assert_eq "$?" "0" "the control"
}
