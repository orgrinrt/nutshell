#!/usr/bin/env bash
# Tests for a command run for at most so long.
#
# Two ways do it, `timeout` where `deps` finds the one that ends a whole group
# and a run beside a timer where it does not, and both answer the same. A hang
# is a command that never ends by itself, `tail -f /dev/null`, and where the
# timer is ours its seconds are a `sleep` that returns at once, so no test
# waits on the clock to see a limit reached.

use proc test

_PR_HANG="tail -f /dev/null"

# _pr_begin -> `_PRT`, a scratch directory whose `bin` has a `sleep` that takes no time
_pr_begin() {
    _PRT="$(mktemp -d)"; mkdir "$_PRT/bin"
    printf '#!/bin/sh\nexit 0\n' > "$_PRT/bin/sleep"; chmod +x "$_PRT/bin/sleep"
}
_pr_end() { rm -rf "$_PRT"; }

# _pr_gone <pid> -> nothing runs under that pid any more: there is no such process,
# or it is one that has ended and waits for its parent to ask how; not where there
# is no pid, since then nothing was started
_pr_gone() {
    [ -n "$1" ] || return 1
    case "$(ps -o stat= -p "$1" 2>/dev/null)" in ''|Z*) return 0 ;; esac
    return 1
}

# _pr_each <expected> <body> -> the body in this shell prints the expected both ways
_pr_each() {
    local want="$1" body="$2" got
    got="$(eval "$body" 2>&1)"
    assert_eq "$got" "$want" "with what deps finds"
    got="$(deps_hide timeout; eval "$body" 2>&1)"
    assert_eq "$got" "$want" "with timeout hidden"
}

#[test]
it_gives_back_the_commands_status_and_output() {
    _pr_each "out:7" 'proc_bounded 30 sh -c "printf out; exit 7"; printf ":%s" "$?"'
    _pr_each ":0" 'proc_bounded 30 true; printf ":%s" "$?"'
}

#[test]
it_hands_over_every_word_as_it_was_given() {
    _pr_each "[a b][][*][-x]" 'proc_bounded 30 printf "[%s]" "a b" "" "*" -x'
}

#[test]
it_says_a_command_is_not_there_as_a_shell_does() {
    _pr_each "127" 'proc_bounded 30 no-such-command-xyzzy 2>/dev/null; printf "%s" "$?"'
}

#[test]
it_gives_the_command_no_input() {
    _pr_each "got[]" 'printf "typed" | { proc_bounded 30 sh -c "printf \"got[%s]\" \"\$(cat)\""; }'
}

#[test]
it_runs_a_function_of_the_caller() {
    _pr_each "from here:3" '_pr_fn() { printf "from %s" "$1"; return 3; }; proc_bounded 30 _pr_fn here; printf ":%s" "$?"'
}

#[test]
it_keeps_the_status_of_a_command_that_a_signal_ended() {
    # Killed by somebody else well inside the limit, so it was not stopped here.
    _pr_each "137" 'proc_bounded 30 sh -c "kill -9 \$\$"; printf "%s" "$?"'
    _pr_each "143" 'proc_bounded 30 sh -c "kill -15 \$\$"; printf "%s" "$?"'
}

#[test]
it_answers_124_for_a_command_that_is_stopped() {
    _pr_begin
    local rc=0
    deps_hide timeout
    PATH="$_PRT/bin:$PATH" proc_bounded 50 $_PR_HANG || rc=$?
    assert_eq "$rc" "124"
    _pr_end
}

#[test]
it_answers_124_through_timeout_as_well() {
    # A second of the clock, the shortest limit there is, once.
    deps_has timeout || { skip "no timeout on this machine"; return 0; }
    local rc=0
    proc_bounded 1 $_PR_HANG || rc=$?
    assert_eq "$rc" "124"
}

