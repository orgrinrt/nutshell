#!/usr/bin/env bash
# Tests for a key that holds the character the readers join keys with.
#
# A tree is kept by its keys joined with a unit separator, so a key holding one
# named the key below another: `a<US>b` read `a.b`. No TOML file this reads can
# hold such a key, so asked for one there is none. A JSON document can, and the
# readers cannot name it there, so that is refused and not answered with another.

use toml toml::find toml::comment toml::rows json test

_SP_US=$'\x1f' _SP_RS=$'\x1e'

# _sp_toml <body> -> the body with `F` a file, once through a tool and once not
_sp_toml() {
    local F both=""; F="$(mktemp)"
    printf '"a.b" = 0\n# said\na.b = 1\nc = [10, 20]\nd = { e = 3 }\n[t]\nx = 2\n[t.u]\ny = 4\n[[r]]\nid = 7\n' > "$F"
    both="$(eval "$1" 2>&1)|$(deps_hide taplo yq; eval "$1" 2>&1)"
    rm -f "$F"
    printf '%s' "$both"
}

#[test]
it_finds_no_toml_key_for_one_that_holds_a_separator() {
    local s f
    for s in "$_SP_US" "$_SP_RS"; do
        for f in "toml_get \"\$F\" 'a${s}b'" "toml_has \"\$F\" 'a${s}b'" "toml_get \"\$F\" '\"a${s}b\"'" \
                 "toml_get \"\$F\" 'c${s}1'" "toml_get \"\$F\" 't${s}x'" "toml_get \"\$F\" 'd${s}e'" \
                 "toml_get \"\$F\" 't.u${s}y'" "toml_get \"\$F\" 'r${s}0${s}id'" "toml_get \"\$F\" 'r.0${s}id'" \
                 "toml_has_section \"\$F\" 't${s}u'" "toml_keys \"\$F\" 't${s}u'" "toml_section_pairs \"\$F\" 't${s}u'" \
                 "toml_comment \"\$F\" 'a${s}b'" "toml_find 'a${s}b' 1 \"\$F\"" "toml_find 't${s}x' 2 \"\$F\"" \
                 "toml_inline_get '{ d = { e = 3 } }' 'd${s}e'" "toml_inline_has '{ d = { e = 3 } }' 'd${s}e'" \
                 "toml_row_get \"\$F\" r id 7 'id${s}x'" "toml_row_find \"\$F\" 't${s}u' y 4"; do
            assert_eq "$(_sp_toml "$f; echo \"rc\$?\"")" "rc1|rc1" "$(printf '%q' "$f")"
        done
    done
}

#[test]
it_reads_every_key_beside_it_as_before() {
    assert_eq "$(_sp_toml 'toml_get "$F" a.b; toml_get "$F" "\"a.b\""; toml_get "$F" c.1; toml_get "$F" t.u.y; toml_get "$F" r.0.id; toml_get "$F" d.e; toml_comment "$F" a.b; toml_inline_get "{ d = { e = 3 } }" d')" \
        "$(printf '%s|%s' $'1\n0\n20\n4\n7\n3\nsaid\n{ e = 3 }' $'1\n0\n20\n4\n7\n3\nsaid\n{ e = 3 }')"
}

# _sp_json <body> -> the body under each backend there is, one line each
_sp_json() {
    local w
    for w in "jq:" "python:jq" "perl:jq python3 python" "bash:jq python3 python perl"; do
        # shellcheck disable=SC2086
        ( deps_hide ${w#*:}; [ "$(json_impl)" = "${w%%:*}" ] || exit 0; printf '%s: ' "${w%%:*}"; eval "$1" 2>&1 | tr '\n' ' '; echo )
    done
}

#[test]
it_refuses_a_json_path_that_holds_a_separator() {
    local out line n=0 call
    for call in "json_get '{\"a\":{\"b\":1}}' 'a${_SP_US}b'" \
                "json_get '{\"a\\u001fb\":5}' 'a${_SP_US}b'" "json_get '{\"a\":{\"b\":1}}' '\"a${_SP_US}b\"'" \
                "json_type '{\"a\":{\"b\":1}}' 'a${_SP_US}b'" "json_keys '{\"a\":{\"b\":{}}}' 'a${_SP_US}b'"; do
        out="$(_sp_json "$call; echo \"rc\$?\"")"
        while IFS= read -r line; do
            n=$((n + 1))
            assert_contains "$line" "separator" "$(printf '%q' "$call")"
            assert_contains "$line" "rc2" "$(printf '%q' "$call")"
        done <<< "$out"
    done
    assert_ne "$n" "0"
    # A yes or no: no, as for any path it cannot read.
    while IFS= read -r line; do assert_eq "${line#*: }" "rc1 "; done \
        <<< "$(_sp_json "json_has '{\"a\":{\"b\":1}}' 'a${_SP_US}b'; echo \"rc\$?\"")"
}

#[test]
it_writes_no_json_for_a_path_that_holds_a_separator() {
    # `json_set` put the value under `a.b` where `a<US>b` was asked for.
    local out line call
    for call in "json_set '{}' 'a${_SP_US}b' 1" "json_delete '{\"a\":{\"b\":1}}' 'a${_SP_US}b'"; do
        out="$(_sp_json "$call; echo \"rc\$?\"" | grep -v '^bash:')"
        [ -n "$out" ] || { skip "nothing here writes JSON"; return 0; }
        while IFS= read -r line; do
            assert_contains "$line" "rc2" "$(printf '%q' "$call")"
            assert_not_contains "$line" "{" "$(printf '%q' "$call")"
        done <<< "$out"
    done
}

#[test]
it_reads_a_json_document_with_such_a_key_in_it() {
    # The document is no worse for it: only that one key has no name here.
    local line
    while IFS= read -r line; do
        assert_eq "${line#*: }" "1 "
    done <<< "$(_sp_json "json_get '{\"a\\u001fb\":5,\"c\":1}' c")"
}
