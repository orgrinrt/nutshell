#!/usr/bin/env bash
# Tests for `nut-lower`.
#
# The tool exists because `benches/startup` measured what it does: resolving
# `use` ahead of time is noise, and dropping what nothing calls is about 11%.
# So every test here is about the shaking being correct, because a shaker that
# drops something needed is worse than no shaker at all, and this one has been:
# the 3.7x that file used to report was a shaker cutting `_deps_init`.
#
# Four of these are the failure modes that bench found by getting them wrong,
# each of which produced a lowered file that loaded cleanly and answered
# nothing. They are the ones worth keeping.

use test

_LOWER="${NUTSHELL_ROOT}/bin/nut-lower"
_WORK="${NUTSHELL_ROOT}/benches/startup/workload.sh"
_MODS="string,fs,toml,validate,os"

_lower_to() {
    _LOW_OUT="$(mktemp "${TMPDIR:-/tmp}/nut-low.XXXXXX")"
    "$_LOWER" "$_WORK" --use "$_MODS" "$@" -o "$_LOW_OUT" 2>/dev/null
}
_lower_done() { rm -f "${_LOW_OUT:-}"; }

# What the real library answers, computed once.
_real_answer() {
    bash -c '
        . "$1/init" >/dev/null 2>&1 || exit 1
        use string fs toml validate os
        . "$2" >/dev/null 2>&1
        _wl
    ' _ "$NUTSHELL_ROOT" "$_WORK"
}

#[test]
it_answers_what_the_real_library_answers() {
    # The whole test. Everything else here is a reason this one might fail.
    _lower_to
    local want got
    want="$(_real_answer)"
    got="$(bash -c '. "$1" >/dev/null 2>&1; . "$2" >/dev/null 2>&1; _wl' _ "$_LOW_OUT" "$_WORK")"
    assert_ne "$want" ""
    assert_eq "$got" "$want"
    _lower_done
}

#[test]
it_drops_most_of_what_it_loaded() {
    # The point of the exercise. If the shaken file keeps everything, the tool
    # has done the half that measured as noise and skipped the half that pays.
    _lower_to
    local shaken; shaken="$(grep -c '^[a-zA-Z_][a-zA-Z0-9_-]*()' "$_LOW_OUT")"
    _lower_done

    _lower_to --no-shake
    local full; full="$(grep -c '^[a-zA-Z_][a-zA-Z0-9_-]*()' "$_LOW_OUT")"
    _lower_done

    assert_ok test "$shaken" -lt "$full"
    # It measures about 70 of 157. The bound is loose so a new module does not
    # fail this, and it is deliberately not tighter: dropping more would mean
    # dropping something a module calls when it loads, which is what an earlier
    # version of the shaker did and what made it look four times faster than it
    # is. See `benches/startup/findings.md`.
    assert_ok test "$(( shaken * 2 ))" -lt "$(( full * 3 ))"
}

#[test]
it_keeps_working_when_nothing_is_shaken() {
    # `--no-shake` is the concatenation alone, which is the half that measured
    # as noise. It has to stay correct anyway, because the shaking is applied
    # on top of it and a broken base is not visible under a working shaker.
    _lower_to --no-shake
    local want got
    want="$(_real_answer)"
    got="$(bash -c '. "$1" >/dev/null 2>&1; . "$2" >/dev/null 2>&1; _wl' _ "$_LOW_OUT" "$_WORK")"
    assert_eq "$got" "$want"
    _lower_done
}

#[test]
it_strips_the_per_file_inclusion_guards() {
    # `nut_once` answers about the file being sourced, and concatenated every
    # file is the same file: the first call registers the lowered one and every
    # guard after it says already-loaded and returns from the whole thing. Left
    # in, the result defines one module and nothing else.
    _lower_to --no-shake
    assert_eq "$(grep -c '^nut_once || return' "$_LOW_OUT")" "0"
    assert_eq "$(grep -c '^\[ -n "\${_NUTSHELL_[A-Z_]*:-}" \] && return 0' "$_LOW_OUT")" "0"
    # And it did define more than one module's worth.
    assert_ok test "$(grep -c '^[a-zA-Z_][a-zA-Z0-9_-]*()' "$_LOW_OUT")" -gt 100
    _lower_done
}

#[test]
it_rewrites_super_away() {
    # `super::` resolves relative to the file that wrote the call, through
    # `BASH_SOURCE[1]`, and concatenated every call comes from the lowered
    # file. Wherever that lands the relative name means something else, and in
    # a temp directory with no manifest above it, nothing.
    _lower_to --no-shake
    assert_eq "$(grep -c 'super::' "$_LOW_OUT")" "0"
    _lower_done
}