#[test]
it_answers_124_where_timeout_had_to_kill() {
    # `timeout` answers 137 then, which a command killed by another answers too;
    # which of the two it was is told by whether the limit had passed.
    _pr_begin
    printf '#!/bin/sh\n[ "$1" = --version ] && { echo "timeout (GNU coreutils) 9.4"; exit 0; }\nprintf "%%s|" "$@" > "%s/args"\nexit 137\n' "$_PRT" > "$_PRT/bin/timeout"
    # A clock that moves a minute a look.
    printf '#!/bin/sh\nn=$(cat "%s/n" 2>/dev/null || echo 0); n=$((n + 60)); echo "$n" > "%s/n"; echo "$n"\n' "$_PRT" "$_PRT" > "$_PRT/bin/date"
    chmod +x "$_PRT/bin/timeout" "$_PRT/bin/date"
    local out
    out="$(PATH="$_PRT/bin:$PATH" bash -c '. "$1/init"; use proc; unset EPOCHSECONDS; proc_bounded 20 some-tool a "b c"; printf "%s;" "$?"; proc_bounded 90 some-tool; printf "%s" "$?"' _ "$NUTSHELL_ROOT" 2>/dev/null)"
    # `some-tool` is no command, so it is made one for `timeout` to be asked at all.
    assert_eq "$out" "127;127"
    printf '#!/bin/sh\n' > "$_PRT/bin/some-tool"; chmod +x "$_PRT/bin/some-tool"
    out="$(PATH="$_PRT/bin:$PATH" bash -c '. "$1/init"; use proc; unset EPOCHSECONDS; proc_bounded 20 some-tool a "b c"; printf "%s;" "$?"; proc_bounded 90 some-tool; printf "%s" "$?"' _ "$NUTSHELL_ROOT" 2>/dev/null)"
    assert_eq "$out" "124;137"
    assert_contains "$(cat "$_PRT/args")" "|90|some-tool|"
    _pr_end
}

#[test]
it_stops_one_that_does_not_heed_being_asked() {
    _pr_begin
    deps_hide timeout
    local rc=0
    PATH="$_PRT/bin:$PATH" proc_bounded 5 bash -c 'trap "" TERM; while :; do :; done' || rc=$?
    assert_eq "$rc" "124"
    _pr_end
}

# _pr_child <how> -> runs a command that starts a child and hangs, through a pipe
# the child holds; what is left running is in `_PRT/child`
_pr_child() {
    PATH="$_PRT/bin:$PATH" proc_bounded "$1" sh -c 'tail -f /dev/null & echo $! > "$0/child"; echo started; wait' "$_PRT"
}

#[test]
it_ends_what_the_command_started_so_a_reader_does_not_wait_on_it() {
    _pr_begin
    local out child
    deps_hide timeout
    # Read to its end: a child left holding the pipe would keep this here for good.
    out="$(_pr_child 5)"
    assert_eq "$out" "started"
    child="$(cat "$_PRT/child")"
    assert_ne "$child" ""
    assert_fails _pr_gone "$BASHPID" "the control"
    assert_ok _pr_gone "$child"
    _pr_end
}

#[test]
it_ends_what_the_command_started_through_timeout_too() {
    deps_has timeout || { skip "no timeout on this machine"; return 0; }
    _pr_begin
    rm "$_PRT/bin/sleep"
    local out; out="$(_pr_child 1)"
    assert_eq "$out" "started"
    assert_ok _pr_gone "$(cat "$_PRT/child")"
    _pr_end
}

#[test]
it_refuses_a_limit_that_is_no_whole_number_of_seconds() {
    local v out rc
    for v in "" 0 -1 1.5 x "1 2" 0x5; do
        rc=0; out="$(proc_bounded "$v" printf ran 2>&1)" || rc=$?
        assert_eq "$rc" "2" "[$v]"
        assert_not_contains "$out" "ran" "[$v]"
        assert_contains "$out" "proc_bounded" "[$v]"
    done
    rc=0; proc_bounded 5 2>/dev/null || rc=$?
    assert_eq "$rc" "2" "no command"
}

