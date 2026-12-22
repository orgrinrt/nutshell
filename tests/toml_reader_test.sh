#!/usr/bin/env bash
# Tests for what is said where the tool that reads TOML and the file disagree,
# and for the doors that say who read it: `toml_reader`, `extern_manifest`, and
# what `extern_declared` says of a dependency that is not there.
#
# The tool is a fake `taplo` that answers its version as the real one does and
# one fixed JSON to everything else, exit 0, with nothing on stderr. Each run is
# a shell that sources `init` in a directory with a manifest, the tool first on
# its `PATH`, and a cache of its own. Not `bin/nutshell`, which reads the
# manifest for its pin before the script and leaves the tree that bash made of
# it, so the tool would never be asked for that file.

use test

# _rd_run <json the tool answers, or "" for no tool> <manifest text> <script>
# -> `_RD_OUT`, `_RD_ERR`, `_RD_RC`, with `@` in all of them for the directory
# the unit and the tool are in
_rd_run() {
    local d hide=yq; d="$(cd "$(mktemp -d)" && pwd -P)"
    mkdir -p "$d/unit/sub"
    {
        printf '#!/bin/sh\ncase "$*" in\n  *--version*) echo "taplo 0.9.3" ;;\n'
        printf "  *) cat > /dev/null; printf '%%s\\\\n' '%s' ;;\nesac\n" "$1"
    } > "$d/taplo"
    chmod +x "$d/taplo"
    [[ -n "$1" ]] || hide="yq taplo"
    printf '%b' "$2" > "$d/unit/nut.toml"
    _RD_RC=0
    ( cd "$d/unit" && unset NUTSHELL_SCRIPT_DIR _NUT_ASKING_FROM && XDG_CACHE_HOME="$d/cache" \
        PATH="$d:$PATH" NUT_DEPS_HIDE="$hide" bash -c '. "$1/init" || exit 1; shift; eval "$2"' _ \
        "$NUTSHELL_ROOT" "$d/unit/nut.toml" "$3" > "$d/out" 2> "$d/err" ) || _RD_RC=$?
    _RD_OUT="$(cat "$d/out")"; _RD_OUT="${_RD_OUT//"$d"/@}"
    _RD_ERR="$(cat "$d/err")"; _RD_ERR="${_RD_ERR//"$d"/@}"
    rm -rf "$d"
}

_RD_DEP='[deps.lib]\ngit = "file:///x"\nref = "main"\n'

#[test]
it_says_a_tool_answered_an_empty_table_for_a_file_that_is_not_empty() {
    _rd_run '{}' "$_RD_DEP" 'use toml; toml_get "$1" deps.lib.git'
    assert_eq "$_RD_RC/$_RD_OUT" "0/file:///x"
    assert_contains "$_RD_ERR" "@/unit/nut.toml: taplo at @/taplo"
    assert_contains "$_RD_ERR" "nothing"
}

#[test]
it_says_a_tool_left_out_a_key_the_file_holds() {
    _rd_run '{"deps":{"paths":{}}}' "$_RD_DEP" 'use toml; toml_get "$1" deps.lib.git'
    assert_eq "$_RD_RC/$_RD_OUT" "0/file:///x"
    assert_contains "$_RD_ERR" "taplo at @/taplo gives no deps.lib.git"
    _rd_run '{"a":1}' 'list = ["x", "y"]\n' 'use toml; toml_array "$1" list l; printf "%s\n" "${l[@]}"'
    assert_eq "$_RD_RC/$_RD_OUT" $'0/x\ny'
    assert_contains "$_RD_ERR" "gives no list"
}

#[test]
it_says_nothing_of_a_key_that_neither_the_tool_nor_the_file_has() {
    # `git` stands in the text under another table, so the file has to be read;
    # `elsewhere` does not stand in it at all.
    _rd_run '{"deps":{"lib":{"git":"file:///x"}}}' "$_RD_DEP" \
        'use toml; toml_get "$1" deps.other.git; echo $?; toml_get "$1" elsewhere; echo $?; toml_get_or "$1" no.such 5'
    assert_eq "$_RD_OUT" $'1\n1\n5'
    assert_eq "$_RD_ERR" ""
}