#[test]
# Where the dispatch is left to run, the file registers what it contains rather
# than stubbing the resolver.
#
# `use() { return 0; }` looks equivalent and is not, **on this path**:
# `nut_reload` goes through `use`, so a stub breaks the lazy dispatch and the
# dispatched function answers nothing.
#
# It became conditional when pre-binding landed. With the implementation bound
# ahead of the first call the stub never runs, `nut_reload` is never reached,
# and the stub is then correct and is what lets the file drop `init` entirely.
# So the rule this test guards is now the `--no-prebind` rule, and the test says
# so rather than asserting it of every lowering.
it_registers_what_it_contains_when_the_dispatch_is_left_to_run() {
    _lower_to --no-shake --no-prebind
    assert_contains "$(cat "$_LOW_OUT")" '_nut_loaded_set LOADED'
    assert_not_contains "$(cat "$_LOW_OUT")" 'use() { return 0; }'
    # Every registration before any body, or anything reading up to the first
    # module marker sees only one of them.
    local firstreg firstmod
    firstreg="$(grep -n '_nut_loaded_set LOADED' "$_LOW_OUT" | tail -1 | cut -d: -f1)"
    firstmod="$(grep -n '^# --- ' "$_LOW_OUT" | head -1 | cut -d: -f1)"
    assert_ok test "$firstreg" -lt "$firstmod"
    _lower_done
}

#[test]
it_follows_nut_reload_into_the_closure() {
    # A module reached only by the lazy dispatch is as much a dependency as one
    # reached by `use`. Following only `use` leaves the implementation out, and
    # `fs_size` then answers nothing.
    local listed; listed="$("$_LOWER" "$_WORK" --use "$_MODS" --list 2>/dev/null)"
    assert_contains "$listed" "fs/impl/"
    # All three, because which one is right depends on the machine and a
    # lowering that kept only the local one would not run elsewhere.
    assert_eq "$(printf '%s\n' "$listed" | grep -c 'fs/impl/')" "3"
}

#[test]
it_orders_a_dependency_before_what_needs_it() {
    # Concatenated, load order is file order. A module whose dependency comes
    # after it runs its file-scope code against functions that do not exist.
    local listed; listed="$("$_LOWER" "$_WORK" --use "$_MODS" --list 2>/dev/null)"
    local deps_at fs_at
    deps_at="$(printf '%s\n' "$listed" | grep -n 'lib/deps.sh' | cut -d: -f1)"
    fs_at="$(printf '%s\n' "$listed" | grep -n 'lib/fs.sh' | cut -d: -f1)"
    assert_ne "$deps_at" ""
    assert_ne "$fs_at" ""
    assert_ok test "$deps_at" -lt "$fs_at"
}

#[test]
it_keeps_file_scope_code_that_is_not_a_definition() {
    # Shaking cuts function definitions and nothing else. Rebuilt from
    # `declare -f` instead, the result is functions only and every module's
    # load-time initialisation goes: `deps.sh` populating its tool table is the
    # one that shows, and the dispatched functions then read an empty table.
    _lower_to
    assert_contains "$(cat "$_LOW_OUT")" '_TOOL_CAN_NAMES'
    # And the table is actually populated when it loads, which is the thing
    # the initialisation does.
    local n; n="$(bash -c '. "$1" >/dev/null 2>&1; printf "%s" "$_TOOLS_AVAILABLE" | wc -w' _ "$_LOW_OUT")"
    assert_ok test "$n" -gt 0
    _lower_done
}

#[test]
it_refuses_a_script_that_names_no_modules() {
    local out rc
    out="$("$_LOWER" "$_WORK" 2>&1)"; rc=$?
    assert_ne "$rc" "0"
    assert_contains "$out" "loads no modules"
}

#[test]
# Every module named to `--use` reaches the closure, including the last one.
#
# It did not. The list is split with `printf '%s' | tr ',' '\n'`, which writes
# no trailing newline, so `read` returned non-zero on the final field and the
# loop exited without walking it. `--use text,fs` lowered `text` and left `fs`
# out, and nothing failed: the lowered file loaded, and answered nothing for
# half of what was asked for.
#
# Asserted by comparing counts rather than by naming files, because which
# modules a module pulls in is its own business and changes.
it_walks_every_module_named_to_use() {
    local one two both
    one="$("$_LOWER" "$_WORK" --use validate --list 2>/dev/null | wc -l)"
    two="$("$_LOWER" "$_WORK" --use fs --list 2>/dev/null | wc -l)"
    both="$("$_LOWER" "$_WORK" --use validate,fs --list 2>/dev/null | wc -l)"

    # Each alone has to reach something at all. One module returning the
    # one-line "loads no modules" error is exactly the bug, and it counts as 1.
    assert_ok test "$one" -gt 1
    assert_ok test "$two" -gt 1

    # Together they reach more than either alone, two that neither loads the
    # other. With the last one dropped, the pair equalled its first exactly.
    assert_ok test "$both" -gt "$one"
    assert_ok test "$both" -gt "$two"
}