#[test]
it_holds_under_set_e_and_a_changed_ifs() {
    local out
    out="$(bash -c '. "$1/init"; use proc; set -eu; IFS=:; deps_hide timeout; proc_bounded 30 printf "%s." a:b c; proc_bounded 30 false || printf "rc%s" "$?"; printf " on [%s]" "$IFS"' _ "$NUTSHELL_ROOT" 2>&1)"
    assert_eq "$out" "a:b.c.rc1 on [:]"
}

#[test]
it_runs_the_floor_under_a_posix_shell() {
    command -v dash >/dev/null 2>&1 || { skip "no dash on this machine"; return 0; }
    _pr_begin
    local out
    out="$(PATH="$_PRT/bin:$PATH" dash -c '. "$1/lib/shell.sh"
        _nut_bounded 30 sh -c "printf out; exit 7"; printf ":%s " "$?"
        IFS=:; _nut_bounded 5 sh -c "tail -f /dev/null & echo \$! > \"\$0/child\"; wait" "$2"; printf "%s" "$?"' _ "$NUTSHELL_ROOT" "$_PRT" 2>&1)"
    assert_eq "$out" "out:7 124"
    assert_ok _pr_gone "$(cat "$_PRT/child")"
    _pr_end
}

#[test]
it_leaves_no_timer_behind_a_command_that_ended() {
    # The timer's own process is gone once the run is; the second it was asleep
    # in ends by itself.
    deps_hide timeout
    local before after
    proc_bounded 600 true
    after="$(ps -A -o ppid= 2>/dev/null)" || { skip "no ps on this machine"; return 0; }
    before="$BASHPID"
    # Only `ps` and the capture around it are this shell's children now.
    assert_ok test "$(printf '%s\n' "$after" | awk -v p="$before" '$1 == p' | wc -l)" -le 1
}
#[test]
it_answers_the_same_under_set_e_where_the_command_is_stopped() {
    # The timer is a subshell, which has the caller's `set -e`, in dash even where
    # the caller is on the left of `||`; a `wait` cut short ended it before it had
    # said what it did, or killed what does not heed being asked.
    _pr_begin
    local sh body want out
    for sh in bash dash; do
        command -v "$sh" >/dev/null 2>&1 || continue
        for body in "tail -f /dev/null" "sh -c 'trap \"\" TERM; while :; do :; done'"; do
            out="$(PATH="$_PRT/bin:$PATH" "$sh" -c '. "$1/lib/shell.sh"; set -e; eval "_nut_bounded 3 $2" || printf "or%s;" "$?"
                (set -e; eval "_nut_bounded 3 $2"; printf "not here"); printf "%s" "$?"' _ "$NUTSHELL_ROOT" "$body" 2>&1)" || true
            assert_contains "$out" "or124;" "$sh: $body"
            assert_not_contains "$out" "not here" "$sh: $body"
            PATH="$_PRT/bin:$PATH" "$sh" -c '. "$1/lib/shell.sh"; set -e; eval "_nut_bounded 3 $2"' _ "$NUTSHELL_ROOT" "$body" >/dev/null 2>&1
            assert_eq "$?" "124" "$sh, bare: $body"
        done
    done
    _pr_end
}

#[test]
it_kills_a_child_that_does_not_heed_being_asked_under_set_e() {
    _pr_begin
    local sh
    for sh in bash dash; do
        command -v "$sh" >/dev/null 2>&1 || continue
        rm -f "$_PRT/child"
        PATH="$_PRT/bin:$PATH" "$sh" -c '. "$1/lib/shell.sh"; set -e; _nut_bounded 3 sh -c "(trap \"\" TERM; while :; do :; done) & echo \$! > \"\$0/child\"; wait" "$2" || :' _ "$NUTSHELL_ROOT" "$_PRT" >/dev/null 2>&1
        assert_ok _pr_gone "$(cat "$_PRT/child")"
    done
    _pr_end
}

