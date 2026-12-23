#!/usr/bin/env bash
# Tests for the TOML to JSON conversion.
#
# It had none, and two of the things it got wrong were the kind a test would
# have caught on the first run: `[a.b]` after `[a]` emitted a second `a` beside
# the first, and a string's TOML escapes were escaped a second time on the way
# out.

use toml::json test

_tj() { mktemp -d; }

# Is this actually JSON, according to something that is not us? Skipped where
# no parser is installed, which is why nothing relies on it alone.
_tj_parser() {
    if command -v jq >/dev/null 2>&1; then printf 'jq'; return 0; fi
    if command -v python3 >/dev/null 2>&1; then printf 'python3'; return 0; fi
    return 1
}
_tj_valid() {
    local doc="$1"
    case "$(_tj_parser)" in
        jq)      printf '%s' "$doc" | jq -e . >/dev/null 2>&1 ;;
        python3) printf '%s' "$doc" | python3 -c 'import json,sys; json.load(sys.stdin)' >/dev/null 2>&1 ;;
        *)       return 0 ;;
    esac
}

#[test]
it_rejects_a_document_that_is_not_json() {
    # The control for every test below that leans on _tj_valid. Without it a
    # broken checker would pass everything and say nothing.
    _tj_parser >/dev/null || return 0
    assert_fails _tj_valid '{"a":1,}'
    assert_ok _tj_valid '{"a":1}'
}

#[test]
it_converts_a_flat_file() {
    local d; d="$(_tj)"
    printf 'title = "t"\n\n[ui]\nwidth = 30\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"title":"t","ui":{"width":30}}'
}

#[test]
it_nests_a_subsection_inside_its_parent() {
    # `[a.b]` used to close `a` and open a second one, so the object carried
    # the key twice and a parser kept only one of them.
    local d; d="$(_tj)"
    printf '[a]\nx = 1\n\n[a.b]\ny = 2\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"x":1,"b":{"y":2}}}'
    assert_ok _tj_valid "$got"
}

#[test]
it_keeps_two_siblings_under_one_parent() {
    local d; d="$(_tj)"
    printf '[a]\nx = 1\n[a.b]\ny = 2\n[a.c]\nz = 3\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"x":1,"b":{"y":2},"c":{"z":3}}}'
    assert_ok _tj_valid "$got"
}

#[test]
it_nests_three_deep() {
    local d; d="$(_tj)"
    printf '[a.b.c]\nx = 1\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"b":{"c":{"x":1}}}}'
}

#[test]
it_converts_a_file_that_comes_back_to_a_finished_section() {
    # Valid TOML: `[b.c]` after `[a]` adds to `b`. The one-pass emitter could
    # not reopen `b` and refused; the tree has `b` whole before anything is
    # written. Literal from yq on the same file.
    local d; d="$(_tj)"
    printf '[b]\nx = 1\n[a]\ny = 2\n[b.c]\nz = 3\n' > "$d/t.toml"
    local out; out="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$out" '{"b":{"x":1,"c":{"z":3}},"a":{"y":2}}'
}

#[test]
it_refuses_a_table_defined_twice() {
    # The true redefinition, which TOML forbids and the converter refuses.
    local d; d="$(_tj)"
    printf '[b]\nx = 1\n[a]\n[b]\nz = 3\n' > "$d/t.toml"
    local out rc=0
    out="$(toml_to_json "$d/t.toml" 2>&1)" || rc=$?
    rm -rf "$d"
    assert_eq "$rc" "2"
    assert_contains "$out" "defined twice"
}

#[test]
it_does_not_double_escape_a_quoted_string() {
    local d; d="$(_tj)"
    printf '[a]\nv = "say \\"hi\\""\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"v":"say \"hi\""}}'
    assert_ok _tj_valid "$got"
}

#[test]
it_does_not_double_escape_a_backslash() {
    local d; d="$(_tj)"
    printf '[a]\np = "C:\\\\tools"\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"p":"C:\\tools"}}'
    assert_ok _tj_valid "$got"
}

#[test]
it_writes_a_tab_as_a_json_escape_not_a_raw_tab() {
    # TOML's \t is a real tab by the time the value is read, and JSON will not
    # take one inside a string.
    local d; d="$(_tj)"
    printf '[a]\nv = "one\\ttwo"\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"v":"one\ttwo"}}'
    assert_ok _tj_valid "$got"
}

#[test]
it_leaves_a_literal_string_as_typed() {
    local d; d="$(_tj)"
    printf '[a]\np = \047C:\\tools\047\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"p":"C:\\tools"}}'
}

#[test]
it_writes_numbers_and_bools_bare() {
    local d; d="$(_tj)"
    printf '[a]\ni = -3\nf = 1.5\nt = true\nf2 = false\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"i":-3,"f":1.5,"t":true,"f2":false}}'
    assert_ok _tj_valid "$got"
}

#[test]
it_writes_an_array() {
    local d; d="$(_tj)"
    printf '[a]\nl = ["one", "two"]\ne = []\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"l":["one","two"],"e":[]}}'
    assert_ok _tj_valid "$got"
}

#[test]
it_ignores_comments_and_blank_lines() {
    local d; d="$(_tj)"
    printf '# leading\n\n[a]\n# about x\nx = 1  # trailing\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"x":1}}'
}

#[test]
it_converts_an_empty_file_to_an_empty_object() {
    local d; d="$(_tj)"
    : > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{}'
}

#[test]
it_refuses_a_file_that_is_not_there() {
    local d; d="$(_tj)"
    assert_fails toml_to_json "$d/nope.toml"
    rm -rf "$d"
}