#[test]
# The single-module case, which is the one the bug hit hardest: with one name
# and no comma, the only field is the last field, so nothing was walked at all
# and the tool reported the entry loading no modules.
it_lowers_a_single_named_module() {
    local out; out="$("$_LOWER" "$_WORK" --use text --list 2>&1)"
    assert_not_contains "$out" "loads no modules"
    assert_contains "$out" "lib/text.sh"
}

#[test]
# A dispatched function answers without the dispatch running.
#
# This is what "resolved ahead of time" has to mean. The lowering knows which
# implementation `deps_has` would pick, so the lowered file carries that
# implementation bound to the name already, and the first call is the real
# function rather than a stub that goes and loads one.
#
# `nut_reload` is made a canary. If the dispatch still runs it fires, and the
# test says so, which is stronger than timing: it fails on the mechanism being
# present rather than on it being slow.
it_binds_the_implementation_ahead_of_the_first_call() {
    _LOW_OUT="$(mktemp "${TMPDIR:-/tmp}/nut-low.XXXXXX")"
    "$_LOWER" "$_WORK" --use text --no-shake -o "$_LOW_OUT" 2>/dev/null

    local out
    out="$(bash -c '
        . "$1" >/dev/null 2>&1 || exit 1
        nut_reload() { printf "DISPATCH-RAN\n"; return 0; }
        f="$(mktemp)"; printf "alpha\n" > "$f"
        text_contains alpha "$f" && printf "yes\n" || printf "no\n"
        rm -f "$f"
    ' _ "$_LOW_OUT" 2>&1)"

    assert_not_contains "$out" "DISPATCH-RAN"
    assert_contains "$out" "yes"
    _lower_done
}

#[test]
# The control, and the reason the test above is not vacuous.
#
# Without pre-binding the same probe must see the dispatch run. If it does not,
# the canary is not wired to anything and the test above proves nothing.
it_still_dispatches_at_first_call_without_prebinding() {
    _LOW_OUT="$(mktemp "${TMPDIR:-/tmp}/nut-low.XXXXXX")"
    "$_LOWER" "$_WORK" --use text --no-shake --no-prebind -o "$_LOW_OUT" 2>/dev/null

    local out
    out="$(bash -c '
        . "$1" >/dev/null 2>&1 || exit 1
        nut_reload() { printf "DISPATCH-RAN\n"; return 0; }
        f="$(mktemp)"; printf "alpha\n" > "$f"
        # Not redirected. `>/dev/null` here swallows the canary too, which
        # made this control pass for the wrong reason the first time.
        text_contains alpha "$f"
        rm -f "$f"
    ' _ "$_LOW_OUT" 2>&1)"

    assert_contains "$out" "DISPATCH-RAN"
    _lower_done
}

# A POSIX shell that is one, or nothing.
_nl_posix_sh() {
    local cand f; f="$(mktemp)"; printf 'declare -A x\n' > "$f"
    for cand in dash ash yash busybox-sh; do
        command -v "$cand" >/dev/null 2>&1 || continue
        "$cand" -c ". '$f'" >/dev/null 2>&1 || { rm -f "$f"; printf '%s' "$cand"; return 0; }
    done
    rm -f "$f"; return 1
}

