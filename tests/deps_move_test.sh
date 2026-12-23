#!/usr/bin/env bash
# Tests for a script that moves from one unit to another with its tools picked.
#
# A module keeps the way it runs a tool, GNU's options or BSD's, jq or python,
# and the next unit may pin another tool or refuse one. The first call after the
# move has to be made the new way already: the old way with the new tool is
# neither. Where no manifest pins anything a move changes nothing and costs
# nothing. The floor, which reads no pin, runs on.

use deps test

# _dm_unit <name> <tool> <path> -> `_DMT/<name>`, a unit whose manifest pins that
_dm_unit() {
    mkdir -p "$_DMT/$1"
    printf '[deps.paths]\n%s = "%s"\n' "$2" "$3" > "$_DMT/$1/nut.toml"
}

_dm_begin() {
    _DMT="$(mktemp -d)"
    mkdir -p "$_DMT/plain" "$_DMT/other" "$_DMT/bin"
    printf '[package]\nname = "plain"\n' > "$_DMT/plain/nut.toml"
    printf '[package]\nname = "other"\n' > "$_DMT/other/nut.toml"
    printf 'one\ntwo\n' > "$_DMT/f"
}
_dm_end() { rm -rf "$_DMT"; }

# _dm_run <modules> <body> -> the body in a fresh nutshell; $1 is `_DMT`
_dm_run() {
    env -i HOME="$HOME" PATH="$PATH" XDG_CACHE_HOME="$_DMT/cache" bash -c '. "$1/init" || exit 1; shift
        use $1; body="$2"; shift 2; eval "$body"' _ "$NUTSHELL_ROOT" "$1" "$2" "$_DMT" 2>&1
}

# --- the first call after a move ----------------------------------------------

#[test]
it_asks_a_bsd_stat_the_bsd_way_on_the_first_call() {
    _dm_begin
    # A stat of BSD's kind: it knows `-f`, and `-c` is no option of its.
    cat > "$_DMT/bin/stat" <<'SH'
#!/bin/sh
case "$1" in
    --version) echo "illegal option" >&2; exit 1 ;;
    -f%z) echo 8 ;;
    -f%m) echo 1234 ;;
    *) echo "stat: illegal option" >&2; exit 1 ;;
esac
SH
    chmod +x "$_DMT/bin/stat"
    _dm_unit bsd stat "$_DMT/bin/stat"
    assert_eq "$(_dm_run fs 'cd "$1/plain"; fs_size "$1/f"; cd "$1/bsd"; fs_size "$1/f"; echo "rc$?"; cd "$1/plain"; fs_size "$1/f"')" $'8\n8\nrc0\n8'
    assert_eq "$(_dm_run fs 'cd "$1/plain"; fs_mtime "$1/f" >/dev/null; cd "$1/bsd"; fs_mtime "$1/f"; echo "rc$?"')" $'1234\nrc0'
    _dm_end
}

#[test]
it_edits_and_finds_text_on_the_first_call_after_a_refused_grep() {
    _dm_begin
    _dm_unit nogrep grep "$_DMT/not/there"
    local out
    out="$(_dm_run text 'cd "$1/plain"; text_replace one 1 "$1/f"; text_contains two "$1/f" && echo has
        cd "$1/nogrep"; text_replace two 2 "$1/f" 2>/dev/null; echo "rc$?"; cat "$1/f"
        text_contains 2 "$1/f" 2>/dev/null && echo has; text_count_matches "1|2" "$1/f" 2>/dev/null')"
    assert_eq "$out" $'has\nrc0\n1\n2\nhas\n2'
    _dm_end
}

#[test]
it_says_once_that_a_pin_of_the_next_unit_is_no_file() {
    _dm_begin
    _dm_unit nogrep grep "$_DMT/not/there"
    local out
    out="$(_dm_run deps 'cd "$1/plain"; deps_has grep; cd "$1/nogrep"; deps_has grep; deps_has grep; echo done')"
    assert_eq "$(printf '%s\n' "$out" | grep -c 'not an executable file')" "1" "$out"
    _dm_end
}

#[test]
it_writes_json_on_the_first_call_after_a_refused_jq() {
    deps_has jq && deps_has python3 || { skip "jq and python3 are not both here"; return 0; }
    _dm_begin
    _dm_unit nojq jq "$_DMT/not/there"
    assert_eq "$(_dm_run json 'cd "$1/plain"; json_set "{}" a 1; cd "$1/nojq"; json_set "{}" a 1 2>/dev/null; echo "rc$?"; json_impl')" \
        $'{"a":1}\n{"a":1}\nrc0\npython'
    _dm_end
}

