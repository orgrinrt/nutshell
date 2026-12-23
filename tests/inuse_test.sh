#!/usr/bin/env bash
# =============================================================================
# nutshell/tests/inuse_test.sh - The marks that keep the shared store sane
# =============================================================================
# Every check here has a control, because the interesting half of this module is
# what it refuses and a mark that never registers refuses nothing while looking
# identical from outside. That is not hypothetical: the first version took the
# pid inside a command substitution, so every hold named a shell that was
# already gone, `inuse_hold` reported success and the holder list came back
# empty.
# =============================================================================

use inuse fs

_iu_dir() { printf '%s/inuse-test-%s-%s' "${TMPDIR:-/tmp}" "$$" "$1"; }

#[test]
it_marks_a_path_and_says_who_holds_it() {
    local d; d="$(_iu_dir marks)"; fs_mkdir "$d"
    assert_ok inuse_hold "$d"
    assert_ne "$(inuse_holders "$d" | grep -c .)" "0"
    inuse_release "$d"
    rm -rf "$d"
}

#[test]
it_reports_nothing_for_a_path_nobody_holds() {
    # The control for the one above. Without it that test passes whether or not
    # holding is what put the pid there.
    local d; d="$(_iu_dir free)"; fs_mkdir "$d"
    assert_eq "$(inuse_holders "$d" | grep -c .)" "0"
    rm -rf "$d"
}

#[test]
it_clears_the_mark_on_release() {
    local d; d="$(_iu_dir cleared)"; fs_mkdir "$d"
    inuse_hold "$d"
    assert_ne "$(inuse_holders "$d" | grep -c .)" "0"
    inuse_release "$d"
    assert_eq "$(inuse_holders "$d" | grep -c .)" "0"
    rm -rf "$d"
}

#[test]
it_does_not_count_its_own_mark_as_somebody_else() {
    # The whole mechanism turns on this. If a process saw its own hold as
    # another's, every mutation would wait out its timeout and then proceed
    # anyway, which is worse than no locking at all because it is slower.
    local d; d="$(_iu_dir mine)"; fs_mkdir "$d"
    inuse_hold "$d"
    assert_fails inuse_held_by_other "$d"
    inuse_release "$d"
    rm -rf "$d"
}

#[test]
it_sees_a_mark_left_by_a_live_process_that_is_not_this_one() {
    # The positive half, and the one the waiting depends on. A background shell
    # that is genuinely alive holds it; this one must see that.
    local d; d="$(_iu_dir other)"; fs_mkdir "$d"
    sleep 20 &
    local other=$!
    local k root
    k="$(nut_key "$d" >/dev/null 2>&1; printf '%s' "$_nk")"
    root="${NUTSHELL_STORE:+${NUTSHELL_STORE%/}/.inuse}"
    [ -n "$root" ] || { xdg_set_app_name nutshell; root="$(xdg_app_data)/.inuse"; }
    fs_mkdir "$root/$k"
    : > "$root/$k/$other"
    assert_ok inuse_held_by_other "$d"
    kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
    # And once it is gone, the mark stops counting without anybody sweeping.
    assert_fails inuse_held_by_other "$d"
    rm -rf "$root/$k" "$d"
}

#[test]
it_ignores_a_mark_whose_process_is_gone() {
    # A holder that died leaves its file behind. The question asked is whether
    # the pid is alive, never whether the file exists, which is what makes the
    # registry safe to leave lying around and why there is no reaper.
    local d; d="$(_iu_dir stale)"; fs_mkdir "$d"
    local k root
    k="$(nut_key "$d" >/dev/null 2>&1; printf '%s' "$_nk")"
    root="${NUTSHELL_STORE:+${NUTSHELL_STORE%/}/.inuse}"
    [ -n "$root" ] || { xdg_set_app_name nutshell; root="$(xdg_app_data)/.inuse"; }
    fs_mkdir "$root/$k"
    # A pid that cannot be running: 4194304 is above the default pid_max on
    # linux and above the darwin ceiling too.
    : > "$root/$k/4194304"
    assert_fails inuse_held_by_other "$d"
    assert_eq "$(inuse_holders "$d" | grep -c .)" "0"
    rm -rf "$root/$k" "$d"
}