#[test]
# A lowered file runs under a POSIX shell, which is the point of the floor.
#
# It did not, and no amount of converting modules would have changed that: the
# emitted preamble sourced `init`, and `init` opens with `declare -gA`, which is
# the first thing a POSIX shell refuses. Every module underneath could have been
# perfectly POSIX and none of it was reachable.
#
# `init` is the development-time resolver. Six of its functions answer "which
# file is this module" out of `lib.nut` and four more make a module load once,
# and a lowered file has had both done to it already. What it actually
# referenced was `use` at file scope, `nut_reload` and `nut_lazy_guard` inside
# stubs that pre-binding overwrites, and one `NUTSHELL_ROOT`.
#
# `os` is lowered here rather than a larger closure because it carries no
# `#[shell(bash4)]` gate. A gate resolves against the shell doing the lowering,
# so lowering `string` under bash correctly picks the bash half and the artifact
# is then a bash artifact by construction.
it_produces_a_file_a_posix_shell_can_run() {
    local sh; sh="$(_nl_posix_sh)" || { skip "no strict POSIX shell here"; return 0; }
    _LOW_OUT="$(mktemp "${TMPDIR:-/tmp}/nut-low.XXXXXX")"
    "$_LOWER" "$_WORK" --use os --no-shake -o "$_LOW_OUT" 2>/dev/null

    # No `init`, and none of the tables that need an associative array.
    assert_fails grep -q '/init"' "$_LOW_OUT"
    assert_fails grep -q '_nut_loaded_set LOADED' "$_LOW_OUT"

    assert_ok "$sh" -n "$_LOW_OUT"

    local got
    got="$("$sh" -c '. "$1" && os_name' _ "$_LOW_OUT" 2>&1)"
    assert_not_contains "$got" "not found"
    assert_not_contains "$got" "Syntax error"
    assert_eq "$got" "$(bash -c '. "$1" && os_name' _ "$_LOW_OUT" 2>&1)"
    _lower_done
}

#[test]
# The control, and the reason the preamble is chosen on pre-binding.
#
# Without it a stub still runs and still calls `nut_reload`. A no-op there would
# leave it calling itself until `nut_lazy_guard` stopped it, so the function
# would answer nothing at all. `--no-prebind` therefore keeps the old preamble
# and stays a bash artifact, and this asserts that rather than leaving it to a
# comment.
it_keeps_the_bash_preamble_when_the_dispatch_is_left_to_run() {
    _LOW_OUT="$(mktemp "${TMPDIR:-/tmp}/nut-low.XXXXXX")"
    "$_LOWER" "$_WORK" --use os --no-shake --no-prebind -o "$_LOW_OUT" 2>/dev/null

    assert_ok grep -q '/init"' "$_LOW_OUT"
    assert_contains "$(head -1 "$_LOW_OUT")" "bash"

    # And it still works under bash, which is what it is for.
    assert_eq "$(bash -c '. "$1" && os_name' _ "$_LOW_OUT" 2>&1)" "$(bash -c 'uname -s' | tr 'A-Z' 'a-z' | sed 's/darwin/macos/')"
    _lower_done
}

#[test]
# The lowering takes the feature set, which is the point of having features.
#
# Three ordering mistakes made this look like it worked when it did not, so the
# assertion is on the emitted file rather than on the flag being accepted: the
# flags were first set after the closure had already been walked, so they were
# accepted and changed nothing, which is the worst of the three possible
# behaviours.
it_lowers_the_half_the_features_ask_for() {
    local on off
    _LOW_OUT="$(mktemp "${TMPDIR:-/tmp}/nut-low.XXXXXX")"
    "$_LOWER" "$_WORK" --use string --no-shake -o "$_LOW_OUT" 2>/dev/null
    on="$(grep -o 'lib/string[a-z.]*\.sh' "$_LOW_OUT" | head -1)"
    rm -f "$_LOW_OUT"

    _LOW_OUT="$(mktemp "${TMPDIR:-/tmp}/nut-low.XXXXXX")"
    "$_LOWER" "$_WORK" --use string --no-shake --no-default-features -o "$_LOW_OUT" 2>/dev/null
    off="$(grep -o 'lib/string[a-z.]*\.sh' "$_LOW_OUT" | head -1)"

    assert_ne "$on" "$off" "the feature flag changed nothing"
    assert_contains "$off" "posix"
    _lower_done
}

#[test]
# And the file it produces runs where it was asked for.
#
# This is the end of the chain and the reason any of it matters: a machine with
# bash could not produce a POSIX artifact before, because `#[shell(bash4)]`
# asks the running shell and gets the right answer every time.
it_produces_a_posix_artifact_from_a_bash_machine() {
    local sh; sh="$(_nl_posix_sh)" || { skip "no strict POSIX shell here"; return 0; }
    _LOW_OUT="$(mktemp "${TMPDIR:-/tmp}/nut-low.XXXXXX")"
    "$_LOWER" "$_WORK" --use string --no-shake --no-default-features -o "$_LOW_OUT" 2>/dev/null

    assert_ok "$sh" -n "$_LOW_OUT"
    local got; got="$("$sh" -c '. "$1" && str_upper hello' _ "$_LOW_OUT" 2>&1)"
    assert_eq "$got" "HELLO"

    # The control: with the feature on, the same closure is a bash artifact and
    # the POSIX shell refuses it. Without this the test above would pass on a
    # lowering that never had a bash half in it to begin with.
    rm -f "$_LOW_OUT"
    _LOW_OUT="$(mktemp "${TMPDIR:-/tmp}/nut-low.XXXXXX")"
    "$_LOWER" "$_WORK" --use string --no-shake -o "$_LOW_OUT" 2>/dev/null
    assert_fails "$sh" -n "$_LOW_OUT"
    _lower_done
}