#[test]
it_does_not_wait_out_the_limit_where_the_timer_cannot_be_told() {
    # With TERM ignored from the start no shell can trap it, so the timer has to
    # see for itself that the command is gone. A limit of a minute, and what is
    # checked is that nothing near it passed.
    local sh t0
    for sh in bash dash; do
        command -v "$sh" >/dev/null 2>&1 || continue
        t0=$SECONDS
        ( trap '' TERM; "$sh" -c '. "$1/lib/shell.sh"; _nut_bounded 60 true' _ "$NUTSHELL_ROOT" )
        assert_ok test "$(( SECONDS - t0 ))" -lt 20
    done
}

#[test]
it_gives_the_commands_status_where_a_trap_ran_meanwhile() {
    # The trap outlasts the command: it lets it end and then waits until it is
    # gone, so the `wait` it cut short is the last there was.
    _pr_begin
    local how out sh
    for how in "" timeout; do
        for sh in bash dash; do
            command -v "$sh" >/dev/null 2>&1 || continue
            # dash has the timer alone.
            [ "$sh$how" = "dash" ] && continue
            rm -f "$_PRT/go" "$_PRT/up"
            out="$("$sh" -c '
                if [ -n "$BASH_VERSION" ]; then . "$1/init"; use proc; [ -z "$3" ] || deps_hide "$3"
                else . "$1/lib/shell.sh"; proc_bounded() { _nut_bounded "$@"; }; fi
                trap "touch \"$2/go\"; while [ ! -e \"$2/over\" ]; do :; done; rm \"$2/over\"" USR1
                me=$$; ( while [ ! -e "$2/up" ]; do :; done; kill -USR1 "$me" ) &
                proc_bounded 30 sh -c "touch \"\$0/up\"; while [ ! -e \"\$0/go\" ]; do :; done; touch \"\$0/over\"; exit 7" "$2"
                printf "%s" "$?"' _ "$NUTSHELL_ROOT" "$_PRT" "$how" 2>&1)"
            assert_eq "$out" "7" "$sh, hidden: [$how]"
        done
    done
    _pr_end
}

#[test]
it_leaves_no_sleep_that_holds_what_the_caller_has_open() {
    # A `sleep` left behind held a lock or a pipe of the caller's for its second.
    # This one never ends by itself, and the command waits until it is there.
    _pr_begin
    printf '#!/bin/sh\necho $$ > "%s/asleep"\nexec tail -f /dev/null\n' "$_PRT" > "$_PRT/bin/sleep"
    local sh
    for sh in bash dash; do
        command -v "$sh" >/dev/null 2>&1 || continue
        rm -f "$_PRT/asleep"
        PATH="$_PRT/bin:$PATH" "$sh" -c '. "$1/lib/shell.sh"; _nut_bounded 30 sh -c "while [ ! -s \"\$0/asleep\" ]; do :; done" "$2"' _ "$NUTSHELL_ROOT" "$_PRT"
        assert_eq "$?" "0" "$sh"
        assert_ok _pr_gone "$(cat "$_PRT/asleep")"
    done
    _pr_end
}


# --- the two callers ----------------------------------------------------------

#[test]
it_gives_up_on_a_live_remote_that_never_answers() {
    # The stand-in is a git whose `ls-remote` connects and hears nothing: it has
    # a child of its own on the pipe, as git has for http.
    _pr_begin
    printf '#!/bin/sh\ncase "$*" in *ls-remote*) tail -f /dev/null & echo $! > "%s/child"; wait ;; *) exec "%s" "$@" ;; esac\n' \
        "$_PRT" "$(command -v git)" > "$_PRT/bin/git"
    chmod +x "$_PRT/bin/git"
    local out
    out="$(PATH="$_PRT/bin:$PATH" bash -c '. "$1/init"; use git; deps_hide timeout; git_trunk --remote --live dev; printf "rc%s" "$?"' _ "$NUTSHELL_ROOT" 2>&1)"
    assert_eq "$out" "rc1"
    assert_ok _pr_gone "$(cat "$_PRT/child")"
    _pr_end
}