#[test]
it_writes_the_files_json_where_the_tool_answered_an_empty_table() {
    _rd_run '{}' "$_RD_DEP" 'use toml::json; toml_to_json "$1"'
    assert_contains "$_RD_OUT" '"lib":{"git":"file:///x","ref":"main"}'
    assert_contains "$_RD_ERR" "nothing"
    # Past the size from which a tool's JSON is taken as it is.
    local long; printf -v long '%5000s' ''
    _rd_run '{}' "${_RD_DEP}long = \"${long// /x}\"\n" 'use toml::json; toml_to_json "$1"'
    assert_contains "$_RD_OUT" '"lib":{"git":"file:///x"'
    assert_contains "$_RD_ERR" "taplo at @/taplo"
}

#[test]
it_takes_an_empty_table_for_a_file_of_comments() {
    _rd_run '{}' '' 'use toml::reader; f="${1%/*}/c.toml"; printf "# only\n\n  # comments\n" > "$f"; toml_get "$f" a; echo $?; toml_reader "$f"'
    assert_eq "$_RD_OUT" $'1\ntaplo @/taplo'
    assert_eq "$_RD_ERR" ""
}

#[test]
it_says_which_reader_was_picked_and_which_read_a_file() {
    _rd_run '{"deps":{"lib":{"git":"g"}}}' "$_RD_DEP" 'use toml::reader; toml_reader; toml_reader "$1"; toml_reader "$1.gone"; echo $?'
    assert_eq "$_RD_OUT" $'taplo @/taplo\ntaplo @/taplo\n1'
    # The tool is still the one picked, and this file was not read by it.
    _rd_run '{}' "$_RD_DEP" 'use toml::reader; toml_reader; toml_reader "$1"'
    assert_eq "$_RD_OUT" $'taplo @/taplo\nbash'
    _rd_run '' "$_RD_DEP" 'use toml::reader; toml_reader; toml_reader "$1"'
    assert_eq "$_RD_OUT" $'bash\nbash'
}

#[test]
it_names_the_manifest_and_the_reader_of_a_dependency_that_is_not_declared() {
    _rd_run '{"deps":{"lib":{"git":"g"}}}' "$_RD_DEP" 'use extern; extern_declared absent'
    assert_eq "$_RD_RC/$_RD_OUT" "1/"
    assert_contains "$_RD_ERR" "@/unit/nut.toml declares no dependency named 'absent'"
    assert_contains "$_RD_ERR" "taplo at @/taplo"
}

#[test]
it_resolves_a_declared_dependency_a_tool_leaves_out_and_says_so() {
    _rd_run '{}' "$_RD_DEP" 'use extern; extern_declared lib'
    assert_eq "$_RD_RC/$_RD_OUT" "0/file:///x main"
    assert_contains "$_RD_ERR" "taplo at @/taplo"
    # The ref too, which is optional, so its absence was never said.
    _rd_run '{"deps":{"lib":{"git":"file:///x"}}}' "$_RD_DEP" 'use extern; extern_declared lib'
    assert_eq "$_RD_OUT" "file:///x main"
    assert_contains "$_RD_ERR" "gives no deps.lib.ref"
}

#[test]
it_does_not_say_a_manifest_that_is_not_toml_declares_no_such_dependency() {
    _rd_run '' "${_RD_DEP}${_RD_DEP}" 'use extern; extern_declared lib'
    assert_eq "$_RD_RC/$_RD_OUT" "1/"
    assert_contains "$_RD_ERR" "defined twice"
    assert_contains "$_RD_ERR" "@/unit/nut.toml is not TOML"
    assert_fails grep -q "declares no" <<< "$_RD_ERR"
}

#[test]
it_prints_the_manifest_a_directory_answers_to() {
    _rd_run '' '' 'use extern; extern_manifest; extern_manifest "${1%/*}/sub"; mkdir -p "${1%/*}/other/deep"; : > "${1%/*}/other/nut.toml"; extern_manifest "${1%/*}/other/deep"'
    assert_eq "$_RD_OUT" $'@/unit/nut.toml\n@/unit/nut.toml\n@/unit/other/nut.toml'
    assert_eq "$_RD_ERR" ""
}

#[test]
it_declares_a_dependency_with_no_ref_for_a_caller_that_stops_at_the_first_failure() {
    _rd_run '' '[deps.lib]\ngit = "file:///x"\n' 'use extern; set -euo pipefail; extern_declared lib; echo; echo end'
    assert_eq "$_RD_RC/$_RD_OUT" $'0/file:///x HEAD\nend'
}