#[test]
it_refuses_to_mutate_a_path_somebody_else_is_reading() {
    # The point of all of it. A mutation that proceeds anyway is the deletion
    # this module exists to prevent.
    local d; d="$(_iu_dir busy)"; fs_mkdir "$d"
    sleep 20 &
    local other=$!
    local k root
    k="$(nut_key "$d" >/dev/null 2>&1; printf '%s' "$_nk")"
    root="${NUTSHELL_STORE:+${NUTSHELL_STORE%/}/.inuse}"
    [ -n "$root" ] || { xdg_set_app_name nutshell; root="$(xdg_app_data)/.inuse"; }
    fs_mkdir "$root/$k"; : > "$root/$k/$other"

    local ran=0
    inuse_mutate "$d" 1 -- eval 'ran=1' || true
    assert_eq "$ran" "0"

    kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
    rm -rf "$root/$k" "$d"
}

#[test]
it_runs_a_mutation_when_the_path_is_free() {
    # The control for the one above, and it is the half that would otherwise go
    # unnoticed: a mutate that never runs anything also never mutates anything
    # it should not.
    local d; d="$(_iu_dir idle)"; fs_mkdir "$d"
    inuse_mutate "$d" 1 -- touch "$d/done"
    assert_ok test -f "$d/done"
    # And it let go afterwards.
    assert_eq "$(inuse_holders "$d" | grep -c .)" "0"
    rm -rf "$d"
}

#[test]
it_holds_for_the_session_from_inside_a_command_substitution() {
    # Module resolution runs inside `$( )`, where `$BASHPID` names a shell that
    # exits immediately while the script that asked goes on sourcing files. A
    # reader's mark has to outlive the substitution or it protects nothing, and
    # the first version of this module got exactly that wrong.
    local d; d="$(_iu_dir session)"; fs_mkdir "$d"
    local _ignored
    _ignored="$(inuse_hold_session "$d"; printf ok)"
    assert_eq "$_ignored" "ok"
    # Taken inside the substitution, still held out here.
    assert_ne "$(inuse_holders "$d" | grep -c .)" "0"
    local k root
    k="$(nut_key "$d" >/dev/null 2>&1; printf '%s' "$_nk")"
    root="${NUTSHELL_STORE:+${NUTSHELL_STORE%/}/.inuse}"
    [ -n "$root" ] || { xdg_set_app_name nutshell; root="$(xdg_app_data)/.inuse"; }
    rm -rf "$root/$k" "$d"
}

#[test]
it_would_lose_a_session_mark_taken_with_the_subshell_pid() {
    # The control for the one above, and the reason it is written as a separate
    # mark rather than a flag on the first. This is the defect reproduced: a
    # hold taken with `$BASHPID` inside a substitution is gone by the next line.
    local d; d="$(_iu_dir subshell)"; fs_mkdir "$d"
    local _ignored
    _ignored="$(inuse_hold "$d"; printf ok)"
    assert_eq "$_ignored" "ok"
    assert_eq "$(inuse_holders "$d" | grep -c .)" "0"
    rm -rf "$d"
}

#[test]
it_counts_both_of_this_process_pids_as_itself() {
    # A reader marks with `$$` and a mutator with `$BASHPID`, so inside one
    # session the two are different numbers for the same process tree. Counting
    # the session's own reader mark as somebody else makes every mutation wait
    # out its full timeout: a three minute suite ran for twenty and looked hung,
    # because the runner held a session mark on a checkout and its own next test
    # then waited on it.
    local d; d="$(_iu_dir bothpids)"; fs_mkdir "$d"
    inuse_hold_session "$d"          # the reader's mark, under $$
    assert_fails inuse_held_by_other "$d"
    inuse_hold "$d"                  # and the mutator's, under $BASHPID
    assert_fails inuse_held_by_other "$d"
    inuse_release "$d"
    local k root
    k="$(nut_key "$d" >/dev/null 2>&1; printf '%s' "$_nk")"
    root="${NUTSHELL_STORE:+${NUTSHELL_STORE%/}/.inuse}"
    [ -n "$root" ] || { xdg_set_app_name nutshell; root="$(xdg_app_data)/.inuse"; }
    rm -rf "$root/$k" "$d"
}

# --- the trap it adds to ------------------------------------------------------

# _iu_run <body> -> the body in a bash of its own with `inuse` loaded, `$D` a
# directory to hold and `$M` where its marks are
_iu_run() {
    local d out; d="$(mktemp -d)"; mkdir "$d/held" "$d/other"
    out="$(NUTSHELL_INUSE_ROOT="$d/marks" bash -c '. "$1/init"; use inuse; D="$2/held" O="$2/other" M="$2/marks"; eval "$3"' _ "$NUTSHELL_ROOT" "$d" "$1" 2>&1)"
    rm -rf "$d"
    printf '%s' "$out"
}

