#!/usr/bin/env bash
# Tests for what `deps` asks of the machine, and for when it asks again.
#
# A capability is answered by its own tool, so asking about one does not look
# for eighteen others. The tools and the picks modules made from them belong to
# the manifest that was in force, so they are made again when another one is.
# And no module reads a variable of `deps`: each asks, so a tool forgotten,
# hidden or pinned since is what the next call gets.

use deps test

# _df_child <body> [arg...] -> the body in a fresh nutshell; $1 is the root, the
# arguments follow from $2
_df_child() {
    local body="$1"; shift
    env -i HOME="$HOME" PATH="$PATH" bash -c '. "$1/init" || exit 1; use deps; '"$body" _ "$NUTSHELL_ROOT" "$@" 2>&1
}

# _df_units -> `_DFT`, a directory of three units: `a` and `b` each pin `sed` and
# `taplo` to a file of its own, `none` has a manifest with no pin
_df_units() {
    local u
    _DFT="$(mktemp -d)"
    for u in a b; do
        mkdir -p "$_DFT/$u"
        printf '#!/bin/sh\ncase "$1" in --version) echo "sed (GNU sed) %s";; *) echo "sed of %s";; esac\n' "$u" "$u" > "$_DFT/$u/sed"
        printf '#!/bin/sh\ncase "$1" in --version) echo "taplo %s";; *) cat > /dev/null; printf %s ;; esac\n' \
            "$u" "'{\"a\":1}'" > "$_DFT/$u/taplo"
        chmod +x "$_DFT/$u/sed" "$_DFT/$u/taplo"
        printf '[deps.paths]\nsed = "%s"\ntaplo = "%s"\n' "$_DFT/$u/sed" "$_DFT/$u/taplo" > "$_DFT/$u/nut.toml"
    done
    mkdir -p "$_DFT/none"
    printf '[package]\nname = "none"\n' > "$_DFT/none/nut.toml"
    printf 'a = 1\n' > "$_DFT/doc.toml"
}

# --- a capability asks its own tool -------------------------------------------