#[test]
it_keeps_a_hash_that_is_part_of_a_value() {
    local d; d="$(_tj)"
    printf '[a]\nv = "#[pub]"\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"v":"#[pub]"}}'
}

#[test]
it_converts_a_quoted_key() {
    # `toml_get` reaches it now, so the converter writes it. Literal from yq.
    local d; d="$(_tj)"
    printf '[a]\n"my key" = 1\n' > "$d/t.toml"
    local out; out="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$out" '{"a":{"my key":1}}'
}

#[test]
it_converts_a_key_holding_a_quote() {
    local d; d="$(_tj)"
    printf '[a]\n"a\\"b" = 1\n' > "$d/t.toml"
    local out; out="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$out" '{"a":{"a\"b":1}}'
}

#[test]
it_converts_a_quoted_section_name_as_one_level() {
    # `["a.b"]` is one section whose name has a dot in it, one level deep.
    local d; d="$(_tj)"
    printf '["a.b"]\nx = 1\n' > "$d/t.toml"
    local out; out="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$out" '{"a.b":{"x":1}}'
}

#[test]
it_still_converts_an_ordinary_key_beside_the_refusal() {
    # The control: refusing the ones it cannot name must not refuse the rest.
    local d; d="$(_tj)"
    printf '[a]\nplain = 1\nother = "two"\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"plain":1,"other":"two"}}'
}

#[test]
it_writes_a_value_that_needs_escaping_as_the_value_it_is() {
    # Asserted as the document rather than as "it parses". Checking only that
    # the output parses discriminates broken from unbroken and nothing finer,
    # which is the axis a key-escaping change moves along.
    local d; d="$(_tj)"
    printf '[a]\nv = "say \\"hi\\""\n' > "$d/t.toml"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":{"v":"say \"hi\""}}'
    assert_ok _tj_valid "$got"
}

#[test]
it_converts_toml_text_read_from_standard_input() {
    local got; got="$(printf 'title = "t"\n\n[ui]\nwidth = 30\n' | toml_to_json -)"
    assert_eq "$got" '{"title":"t","ui":{"width":30}}'
}

#[test]
it_converts_the_same_text_from_a_file_and_from_standard_input_alike() {
    local d; d="$(_tj)"
    printf 'a = "x\\ty"\nf = 3.0\n[[r]]\nk = 1\n[[r]]\nk = 2\n' > "$d/t.toml"
    local from_file from_stdin
    from_file="$(toml_to_json "$d/t.toml")"
    from_stdin="$(toml_to_json - < "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$from_stdin" '{"a":"x\ty","f":3.0,"r":[{"k":1},{"k":2}]}'
    assert_eq "$from_file" "$from_stdin"
}

#[test]
it_reads_each_text_given_on_standard_input_afresh() {
    local one two
    one="$(printf 'a = 1\n' | toml_to_json -)"
    two="$(printf 'a = 2\n' | toml_to_json -)"
    assert_eq "$one" '{"a":1}'
    assert_eq "$two" '{"a":2}'
}

#[test]
it_does_not_keep_a_tree_for_text_read_from_standard_input() {
    local d; d="$(_tj)"
    local out; out="$(XDG_CACHE_HOME="$d/cache" toml_to_json - <<< 'a = 1')"
    local kept; kept="$(find "$d/cache" -type f 2>/dev/null | wc -l | tr -d ' ')"
    rm -rf "$d"
    assert_eq "$out" '{"a":1}'
    assert_eq "$kept" "0"
}

#[test]
it_refuses_standard_input_that_is_not_toml() {
    local rc=0 err
    err="$(printf 'a = 1\na = 2\n' | toml_to_json - 2>&1 >/dev/null)" || rc=$?
    assert_eq "$rc" "2"
    assert_contains "$err" "defined twice"
}

#[test]
it_reads_a_file_after_standard_input_without_a_stale_tree() {
    local d; d="$(_tj)"
    printf 'file = 1\n' > "$d/t.toml"
    local first; first="$(printf 'a = 1\n' | toml_to_json -)"
    local got; got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$first" '{"a":1}'
    assert_eq "$got" '{"file":1}'
}

#[test]
it_refuses_a_nul_escape_whatever_the_size_and_whoever_reads() {
    # A shell value holds no NUL, and a tool's JSON has one as an escape, so the
    # value came back with it gone and nothing said.
    local d hide pad rc out err; d="$(_tj)"
    for hide in "" taplo "taplo yq"; do
        for pad in 1 5000; do
            { printf 'a = "x\\u0000y"\nb = 1\n# '; printf '%*s\n' "$pad" ""; } > "$d/t.toml"
            rc=0
            out="$(XDG_CACHE_HOME="$d/cache"; use deps; [[ -z "$hide" ]] || deps_hide $hide; toml_to_json "$d/t.toml" 2> "$d/err")" || rc=$?
            err="$(cat "$d/err")"
            assert_eq "$rc$out" "2" "to JSON, ${pad} bytes, without [${hide}]"
            assert_contains "$err" "is a NUL"
            rc=0
            out="$(XDG_CACHE_HOME="$d/cache"; use deps; [[ -z "$hide" ]] || deps_hide $hide; toml_get "$d/t.toml" a 2>/dev/null)" || rc=$?
            assert_eq "$rc$out" "2" "one key, ${pad} bytes, without [${hide}]"
        done
    done
    rm -rf "$d"
}

#[test]
it_still_converts_a_backslash_before_the_letters_of_a_nul_escape() {
    local d got; d="$(_tj)"
    printf 'a = "x\\\\u0000y"\n' > "$d/t.toml"
    got="$(toml_to_json "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" '{"a":"x\\u0000y"}'
}