#[test]
it_fetches_with_wget_on_the_first_call_after_a_refused_curl() {
    deps_has curl && deps_has wget || { skip "curl and wget are not both here"; return 0; }
    _dm_begin
    _dm_unit nocurl curl "$_DMT/not/there"
    # Stand-ins that say who was asked; the module takes what they print.
    printf '#!/bin/sh\necho wget >> "%s/asked"; exit 4\n' "$_DMT" > "$_DMT/bin/wget"
    printf '#!/bin/sh\necho curl >> "%s/asked"; exit 7\n' "$_DMT" > "$_DMT/bin/curl"
    chmod +x "$_DMT/bin/wget" "$_DMT/bin/curl"
    local out
    out="$(PATH="$_DMT/bin:$PATH" _dm_run http 'HTTP_RETRIES=0; NUT_HTTP_RETRIES=0; cd "$1/plain"; http_impl; cd "$1/nocurl"; http_get http://127.0.0.1:9/ >/dev/null 2>&1; sort -u "$1/asked"; http_impl')"
    assert_eq "$out" $'curl\nwget\nwget'
    _dm_end
}
#[test]
it_fetches_again_after_a_unit_that_refused_every_tool() {
    deps_has curl || { skip "no curl on this machine"; return 0; }
    _dm_begin
    mkdir -p "$_DMT/neither"
    printf '[deps.paths]\ncurl = "%s"\nwget = "%s"\n' "$_DMT/not/there" "$_DMT/not/there" > "$_DMT/neither/nut.toml"
    local call
    for call in 'http_get "file://$1/f" >/dev/null; cat "$1/f"' 'http_download "file://$1/f" "$1/got"; cat "$1/got"'; do
        rm -f "$_DMT/got"
        assert_eq "$(_dm_run http 'cd "$1/neither"; http_ready 2>/dev/null || echo none; cd "$1/plain"; '"${call%%;*}"' 2>/dev/null; echo "rc$?"; '"${call#*;}"'' | grep -v '^\[')" \
            $'none\nrc0\none\ntwo' "$call"
        # And the other way about: refused for what it is, with no tool's name missing.
        assert_contains "$(_dm_run http 'cd "$1/plain"; http_ready; cd "$1/neither"; '"${call%%;*}"' 2>/dev/null; echo "rc$?"; http_error')" "needs curl or wget" "$call"
    done
    _dm_end
}

#[test]
it_names_the_toml_reader_of_the_unit_it_moved_to() {
    _dm_begin
    printf '#!/bin/sh\ncase "$1" in --version) echo "taplo x";; *) cat >/dev/null; printf %%s "{\\"a\\":1}";; esac\n' > "$_DMT/bin/taplo"
    chmod +x "$_DMT/bin/taplo"
    _dm_unit pinned taplo "$_DMT/bin/taplo"
    assert_eq "$(_dm_run "toml toml::reader" 'cd "$1/plain"; toml_reader >/dev/null; cd "$1/pinned"; toml_reader')" "taplo $_DMT/bin/taplo"
    _dm_end
}

#[test]
it_reads_a_large_toml_file_with_the_reader_of_the_unit_it_moved_to() {
    _dm_begin
    # A stand-in that writes down that it was asked, and refuses, so the floor reads.
    printf '#!/bin/sh\ncase "$1" in --version) echo "taplo x";; *) echo asked >> "%s/asked"; exit 1;; esac\n' "$_DMT" > "$_DMT/bin/taplo"
    chmod +x "$_DMT/bin/taplo"
    _dm_unit pinned taplo "$_DMT/bin/taplo"
    local i; for i in {1..400}; do printf 'key_%s = "value %s"\n' "$i" "$i"; done > "$_DMT/big.toml"
    cp "$_DMT/big.toml" "$_DMT/big2.toml"; printf 'more = 1\n' >> "$_DMT/big2.toml"
    assert_eq "$(_dm_run "toml toml::json" 'cd "$1/plain"; toml_to_json "$1/big.toml" >/dev/null; cd "$1/pinned"; toml_to_json "$1/big2.toml" >/dev/null 2>&1; sort -u "$1/asked"')" "asked"
    _dm_end
}

#[test]
it_says_once_that_the_manifest_of_the_next_unit_is_not_toml() {
    _dm_begin
    mkdir -p "$_DMT/broken"
    printf '[deps.paths\nsed = "%s"\n' "$_DMT/not/there" > "$_DMT/broken/nut.toml"
    local out
    # sed is found before the move, so nothing asks for it again.
    out="$(_dm_run deps 'cd "$1/plain"; deps_has sed; deps_has cat; cd "$1/broken"; deps_has sed && echo on; deps_has cat; deps_has sed; echo done')"
    assert_eq "$(printf '%s\n' "$out" | grep -cxF "[ERROR] deps: no [deps.paths] pin in $_DMT/broken/nut.toml is read")" "1" "$out"
    assert_contains "$out" $'on\ndone'
    # And once where a tool is asked for first after the move.
    out="$(_dm_run deps 'cd "$1/plain"; deps_has sed; cd "$1/broken"; deps_has sed; deps_forget sed; deps_has sed; echo done')"
    assert_eq "$(printf '%s\n' "$out" | grep -c '^\[ERROR\] deps:')" "1" "$out"
    # A move away and back finds the same fault, and it has been said.
    out="$(_dm_run deps 'cd "$1/plain"; deps_has sed; cd "$1/broken"; deps_has sed; cd "$1/plain"; deps_has sed; cd "$1/broken"; deps_has sed; echo done')"
    assert_eq "$(printf '%s\n' "$out" | grep -c '^\[ERROR\] deps:')" "1" "$out"
    _dm_end
}

#[test]
it_runs_on_past_a_broken_manifest_it_has_nowhere_to_say() {
    _dm_begin
    mkdir -p "$_DMT/broken"
    printf '[deps.paths\nsed = "%s"\n' "$_DMT/not/there" > "$_DMT/broken/nut.toml"
    assert_eq "$(_dm_run deps 'set -e; cd "$1/plain"; deps_has sed; exec 2>&-; cd "$1/broken"; deps_has sed; echo done')" "done"
    _dm_end
}

#[test]
it_says_a_manifest_that_broke_after_it_was_read() {
    _dm_begin
    mkdir -p "$_DMT/ok"
    printf '#!/bin/sh\necho "sed (GNU sed) 4"\n' > "$_DMT/bin/sed"; chmod +x "$_DMT/bin/sed"
    _dm_unit ok sed "$_DMT/bin/sed"
    local out
    out="$(_dm_run deps 'cd "$1/ok"; deps_has sed; cd "$1/plain"; deps_has sed; printf "[deps.paths\nsed = 1\n" > "$1/ok/nut.toml"
        for u in ok plain ok; do cd "$1/$u"; deps_has sed; done; echo done')"
    assert_eq "$(printf '%s\n' "$out" | grep -c '^\[ERROR\] deps:')" "1" "$out"
    assert_contains "$out" "done"
    _dm_end
}

#[test]
it_loads_no_toml_reader_for_a_broken_manifest_that_can_pin_nothing() {
    _dm_begin
    mkdir -p "$_DMT/broken"
    printf '[package\nname = "x"\n' > "$_DMT/broken/nut.toml"
    assert_eq "$(_dm_run deps 'cd "$1/plain"; deps_has sed; cd "$1/broken"; deps_has sed; nutshell_loaded toml || echo none')" "none"
    _dm_end
}

# --- a move that changes nothing ----------------------------------------------

#[test]
it_keeps_every_pick_between_two_units_that_pin_nothing() {
    _dm_begin
    local out
    out="$(_dm_run "deps text" '_h() { printf "reset;"; }; deps_on_reset _h
        cd "$1/plain"; text_replace one 1 "$1/f"; deps_can sed_inplace; seen="$_DEPS_SEEN" caps="$_TOOL_CAN_NAMES"
        cd "$1/other"; text_replace two 2 "$1/f"; deps_can sed_inplace
        [ "$seen" = "$_DEPS_SEEN" ] && [ "$caps" = "$_TOOL_CAN_NAMES" ] && printf kept')"
    assert_eq "$out" "kept"
    _dm_end
}

#[test]
it_keeps_every_pick_where_the_pin_is_of_a_tool_nobody_asked_for() {
    _dm_begin
    _dm_unit pinned awk "$_DMT/bin/awk"
    assert_eq "$(_dm_run deps '_h() { printf "reset;"; }; deps_on_reset _h
        cd "$1/plain"; deps_has sed; cd "$1/pinned"; deps_has sed && printf kept')" "kept"
    _dm_end
}

#[test]
it_looks_again_for_a_tool_that_was_missing_and_is_pinned_now() {
    _dm_begin
    printf '#!/bin/sh\n' > "$_DMT/bin/nut-no-such"; chmod +x "$_DMT/bin/nut-no-such"
    _dm_unit pinned nut-no-such "$_DMT/bin/nut-no-such"
    assert_eq "$(_dm_run deps '_h() { printf "reset;"; }; deps_on_reset _h
        cd "$1/plain"; deps_has nut-no-such || printf "no;"; cd "$1/pinned"; deps_path nut-no-such')" "no;reset;$_DMT/bin/nut-no-such"
    _dm_end
}

# --- a pin left behind --------------------------------------------------------

#[test]
it_leaves_a_pin_behind_after_a_forget_of_another_tool() {
    _dm_begin
    printf '#!/bin/sh\necho "sed (GNU sed) 4"\n' > "$_DMT/bin/sed"; chmod +x "$_DMT/bin/sed"
    _dm_unit pinned sed "$_DMT/bin/sed"
    local out
    out="$(_dm_run deps 'cd "$1/pinned"; deps_has sed; deps_has cat; deps_forget cat; cd "$1/plain"; deps_path sed')"
    assert_not_contains "$out" "$_DMT"
    assert_ne "$out" ""
    _dm_end
}

#[test]
it_leaves_a_pin_behind_when_its_unit_is_gone() {
    _dm_begin
    printf '#!/bin/sh\necho "sed (GNU sed) 4"\n' > "$_DMT/bin/sed"; chmod +x "$_DMT/bin/sed"
    _dm_unit pinned sed "$_DMT/bin/sed"
    local out
    out="$(_dm_run deps 'cd "$1/pinned"; deps_has sed; cd "$1/plain"; rm -r "$1/pinned"; deps_path sed')"
    assert_not_contains "$out" "$_DMT"
    assert_ne "$out" ""
    _dm_end
}

# --- the floor ----------------------------------------------------------------

# _dm_dash -> what `_DMT/body.sh` prints under dash, over the lowered library
_dm_dash() { dash -c '. "$1/s.low.sh"; . "$1/body.sh"' _ "$_DMT"; }

#[test]
it_runs_on_in_a_lowered_script_that_moves() {
    command -v dash >/dev/null 2>&1 || { skip "no dash on this machine"; return 0; }
    _dm_begin
    printf 'use fs text\n' > "$_DMT/s.sh"; printf 'cd "$1/plain"; fs_size "$1/f"; text_replace one 1 "$1/f"\ncd "$1/other"; fs_size "$1/f"; text_replace two 2 "$1/f"; cat "$1/f"; echo end\n' > "$_DMT/body.sh"; cat "$_DMT/body.sh" >> "$_DMT/s.sh"
    "$NUTSHELL_ROOT/bin/nut-lower" "$_DMT/s.sh" --no-default-features -o "$_DMT/s.low.sh" >/dev/null 2>&1
    assert_eq "$(_dm_dash 2>&1)" $'8\n6\n1\n2\nend'
    _dm_end
}

#[test]
it_survives_a_hide_in_a_lowered_script_that_picked_the_tool() {
    # The pick was made when the file was written, so there is no other to move to
    # and the tool is refused; the script goes on, and has it back after.
    command -v dash >/dev/null 2>&1 || { skip "no dash on this machine"; return 0; }
    _dm_begin
    printf 'use deps fs\n' > "$_DMT/s.sh"; printf 'fs_size "$1/f"\ndeps_hide stat\nfs_size "$1/f" 2>/dev/null || echo refused; deps_forget; fs_size "$1/f"; echo end\n' > "$_DMT/body.sh"; cat "$_DMT/body.sh" >> "$_DMT/s.sh"
    "$NUTSHELL_ROOT/bin/nut-lower" "$_DMT/s.sh" --no-default-features -o "$_DMT/s.low.sh" >/dev/null 2>&1
    assert_eq "$(_dm_dash 2>&1)" $'8\nrefused\n8\nend'
    _dm_end
}