#[test]
it_asks_for_grep_alone_for_a_capability_of_grep() {
    deps_has grep || { skip "no grep on this machine"; return 0; }
    assert_eq "$(_df_child 'deps_can grep_extended && printf "yes:"; printf "%s" "${_DEPS_SEEN# }"')" "yes:grep"
}

#[test]
it_asks_for_taplo_alone_for_the_capability_of_taplo() {
    assert_eq "$(_df_child 'deps_can toml_json_taplo; printf "%s" "${_DEPS_SEEN# }"')" "taplo"
}

#[test]
it_asks_for_yq_alone_for_the_capability_of_yq() {
    assert_eq "$(_df_child 'deps_cap toml_read >/dev/null; printf "%s" "${_DEPS_SEEN# }"')" "yq"
}

#[test]
it_asks_for_no_tool_for_a_capability_nobody_has() {
    assert_eq "$(_df_child 'deps_can no_such_thing || printf "no:"; printf "%s" "${_DEPS_SEEN# }"')" "no:"
}

#[test]
it_answers_one_capability_as_the_whole_scan_does() {
    # Every row of the table, asked alone in a process of its own.
    local all row out
    all="$(_df_child 'deps_caps')"
    assert_contains "$all" "sed_inplace="
    out="$(_df_child 'for c in $2; do deps_forget; printf "%s=%s\n" "$c" "$(deps_cap "$c")"; done' \
        "$(printf '%s\n' "$all" | cut -d= -f1)")"
    assert_eq "$out" "$all"
}

#[test]
it_lists_every_capability_after_one_was_asked_for() {
    assert_eq "$(_df_child 'deps_can grep_pcre; deps_caps')" "$(_df_child 'deps_caps')"
}

#[test]
it_answers_no_for_a_capability_of_a_hidden_tool() {
    assert_eq "$(_df_child 'deps_hide sed; deps_can sed_inplace || printf no; printf ":%s" "$(deps_cap sed_inplace)"')" "no:0"
}

# --- the manifest in force ----------------------------------------------------

#[test]
it_takes_the_next_units_pin_when_the_unit_changes() {
    _df_units
    local out
    out="$(_df_child 'cd "$2/a"; deps_run sed x; cd "$2/b"; deps_run sed x' "$_DFT")"
    assert_eq "$out" $'sed of a\nsed of b'
    rm -rf "$_DFT"
}

#[test]
it_leaves_a_pin_behind_with_the_unit_that_made_it() {
    # The unit moved to pins nothing, so its `sed` is the machine's.
    _df_units
    local out
    out="$(_df_child 'cd "$2/none"; w="$(deps_path sed)"; cd "$2/a"; deps_has sed; cd "$2/none"; [ "$(deps_path sed)" = "$w" ] && printf same' "$_DFT")"
    assert_eq "$out" "same"
    out="$(_df_child 'cd "$2/a"; deps_has sed; cd "$2/none"; deps_path sed' "$_DFT")"
    assert_not_contains "$out" "$_DFT"
    rm -rf "$_DFT"
}

#[test]
it_asks_the_capabilities_again_under_another_manifest() {
    # `a`'s sed says it is GNU; the one `c` pins says nothing, so it is not.
    _df_units
    mkdir -p "$_DFT/c"
    printf '#!/bin/sh\nexit 1\n' > "$_DFT/c/sed"; chmod +x "$_DFT/c/sed"
    printf '[deps.paths]\nsed = "%s"\n' "$_DFT/c/sed" > "$_DFT/c/nut.toml"
    local out
    out="$(_df_child 'cd "$2/a"; deps_can sed_regex_r && printf "a "; cd "$2/c"; deps_can sed_regex_r || printf "not-c"' "$_DFT")"
    assert_eq "$out" "a not-c"
    rm -rf "$_DFT"
}

#[test]
it_runs_the_reset_hooks_when_another_manifest_takes_over() {
    _df_units
    local out
    out="$(_df_child '_h() { printf "reset;"; }; deps_on_reset _h
        cd "$2/a"; deps_has sed; printf "in-a;"; deps_has sed; cd "$2/b"; deps_has sed; printf "in-b"' "$_DFT")"
    assert_eq "$out" "in-a;reset;in-b"
    rm -rf "$_DFT"
}

#[test]
it_runs_no_reset_hook_where_the_manifest_stays_the_same() {
    _df_units
    mkdir -p "$_DFT/a/deeper"
    local out
    out="$(_df_child '_h() { printf "reset;"; }; deps_on_reset _h
        cd "$2/a"; deps_has sed; cd deeper; deps_has sed; printf done' "$_DFT")"
    assert_eq "$out" "done"
    rm -rf "$_DFT"
}

#[test]
it_picks_the_toml_reader_again_under_another_manifest() {
    _df_units
    local out
    out="$(_df_child 'use toml
        cd "$2/a"; toml_has "$2/doc.toml" a; printf "%s\n" "$_TOML_TOOL"
        cd "$2/b"; toml_has "$2/doc.toml" a; printf "%s\n" "$_TOML_TOOL"' "$_DFT")"
    assert_eq "$out" "$_DFT/a/taplo"$'\n'"$_DFT/b/taplo"
    rm -rf "$_DFT"
}

#[test]
it_picks_the_same_toml_reader_again_after_a_forget() {
    # The backend is loaded a second time, and has to bind its functions then too:
    # guarded against that, it left the stub calling itself and said so on stderr.
    local tool
    for tool in taplo yq; do
        deps_has "$tool" || continue
        assert_eq "$(_df_child 'use toml; f="$(mktemp)"; case "$2" in yq) deps_hide taplo ;; esac
            printf "a = 1.5\n" > "$f"; toml_get "$f" a >/dev/null; printf "%s " "$_TOML_BACKEND"
            deps_hide env
            printf "a = 2.5\n" > "$f"; toml_get "$f" a >/dev/null; printf "%s" "$_TOML_BACKEND"; rm -f "$f"' "$tool")" \
            "$tool $tool"
    done
    deps_has_any taplo yq || skip "neither taplo nor yq is here"
}

# --- asked, not read ----------------------------------------------------------

#[test]
it_runs_the_pinned_sed_on_the_first_edit_in_place() {
    # The path was read before anything had asked for `sed`, so the first call of
    # a process ran the `sed` on PATH and a later one the pinned one.
    _df_units
    assert_eq "$(_df_child 'cd "$2/a"; deps_sed_inplace s/a/b/ /dev/null' "$_DFT")" "sed of a"
    rm -rf "$_DFT"
}

#[test]
it_keeps_what_deps_run_learned() {
    # Looked for in this shell and not in a capture, or every run looks again.
    assert_eq "$(_df_child 'deps_run cat /dev/null; printf "%s" "${_DEPS_SEEN# }"')" "cat"
}

#[test]
it_hands_a_run_its_input_its_words_and_its_status() {
    local out rc=0
    out="$(printf 'in' | deps_run sh -c 'cat; printf "[%s]" "$@"; exit 7' _ 'a b' '' '*')" || rc=$?
    assert_eq "$out" "in[a b][][*]"
    assert_eq "$rc" "7"
}

#[test]
it_downloads_after_everything_was_forgotten() {
    # The control of the read below: the bytes arrive, asked for after a forget.
    deps_has curl || { skip "no curl on this machine"; return 0; }
    local d; d="$(mktemp -d)"; printf "some bytes" > "$d/from"
    _df_child 'use http; http_impl >/dev/null; deps_forget; http_download "file://$2/from" "$2/to"' "$d" >/dev/null
    assert_eq "$(cat "$d/to")" "some bytes"
    rm -rf "$d"
}

#[test]
it_reads_no_table_of_deps_from_another_module() {
    # Comments aside, a name of one of the tables outside `deps` is a module that
    # did not ask. The control says the search finds one where there is one.
    local re='_TOOL_(PATH|VARIANT|CAN|MISSING)_[A-Za-z$]|_TOOLS_AVAILABLE'
    assert_ne "$(grep -cE "$re" "$NUTSHELL_ROOT/lib/deps/state.sh")" "0"
    local got
    got="$(cd "$NUTSHELL_ROOT" && grep -rnE "$re" lib bin init | grep -vE '^lib/deps(\.sh|/)|:[0-9]+:[[:space:]]*#')"
    assert_empty "$got"
}

#[test]
it_prints_what_it_knows_whatever_ifs_the_caller_holds() {
    # `deps_info` split the capabilities on the caller's IFS and printed the lot
    # as one, and said NOT FOUND of a tool nobody had asked for yet.
    local want got v
    want="$(_df_child 'deps_info')"
    assert_not_contains "$want" "sed:       NOT FOUND"
    assert_contains "$want" $'\n  sed_inplace=1'
    for v in ":" "," ""; do
        got="$(_df_child 'IFS="$2"; deps_info' "$v")"
        assert_eq "$got" "$want" "IFS=[$v]" || return 1
    done
}

#[test]
it_finds_a_tool_on_path_where_there_is_no_which() {
    local d; d="$(mktemp -d)"
    printf '#!/bin/sh\n' > "$d/nut-only-here"; chmod +x "$d/nut-only-here"
    assert_eq "$(PATH="$d" "$BASH" -c '. "$1/init"; use deps; deps_has which || printf "no which;"; deps_path nut-only-here' _ "$NUTSHELL_ROOT" 2>&1)" \
        "$(deps_has which && [ -x /usr/bin/which ] || printf 'no which;')$d/nut-only-here"
    rm -rf "$d"
}

#[test]
it_asks_a_tool_once_for_a_capability_it_has_no_word_of() {
    assert_eq "$(_df_child '_n=0; deps_can grep_pcre; use deps::probe 2>/dev/null
        eval "_real_$(declare -f _deps_caps_of)"; _deps_caps_of() { _n=$((_n + 1)); _real__deps_caps_of "$@"; }
        deps_forget; deps_can grep_zz; deps_can grep_zz; deps_can grep_pcre; printf "%s" "$_n"')" "1"
}

#[test]
it_scans_for_the_unit_it_is_in_and_not_the_one_before() {
    _df_units
    local out
    out="$(_df_child 'cd "$2/a"; deps_available >/dev/null; deps_caps | grep sed_regex_r
        mkdir -p "$2/c"; printf "#!/bin/sh\nexit 1\n" > "$2/c/sed"; chmod +x "$2/c/sed"
        printf "[deps.paths]\nsed = \"%s\"\n" "$2/c/sed" > "$2/c/nut.toml"
        cd "$2/c"; deps_caps | grep sed_regex_r' "$_DFT")"
    assert_eq "$out" $'sed_regex_r=1\nsed_regex_r=0'
    rm -rf "$_DFT"
}