#[test]
it_runs_none_of_the_parents_trap_when_a_subshell_that_held_ends() {
    local out
    out="$(_iu_run 'trap "echo cleaned up" EXIT; ( inuse_hold "$D"; echo in ); echo still here')"
    assert_eq "$out" $'in\nstill here\ncleaned up'
    out="$(_iu_run 'trap "echo cleaned up" EXIT; x="$(inuse_hold "$D"; echo in)"; echo "$x, still here"')"
    assert_eq "$out" $'in, still here\ncleaned up' "in a capture"
}

#[test]
it_runs_a_trap_of_the_same_shell_after_the_release() {
    # The trap looks at the marks, so it says whether they were gone by then.
    assert_eq "$(_iu_run 'trap "find \"\$M\" -type f | grep -c [0-9]\$" EXIT; inuse_hold "$D"; find "$M" -type f | grep -c "[0-9]$"')" $'1\n0'
    assert_eq "$(_iu_run '( trap "echo own" EXIT; inuse_hold "$D" ); echo after')" $'own\nafter' "a subshell's own"
}

#[test]
it_puts_a_trap_back_as_it_was_written() {
    assert_eq "$(_iu_run "trap 'echo \"it'\\''s\" \"a  b\"; echo '\\''\$HOME'\\'' # the end' EXIT; inuse_hold \"\$D\"")" $'it\'s a  b\n$HOME'
    assert_eq "$(_iu_run $'trap \'echo one\necho two\' EXIT; inuse_hold "$D"')" $'one\ntwo' "two lines"
}

#[test]
it_leaves_the_exit_status_to_the_trap() {
    # A trap that reads `$?` first is the ordinary one, and the release before it
    # answered 0 whatever the script ended with.
    assert_eq "$(_iu_run 'trap "echo \"ended with \$?\"" EXIT; inuse_hold "$D"; exit 7')" "ended with 7"
    assert_eq "$(_iu_run 'trap "echo \"ended with \$?\"" EXIT; inuse_hold "$D"; set -e; false; echo not here')" "ended with 1"
    local rc=0
    bash -c '. "$1/init"; use inuse; NUTSHELL_INUSE_ROOT="$2"; inuse_hold /tmp; exit 5' _ "$NUTSHELL_ROOT" "$(_iu_dir rc)" || rc=$?
    rm -rf "$(_iu_dir rc)"
    assert_eq "$rc" "5"
}

#[test]
it_releases_what_a_subshell_held_and_not_what_its_parent_holds() {
    local out
    out="$(_iu_run 'n() { find "$M" -type f | grep -c "/[0-9]*$"; }
        inuse_hold "$D"; n; ( inuse_hold "$O"; n ); n')"
    # One, then two while the subshell holds the other, then the parent's alone:
    # its own trap was armed already, and the subshell arms its own all the same.
    assert_eq "$out" $'1\n2\n1'
}

#[test]
it_adds_to_the_trap_once() {
    assert_eq "$(_iu_run 'trap "echo once" EXIT; inuse_hold "$D"; inuse_hold "$O"; inuse_release "$D"; inuse_hold "$D"')" "once"
}

#[test]
it_holds_under_set_eu() {
    assert_eq "$(_iu_run 'set -eu; inuse_hold "$D"; echo held; ( inuse_hold "$O"; echo inner ); echo on')" $'held\ninner\non'
}

#[test]
it_adds_nothing_to_a_shell_in_posix_mode_with_no_trap() {
    # `trap -p` prints `trap -- - EXIT` there where nothing is trapped.
    assert_eq "$(_iu_run 'set -o posix; set -e; inuse_hold "$D"; echo ok; echo "$(trap -p EXIT | grep -c -- "^-")"')" $'ok\n0'
    assert_eq "$(_iu_run 'set -o posix; trap "echo mine" EXIT; inuse_hold "$D"; echo ok')" $'ok\nmine'
}

#[test]
it_runs_the_trap_where_the_marks_were_wiped() {
    # A mark lost in a wipe is harmless, and its release fails under `set -e`.
    local out
    out="$(_iu_run 'trap "echo cleanup \$?" EXIT; set -e; inuse_hold "$D"; rm -rf "$M"; exit 3' | grep -v 'No such file')"
    assert_eq "$out" "cleanup 3"
}