#[test]
it_ends_the_child_of_a_shell_that_hangs_when_it_is_asked() {
    _pr_begin
    printf '#!/bin/sh\ntail -f /dev/null & echo $! > "%s/child"; wait\n' "$_PRT" > "$_PRT/hung"; chmod +x "$_PRT/hung"
    PATH="$_PRT/bin:$PATH" NUT_SHELL_PROBE_S=3 bash -c '. "$1/lib/shell.sh"; nut_shell_ok "$2/hung"' _ "$NUTSHELL_ROOT" "$_PRT"
    assert_eq "$?" "1"
    assert_ok _pr_gone "$(cat "$_PRT/child")"
    assert_ok nut_shell_ok "$BASH"
    _pr_end
}

# --- apart from its caller ----------------------------------------------------

# _pr_apart_each <body> -> the body with each way there is of starting one apart, as
# `_pr_way`: with `setsid`, with `perl` where that is hidden, and with neither
_pr_apart_each() {
    local _pr_way
    for _pr_way in "" "setsid" "setsid perl"; do
        # shellcheck disable=SC2086
        ( deps_forget; deps_hide $_pr_way; "$1" ) || return 1
    done
}

# _pr_come <file> -> waits until something is in the file, five seconds at most
_pr_come() {
    local n=0
    until [ -s "$1" ]; do n=$((n + 1)); [ "$n" -lt 500 ] || return 1; read -r -t 0.01 _ <> <(:) || :; done
}

# _pr_prog <name> <body> -> a program of that name in the scratch directory
_pr_prog() { printf '#!/bin/sh\n%s\n' "$2" > "$_PRT/$1"; chmod +x "$_PRT/$1"; }

_pr_says_itself() {
    local pid
    rm -f "$_PRT/log" "$_PRT/done"; printf 'before\n' > "$_PRT/log"
    pid="$(proc_apart "$_PRT/log" "$_PRT/says" 'a  b' '*' '')"
    assert_ok _pr_come "$_PRT/done"
    assert_eq "$(cat "$_PRT/log")" "before
pid $pid
3 [a  b] [*] []
stdin []
to stderr" "without: ${_pr_way:-nothing}"
}
#[test]
it_starts_a_program_apart_with_its_arguments_and_adds_what_it_says_to_the_file() {
    _pr_begin
    _pr_prog says 'echo "pid $$"; echo "$# [$1] [$2] [$3]"; echo "stdin [$(cat)]"; echo "to stderr" >&2; echo 1 > "${0%/*}/done"'
    _pr_apart_each _pr_says_itself || assert_eq "one of them" "all well"
    _pr_end
}

_pr_outlives() {
    local pid out
    # The start is in a shell of its own that ends at once, and its output is read
    # through a pipe, which a child that held it would keep open.
    out="$(bash -c '. "$1/init"; use proc deps; deps_hide $3; proc_apart "$2/log" tail -f /dev/null' _ "$NUTSHELL_ROOT" "$_PRT" "$_pr_way")"
    pid="$out"
    assert_ok kill -0 "$pid"
    if [ "$_pr_way" != "setsid perl" ]; then
        assert_eq "$(ps -o sid= -p "$pid" | tr -d ' ')" "$pid" "a session of its own without: ${_pr_way:-nothing}"
    fi
    kill "$pid"
    assert_ok _pr_gone "$pid"
}
#[test]
it_leaves_a_program_started_apart_running_when_its_caller_has_ended() {
    _pr_begin
    _pr_apart_each _pr_outlives || assert_eq "one of them" "all well"
    _pr_end
}