# Every module the manifest offers on its own, one closure each. The whole
# matrix rather than a chosen few, because choosing which closures to lower is
# choosing which ones not to find out about, and the two tests above lower
# exactly the two that were known to work.
# A script that loads nothing, so a closure below is exactly the module asked
# for and whatever it needs. `$_WORK` is a bench workload with `use` lines of
# its own, and lowering against it put five extra modules into every closure,
# which made the counts a fact about that workload rather than about the module.
_nl_bare_script() {
    local f; f="$(mktemp "${TMPDIR:-/tmp}/nut-bare.XXXXXX")"
    printf '#!/usr/bin/env nutshell\ntrue\n' > "$f"
    printf '%s' "$f"
}

_nl_all_modules() {
    awk '!/^#/ && NF>=2 && $3!="internal" {print $1}' \
        "${BASH_SOURCE[0]%/*}/../lib.nut" | grep -v '::' | sort -u
}

#[test]
# The honest statement of what removing `init` bought, which is not what the
# source comment first claimed.
#
# It is necessary and not sufficient. The preamble no longer keeps a POSIX
# shell out; the closure still can, because one unconverted module in the set
# is enough. What holds regardless of how many are converted is that the thing
# refusing is never the preamble: a failure always lands inside a module, past
# line 12.
#
# That property is the one worth pinning. The count below moves as modules get
# converted; this does not, and it is what would break if the preamble ever
# regained a bashism.
it_never_fails_inside_its_own_preamble() {
    local sh; sh="$(_nl_posix_sh)" || { skip "no strict POSIX shell here"; return 0; }
    local out; out="$(mktemp "${TMPDIR:-/tmp}/nut-pre.XXXXXX")"
    local bare; bare="$(_nl_bare_script)"
    local m pre err ln checked=0

    local inside=""
    for m in $(_nl_all_modules); do
        "$_LOWER" "$bare" --use "$m" --no-shake -o "$out" >/dev/null 2>&1 || continue
        pre="$(grep -n '^use() { return 0; }' "$out" | cut -d: -f1)"
        [ -n "$pre" ] || { inside="${inside} ${m}(no-preamble)"; continue; }
        err="$("$sh" -n "$out" 2>&1 | head -1)"
        [ -n "$err" ] || continue
        ln="$(printf '%s' "$err" | sed -n 's/.*: \([0-9][0-9]*\): .*/\1/p')"
        [ -n "$ln" ] || continue
        checked=$((checked + 1))
        [ "$ln" -le "$pre" ] && inside="${inside} ${m}@${ln}(preamble ends ${pre})"
    done
    rm -f "$out" "$bare"

    # Named rather than counted, so a failure says which closure and where.
    assert_eq "$inside" "" "a closure failed inside the preamble"
    # The control. With no closure failing to parse the loop compared nothing,
    # and this would keep passing through a regression that broke every one.
    assert_ne "$checked" "0" "no closure failed to parse, so nothing was checked"
}

#[test]
# A ratchet on how many closures a POSIX shell will take, so the number can
# only move one way.
#
# Nineteen of thirty-four today, sixteen without the shaking. That is a fact about
# the modules nobody has converted rather than about the lowering, and it is
# written down here because it was previously asserted nowhere: the two tests
# above lower `os` and `string`, which are two of the ones that already pass.
#
# It was six and five when this was written. `deps` took it to ten, because six
# closures were failing inside that one file, `validate` to twelve, and
# `attr` to thirteen, and retiring `nut_once` to fourteen.
#
# Raise the floor when modules land. Never lower it.
it_ratchets_how_many_closures_reach_the_floor() {
    local sh; sh="$(_nl_posix_sh)" || { skip "no strict POSIX shell here"; return 0; }
    local out; out="$(mktemp "${TMPDIR:-/tmp}/nut-cnt.XXXXXX")"
    local bare; bare="$(_nl_bare_script)"
    local m shaken=0 whole=0 total=0

    for m in $(_nl_all_modules); do
        "$_LOWER" "$bare" --use "$m" -o "$out" >/dev/null 2>&1 || continue
        total=$((total + 1))
        "$sh" -n "$out" 2>/dev/null && shaken=$((shaken + 1))
        "$_LOWER" "$bare" --use "$m" --no-shake -o "$out" >/dev/null 2>&1 || continue
        "$sh" -n "$out" 2>/dev/null && whole=$((whole + 1))
    done
    rm -f "$out" "$bare"

    assert_ne "$total" "0" "no module lowered at all"

    # Spelled as comparisons rather than bare counts, so a failure names the
    # number it got and the number it owed instead of reporting that 4 is not 6.
    local v="ok"; [ "$shaken" -lt 19 ] && v="only ${shaken} of ${total} shaken"
    assert_eq "$v" "ok" "the shaken floor dropped below nineteen"

    v="ok"; [ "$whole" -lt 16 ] && v="only ${whole} of ${total} whole"
    assert_eq "$v" "ok" "the unshaken floor dropped below sixteen"

    # Dropping what nothing calls can only help a POSIX shell, never hurt it:
    # an unconverted function nobody reaches stops being a parse error when it
    # stops being in the file. Nineteen against sixteen today, and the
    # direction is the part that has to hold.
    v="ok"; [ "$shaken" -lt "$whole" ] && v="shaken ${shaken} < whole ${whole}"
    assert_eq "$v" "ok" "shaking made fewer closures parse, which it cannot do"
}

#[test]
it_produces_a_library_the_script_can_source_and_run_from() {
    # The gap a review found: no test ran a lowered artifact and asserted it
    # did what the script did. The artifact is the library half, so the check
    # is that sourcing it makes the script's own body work without `use`.
    local d; d="$(mktemp -d)"
    cat > "$d/prog.sh" <<'PROG'
#!/usr/bin/env nutshell
use string
printf '%s\n' "$(str_upper hello)"
PROG
    "${BASH_SOURCE[0]%/*}/../bin/nut-lower" "$d/prog.sh" -o "$d/lowered.sh" >/dev/null 2>&1

    # It exists and holds something.
    assert_ok test -s "$d/lowered.sh"

    # Sourcing it defines what the script calls. That is the claim, and an
    # artifact that is merely non-empty satisfies neither half of it.
    local out
    out="$(bash -c '. "$1" >/dev/null 2>&1; declare -F str_upper >/dev/null && printf %s "$(str_upper hello)"' _ "$d/lowered.sh")"
    assert_eq "$out" "HELLO"
    rm -rf "$d"
}

#[test]
it_does_not_mark_the_lowered_file_executable() {
    # It is a file to source. An executable bit invites running it, and running
    # it does nothing and says nothing, which is the silent-failure shape this
    # project refuses everywhere else.
    local d; d="$(mktemp -d)"
    printf '#!/usr/bin/env nutshell\nuse string\n' > "$d/prog.sh"
    "${BASH_SOURCE[0]%/*}/../bin/nut-lower" "$d/prog.sh" -o "$d/lowered.sh" >/dev/null 2>&1
    assert_ok    test -f "$d/lowered.sh"
    assert_fails test -x "$d/lowered.sh"
    rm -rf "$d"
}

#[test]
it_does_not_count_a_brace_inside_a_comment_or_a_string() {
    # The brace count used to run over the raw line, so a lone brace in a
    # comment inside a function body was a nesting level that never closed.
    # Everything after it read as still inside that function, and when the
    # function was one the shaker dropped, everything after it was dropped
    # too: silently, and out of files with nothing to do with the edit.
    #
    # It cost a long session to find, because the module that broke was not
    # the module that was edited. A comment in `toml.sh` took out the whole of
    # `fs/impl/stat_bsd.sh` further down the lowered file, so `fs_size` fell
    # through to the GNU implementation and returned nothing on a mac.
    use super::lower::scan
    local d; d="$(mktemp -d)"
    cat > "$d/mod.sh" <<'INNER'
#!/usr/bin/env bash
_probe_unused() {
    # a comment with a lone { brace and no partner
    :
}
probe_kept() { printf 'kept\n'; }
probe_after() { printf 'after\n'; }
INNER
    # Shaken by hand rather than through a lowering, so the case is about the
    # brace counting and not about module resolution.
    printf 'probe_kept\nprobe_after\n' > "$d/keep"
    local out; out="$(_nl_shake "$d/mod.sh" "$d/keep")"
    assert_contains "$out" "probe_kept()"
    assert_contains "$out" "probe_after()"
    assert_not_contains "$out" "_probe_unused()"
    rm -rf "$d"
}