_pr_stays() {
    # The program sends them to itself, so each is acted on before its next line.
    local signals="INT QUIT"
    [ "$_pr_way" != "setsid perl" ] || signals="$signals HUP"
    rm -f "$_PRT/done"
    # shellcheck disable=SC2086
    proc_apart "$_PRT/log" "$_PRT/signals" $signals > /dev/null
    assert_ok _pr_come "$_PRT/done"
    assert_eq "$(cat "$_PRT/done" 2>/dev/null)" "$signals" "without: ${_pr_way:-nothing}"
}
#[test]
it_starts_a_program_apart_that_heeds_no_interrupt_and_no_hang_up_it_can_be_sent() {
    _pr_begin
    _pr_prog signals 'for s in "$@"; do kill -"$s" "$$"; done; echo "$*" > "${0%/*}/done"'
    _pr_apart_each _pr_stays || assert_eq "one of them" "all well"
    _pr_end
}

_pr_holds_nothing() {
    local pid; rm -f "$_PRT/fds"
    exec 3> "$_PRT/three" 9> "$_PRT/nine" 12> "$_PRT/twelve"
    pid="$(proc_apart "$_PRT/log" "$_PRT/lists" "$_PRT")"
    exec 3>&- 9>&- 12>&-
    assert_ok _pr_come "$_PRT/done"; rm "$_PRT/done"
    assert_eq "$(grep -c -E 'three|nine|twelve|pipe:' "$_PRT/fds")" "0" "without: ${_pr_way:-nothing}: $(cat "$_PRT/fds")"
    assert_contains "$(cat "$_PRT/fds")" "$_PRT/log"
}
#[test]
it_gives_a_program_started_apart_none_of_the_callers_descriptors() {
    [ -d /proc/self/fd ] || { skip "nothing here lists what a process holds"; return 0; }
    _pr_begin
    _pr_prog lists 'for f in /proc/$$/fd/*; do readlink "$f"; done > "$1/fds"; echo 1 > "$1/done"'
    _pr_apart_each _pr_holds_nothing || assert_eq "one of them" "all well"
    _pr_end
}

#[test]
it_starts_nothing_apart_that_it_cannot() {
    _pr_begin
    a_function() { :; }
    : > "$_PRT/plain"
    local want log what
    local rc out
    for out in "2|$_PRT/log" "2||ls" "2|$_PRT/log|a_function" "2|$_PRT/log|export" "127|$_PRT/log|no-such-program" "127|$_PRT/log|$_PRT/none/x" "2|$_PRT/log|$_PRT/plain" "2|$_PRT/log|$_PRT" "1|$_PRT/none/log|ls"; do
        IFS='|' read -r want log what <<< "$out"
        rc=0; out="$(proc_apart "$log" ${what:+"$what"} 2>"$_PRT/err")" || rc=$?
        assert_eq "$rc:$out" "$want:" "${what:-no command} to ${log:-no file}"
        assert_contains "$(cat "$_PRT/err")" "[ERROR] proc_apart: "
    done
    _pr_end
}

#[test]
it_starts_the_program_where_a_builtin_has_its_name() {
    _pr_begin
    assert_ok proc_apart "$_PRT/log" printf '%s' said >/dev/null
    assert_ok _pr_come "$_PRT/log"
    assert_eq "$(cat "$_PRT/log")" "said"
    printf '#!/no/such/interpreter\n' > "$_PRT/none"; chmod +x "$_PRT/none"; : > "$_PRT/log"
    assert_ok proc_apart "$_PRT/log" "$_PRT/none" >/dev/null
    assert_ok _pr_come "$_PRT/log"
    assert_contains "$(cat "$_PRT/log")" "$_PRT/none" "what cannot be run says so in the file"
    _pr_end
}

#[test]
it_starts_one_apart_under_job_control_set_e_and_a_callers_splitting() {
    _pr_begin
    _pr_prog says 'echo "$$" > "${0%/*}/done"'
    local pid
    pid="$(set -emu; IFS=/; proc_apart "$_PRT/log" "$_PRT/says")"
    assert_ok _pr_come "$_PRT/done"
    assert_eq "$pid" "$(cat "$_PRT/done")"
    _pr_end
}