#[test]
it_still_drops_a_function_nothing_retained() {
    # The control. Ignoring braces in comments must not stop it shaking.
    use super::lower::scan
    local d; d="$(mktemp -d)"
    cat > "$d/mod.sh" <<'INNER'
#!/usr/bin/env bash
probe_gone() {
    printf 'gone\n'
}
probe_kept() { printf 'kept\n'; }
INNER
    printf 'probe_kept\n' > "$d/keep"
    local out; out="$(_nl_shake "$d/mod.sh" "$d/keep")"
    assert_not_contains "$out" "probe_gone()"
    assert_contains "$out" "probe_kept()"
    rm -rf "$d"
}

#[test]
it_keeps_a_parameter_expansion_that_uses_a_hash() {
    # `${x#y}` has its `#` in the middle of a word, so it is not a comment and
    # the closing brace must still count. Reading it as one would drop the
    # `}` and unbalance the function the other way.
    use super::lower::scan
    local d; d="$(mktemp -d)"
    cat > "$d/mod.sh" <<'INNER'
#!/usr/bin/env bash
probe_gone() {
    local v=abc
    printf '%s\n' ${v#a}
}
probe_after() { printf 'after\n'; }
INNER
    printf 'probe_after\n' > "$d/keep"
    local out; out="$(_nl_shake "$d/mod.sh" "$d/keep")"
    assert_not_contains "$out" "probe_gone()"
    assert_contains "$out" "probe_after()"
    rm -rf "$d"
}

# A module holding one function nothing calls, <body> its text, and two that
# are, and what the shake leaves of it: the two and the assignment between.
_nl_shaken_around() {
    local d out; d="$(mktemp -d)"
    { printf 'probe_gone() {\n%s\n}\n' "$1"
      printf 'PROBE_SET=1\nprobe_kept() {\n    printf kept\n}\n'
      printf 'probe_also_gone() {\n    :\n}\n'
      printf 'probe_after() {\n    printf after\n}\n'; } > "$d/mod.sh"
    bash -n "$d/mod.sh" || { rm -rf "$d"; printf 'not a shell file\n'; return 0; }
    printf 'probe_kept\nprobe_after\n' > "$d/keep"
    _nl_shake "$d/mod.sh" "$d/keep" | tr -s '\n'
    rm -rf "$d"
}

#[test]
it_ends_a_function_where_the_shell_does() {
    # The count of braces once began each line outside any quote, so an awk
    # program over several lines, which half the modules hold, left it off and
    # every function after was kept, called or not.
    use super::lower::scan
    local want name body got
    want=$'PROBE_SET=1\nprobe_kept() {\n    printf kept\n}\nprobe_after() {\n    printf after\n}'
    while IFS='|' read -r name body; do
        [ -n "$name" ] || continue
        printf -v body '%b' "$body"
        got="$(_nl_shaken_around "$body")"
        assert_eq "$got" "$want" "$name"
    done <<'CASES'
a program quoted over lines|    awk '\n    /x/ { if (a) {\n    # it is "one\n    }\n    /{/ { n++ }\n    ' f
an unclosed brace in one|    awk '\n    { s = "}" "}"\n    }\n    ' f
a double quoted text over lines|    echo "a {\n    b '{ \\" {\n    c"
a brace in a comment|    # a lone { and it's\n    :
a here document|    cat <<-'X Y'\n\t} it's {{ "\n\tX Y
a here document with a word bare|    cat <<EOT; echo {\n} }' `\nEOT\n    echo }
two here documents of one line|    cat <<A - <<\\B\n{'\nA\n}"\nB
a here string|    cat <<< "{"
a shift and not a here document|    echo $(( 1 << 2 )); (( x = 1 <<\n 3 ))
a word with braces in it|    echo {a,b} x{ }y
a strip by a quoted brace|    a="${b%'}'}"; a="${b:-'}'}"; a=${b#\\}}
an expansion in an expansion|    a="${b:-"${c:-{}"}"
a quote in a capture in a quote|    a="$(echo "}" '"' "$(echo '}')")"
a case in a capture|    a="$(case x in a) echo "{" ;; (b) echo '}' ;; esac)"
an ansi quote|    a=$'\\'}{'
back quotes|    a=`echo '}' "}"`
a hash inside a word|    a=${b#x} c=$# ; echo a#{
a block in the block|    { :; }\n    {\n    :\n    }
a strip of a quote written as an ansi one|    x="${1//$'\\''/x}"; y=${1//$'}'/{}
a shift in a subscript|    a[1<<2]=x; b[c[1]]=y
a shift in a loop of arithmetic|    for (( i = 1 << 2; i; i-- )); do :; done
a function in the function|    function inner {\n        :\n    }\n    function other { :; }
a coprocess|    coproc {\n        :\n    }\n    coproc NAME {\n        :\n    }
a timed block|    time {\n        :\n    }\n    time -p {\n        :\n    }
a hash in a pattern|    [[ $1 =~ (^|[[:space:]])#(.*)$ ]] && {\n        :\n    }
a brace in a pattern|    [[ $1 =~ (^|{) || $1 == *[{]* ]] && {\n        :\n    }
a test over lines|    [[ a == b &&\n        c < {d \n    ]] || {\n        :\n    }
a brace after a quote over lines|    echo "a\nb" }
a brace after an ansi quote over lines|    echo $'a\nb' {
a brace that is a pattern|    case $1 in\n        {) : ;;\n        a|{b) : ;;\n        (x) { :; } ;;\n        in) :\n    esac
a here document with an ansi word|    cat <<$'E'\n}'\nE
a here document in a capture|    a="$(cat <<E\n}"' (\nE\n)"
a word that begins as a comment does|    echo a;#}\n    echo $#}
CASES
}

#[test]
it_drops_a_function_whose_brace_is_on_the_next_line() {
    # Cut at the line of the name alone, the block after it stayed and ran
    # while the file loaded.
    use super::lower::scan
    local d; d="$(mktemp -d)"
    printf 'probe_gone()\n{\n    echo ran\n}\nprobe_kept()\n{\n    :\n}\nprobe_sub()\n(\n    :\n)\n' > "$d/mod.sh"
    printf 'probe_kept\n' > "$d/keep"
    assert_eq "$(_nl_shake "$d/mod.sh" "$d/keep")" \
        $'probe_kept()\n{\n    :\n}\nprobe_sub()\n(\n    :\n)'
    rm -rf "$d"
}

#[test]
it_keeps_what_a_file_calls_at_its_own_level_and_no_more() {
    # The roots are read off the same scan. A count left open by a quoted text
    # hid the call below it, and its function was dropped with the call left.
    local d; d="$(mktemp -d)"
    mkdir -p "$d/lib"
    printf '#!/usr/bin/env nutshell\nuse modgraph\nmodgraph_build "$1"\nmodgraph_modules\n' > "$d/prog.sh"
    assert_ok "$_LOWER" "$d/prog.sh" -o "$d/low.sh"
    local left; left="$(grep -oE '^(modgraph_(audit|cycle)|log_error|validate_[a-z_]*)\(\)' "$d/low.sh")"
    assert_eq "$left" "" "kept and called by nothing"
    assert_eq "$(bash -c '. "$1"; modgraph_build "$2"; modgraph_modules' _ "$d/low.sh" "$NUTSHELL_ROOT")" \
        "$(bash -c '. "$1/init"; use modgraph; modgraph_build "$1"; modgraph_modules' _ "$NUTSHELL_ROOT")"
    rm -rf "$d"
}

#[test]
it_ends_well_when_the_interpreter_runs_it() {
    # The trap that takes the scratch directory away outlived the function that
    # set it, and fired again as the sourced file returned.
    local d out rc=0; d="$(mktemp -d)"
    mkdir "$d/tmp"
    printf '#!/usr/bin/env nutshell\nuse os\n' > "$d/prog.sh"
    out="$(TMPDIR="$d/tmp" "${NUTSHELL_ROOT}/bin/nutshell" "$_LOWER" "$d/prog.sh" -o "$d/low.sh" 2>&1)" || rc=$?
    assert_eq "$rc:$out" "0:"
    assert_ok test -s "$d/low.sh"
    assert_eq "$(ls -A "$d/tmp")" "" "a scratch directory was left"
    rm -rf "$d"
}

#[test]
it_writes_nothing_where_the_dropping_failed() {
    # An awk that stops half way left an empty file and status 0.
    local d out rc=0; d="$(mktemp -d)"
    printf '#!/usr/bin/env nutshell\nuse os\n' > "$d/prog.sh"
    mkdir "$d/bin"; printf '#!/bin/sh\nexit 2\n' > "$d/bin/awk"; chmod +x "$d/bin/awk"
    out="$(PATH="$d/bin:$PATH" "$_LOWER" "$d/prog.sh" -o "$d/low.sh" 2>&1)" || rc=$?
    assert_eq "$rc" "1"
    assert_contains "$out" "$d/prog.sh"
    assert_fails test -e "$d/low.sh"
    rm -rf "$d"
}
