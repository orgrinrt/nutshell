#!/usr/bin/env bash
# Tests for `toml_to_json` on a file large enough that how it is read matters.
#
# The workspace's task tracker converts about 4 MB of TOML per run, and the
# conversion cost about 1.2 s per MB, so a large file has a path of its own: the
# JSON kept for the next process that reads the same text, and the JSON awk writes
# as it reads, with the reader in bash behind it. A small file keeps the path it
# had, through the tree.
#
# Each process is a fresh bash under `env -i` with a cache directory of its own,
# so nothing the test process holds reaches it. A reader is picked by hiding the
# others from `deps`, and what awk wrote is told from what bash did by a parser in
# bash that says it was called. The expected JSON of the parity case is taplo's
# output put through jq, which is not the code under test.

use test deps

INIT="${BASH_SOURCE[0]%/*}/../init"

# _tbg_file <path> [extra lines] [entries] -> a tracker-shaped file of about 80 KB, past
# the size at which a file takes the large path, every note written as one basic
# string with escapes, and every seventh entry a multi-line one
_tbg_file() {
    local f="$1" extra="${2:-}" entries="${3:-150}" i body
    body='a note with \"quotes\", a back\\slash, a tab\there,\nand a second line,\n\nand a third, a control \u0001 and \u001f, an é and a smiley \U0001F600.'
    # What the compaction of taplo's JSON could confuse for structure: a key and
    # a string that start with a colon and a space, a quote and a colon inside a
    # key, a signed zero, nested and empty arrays and tables.
    cat > "$f" <<'EOT'
zero = -0
": colon-first" = 1
"a\": b" = 2
lead = ": starts with colon space"
says = "x\": y"
mixed = ["a", ": d", "e\": f", 1, true]
nested = [[1, 2], [3, [4, 5]], []]
empty = []
inline = { a = 1, b = { c = "d: e" }, ": f" = 2, e = {} }
dotted.a.b = 1
ml = """
first
second \
   third"""
EOT
    for (( i = 0; i < entries; i++ )); do
        printf '[[action]]\nkey = "ticket_%d"\nowner = "op"\nnote = "%d: %s %s %s"\n' \
            "$i" "$i" "$body" "$body" "$body" >> "$f"
        (( i % 7 )) || printf 'detail = """\nentry %d, over lines\nwith a "quote" and a fold \\\n   into one.\n"""\n' "$i" >> "$f"
        printf 'n = %d\nok = true\n\n' "$i" >> "$f"
    done
    printf '%s' "$extra" >> "$f"
}

# _tbg_run <hidden tools> <cache dir> <prelude> <file> [path prefix] -> what
# `toml_to_json` printed, and stderr, in a new process; the code in `_tbg_rc`
_tbg_run() {
    local out
    out="$(env -i HOME="$HOME" PATH="${5:+$5:}$PATH" XDG_CACHE_HOME="$2" NUT_DEPS_HIDE="$1" \
        bash -c '. "$1" || exit 1; use toml::json; eval "$3"; toml_to_json "$2"' _ "$INIT" "$4" "$3" 2>&1)"
    _tbg_rc=$?
    printf '%s' "$out"
}

# A tree loaded or a file parsed says so, so a process answered from kept JSON is
# told apart from one that read the file.
_TBG_NO_BASH='_toml_cache_load() { printf "treeload "; return 1; }
_toml_parse_text() { printf "parsed "; _TOML_ERR="canary"; return 2; }'
_TBG_CANARY="$_TBG_NO_BASH
_toml_awk_json() { return 1; }"

_tbg_taplo() { [[ "$(deps_variant taplo)" == taplo ]] && deps_can toml_json_taplo; }

#[test]
it_answers_a_large_file_from_the_json_an_earlier_process_kept() {
    local d first second; d="$(mktemp -d)"
    _tbg_file "$d/big.toml"
    first="$(_tbg_run "taplo yq" "$d/cache" "" "$d/big.toml")"
    second="$(_tbg_run "taplo yq" "$d/cache" "$_TBG_CANARY" "$d/big.toml")"
    rm -rf "$d"
    assert_eq "${first:0:30}" '{"zero":0,": colon-first":1,"a'
    assert_eq "$second" "$first"
}

#[test]
it_converts_a_large_file_again_once_its_text_changed() {
    # The positive control for the one above: the canary fires where nothing is
    # kept for this text, and the edit shows in the answer.
    local d canary changed; d="$(mktemp -d)"
    _tbg_file "$d/big.toml"
    _tbg_run "taplo yq" "$d/cache" "" "$d/big.toml" > /dev/null
    sed -i 's/"ticket_3"/"ticket_three"/' "$d/big.toml"
    canary="$(_tbg_run "taplo yq" "$d/cache" "$_TBG_CANARY" "$d/big.toml")"
    changed="$(_tbg_run "taplo yq" "$d/cache" "" "$d/big.toml")"
    rm -rf "$d"
    assert_contains "$canary" "parsed"
    assert_contains "$changed" '"key":"ticket_three"'
    assert_not_contains "$changed" '"key":"ticket_3"'
}

#[test]
it_does_not_take_a_kept_json_others_can_write() {
    # A kept JSON is printed as it is, so it is trusted as a kept tree is: the
    # reader's own, and no directory above it that others can write.
    local d at out control; d="$(mktemp -d)"
    _tbg_file "$d/big.toml"
    _tbg_run "taplo yq" "$d/cache" "" "$d/big.toml" > /dev/null
    control="$(_tbg_run "taplo yq" "$d/cache" "$_TBG_CANARY" "$d/big.toml")"
    at="$(find "$d/cache" -type f -name '*.json' | head -n 1)"
    [[ -n "$at" ]] || at="$(find "$d/cache" -type f | head -n 1)"
    chmod 666 "$at"
    out="$(_tbg_run "taplo yq" "$d/cache" "$_TBG_CANARY" "$d/big.toml")"
    rm -rf "$d"
    assert_eq "${control:0:30}" '{"zero":0,": colon-first":1,"a'
    assert_contains "$out" "parsed"
}

#[test]
it_writes_a_large_file_by_awk_as_the_floor_does() {
    # Each text ends a large file. Written by awk, whose answer is then the floor's
    # to the byte, or left to the floor, which reads it or says why it is none.
    local d t by want got; d="$(mktemp -d)"
    while IFS='~' read -r by t; do
        [[ -n "$by" ]] || continue
        printf -v t '%b' "$t"
        _tbg_file "$d/big.toml" "$t" 10
        _tbg_run "taplo yq awk" "$d/none" '_toml_jcache_store() { :; }' "$d/big.toml" > "$d/out"
        want="$_tbg_rc $(cat "$d/out")"
        _tbg_run "taplo yq" "$d/none" '_toml_jcache_store() { :; }' "$d/big.toml" > "$d/out"
        got="$_tbg_rc $(cat "$d/out")"
        [[ "$got" == "$want" ]] || fail "not as the floor: $t"$'\n'"${got: -120}"$'\n'"${want: -120}"
        assert_eq "${want%% *}" "$([[ "$by" == floor ]] && echo 2 || echo 0)" "$t"
        [[ "$by" != awk ]] || assert_not_contains "$(_tbg_run "taplo yq" "$d/none" \
            "_toml_jcache_store() { :; }; $_TBG_NO_BASH" "$d/big.toml")" "parsed" "awk left it: $t"
    done <<'CASES'
awk~
awk~digest = "pre-push-1794792541456061999.log"\n
awk~f = 1e3\ng = 3.0\nh = 6.02_2e+23\ni = +1.50\nj = -0.0\n
awk~at = 1979-05-27T07:32:00+00:00\nb = 1979-05-27 07:32:00.5z\nc = 07:32:00\n
awk~b = 9223372036854775807\nc = -9223372036854775808\nd = 0x7fff_ffff_ffff_ffff\ne = 0o17\nf = 0b1_01\n
awk~b = "\\u00e9 \\U0001F600 \\u0022 \\u005c \\u000a \\u007f \\b\\f"\n
awk~b = """\\\n\\\n   x \\\\\n"" y""""\nc = \x27\x27\x27\n\\ "\x27\x27\x27\x27\n
awk~"k \\"q\\" " = 1\n\x27l"\\\x27 = 2\n
awk~b = "\\\\\\\\n \\\\" \nc = "\\\\"\nd = "\\"\\\\\\"\\u005c\\\\u"\n
awk~b = """\n\\\\\\\n  \\"""\\\\"""\nc = """\n\n"""\nd = """a\\  \n"""\n
read~[\x27C:\\n\x27]\nx = 1\n["C:\\n".sub]\ny = 2\n
read~[[\x27\\t\x27]]\n[["\\t"]]\n
read~\x27\\b\x27.a = 1\n"\\b".b = 2\n
floor~\x27\\q\x27.a = 1\n"\\q".b = 2\n
floor~[[\x27\\d\x27]]\n[["\\d"]]\n
floor~b = "\\"\n
floor~b = "\\u12"\n
floor~b = 9223372036854775808\n
floor~b = [1, 18446744073709551615]\n
floor~c = "x"\nb = -9223372036854775809\n
floor~b = 0x8000000000000000\n
floor~n = "x\\u0000y"\n
floor~"k\\u001fz" = 1\n
floor~x = inf\n
floor~y = [nan]\n
floor~x = 2021-02-29\n
floor~x = "\xff"\n
floor~n = 1\n
CASES
    rm -rf "$d"
}

#[test]
it_writes_one_line_of_a_megabyte_in_a_time_that_grows_with_it() {
    # taplo takes half a minute for an inline table this long.
    local d t0="$SECONDS" out; d="$(mktemp -d)"
    { printf 'a = {'; printf 'k%s = "value", ' {1..60000}; printf 'z = 1}\n'; } > "$d/f.toml"
    out="$(_tbg_run "" "$d/c" "" "$d/f.toml")"
    assert_ok test "$(( SECONDS - t0 ))" -lt 10
    assert_eq "${out:0:14} ${out: -22}" '{"a":{"k1":"va 60000":"value","z":1}}'
    rm -rf "$d"
}

#[test]
it_writes_a_long_string_full_of_escapes_in_a_time_that_grows_with_it() {
    # 200000 escapes in one string, on a line and over many.
    local d t0="$SECONDS" out; d="$(mktemp -d)"
    { printf 'a = "'; printf 'x%s\\n' {1..200000}; printf '"\nb = """\n'
      printf 'x%s \\"q\\"\n' {1..100000}; printf '"""\n'; } > "$d/f.toml"
    out="$(_tbg_run "" "$d/c" "" "$d/f.toml")"
    assert_ok test "$(( SECONDS - t0 ))" -lt 10
    assert_eq "${out:0:11} ${out: -26}" '{"a":"x1\nx 9 \"q\"\nx100000 \"q\"\n"}'
    rm -rf "$d"
}

#[test]
it_keeps_a_note_that_reads_as_a_float_or_a_date_as_a_string_in_a_large_file() {
    # Not every number-shaped text is a float: a string is the string, and the
    # text of the file is converted whichever reader serves it.
    local d out; d="$(mktemp -d)"
    _tbg_file "$d/big.toml" 's = "1.5"
t = "1979-05-27"
u = "v: 2.5e3, 12:30:00"
'
    out="$(_tbg_run "taplo yq" "$d/c1" "" "$d/big.toml")"
    rm -rf "$d"
    assert_contains "$out" '"s":"1.5","t":"1979-05-27","u":"v: 2.5e3, 12:30:00"}'
}

#[test]
it_converts_a_large_file_to_the_same_text_through_every_reader() {
    # The expected text is jq's compaction of taplo's own output: a reader that
    # is not the code under test.
    command -v jq > /dev/null 2>&1 || { skip "jq absent: no second opinion on the text"; return 0; }
    _tbg_taplo || { skip "taplo absent: no taplo that prints TOML as json here"; return 0; }
    local d want got; d="$(mktemp -d)"
    _tbg_file "$d/big.toml"
    want="$("$(deps_path taplo)" get -o json < "$d/big.toml" | jq -c .)"
    got="$(_tbg_run "taplo yq awk" "$d/c1" "" "$d/big.toml")"
    assert_eq "$got" "$want" "the floor"
    got="$(_tbg_run "" "$d/c2" "" "$d/big.toml")"
    assert_eq "$got" "$want" "awk"
    rm -rf "$d"
}

# _tbg_sized <path> <bytes> -> a file of exactly that many bytes, one key
_tbg_sized() {
    local pad; printf -v pad '%*s' "$(( $2 - 7 ))" ''
    printf 'a = "%s"\n' "${pad// /x}" > "$1"
}

#[test]
it_takes_the_large_path_from_1024_bytes_and_the_tree_route_below() {
    # The kept JSON is what the large path leaves and the tree route does not.
    local d n first second; d="$(mktemp -d)"
    for n in 1023 1024; do
        _tbg_sized "$d/f$n.toml" "$n"
        first="$(_tbg_run "taplo yq" "$d/c$n" "" "$d/f$n.toml")"
        second="$(_tbg_run "taplo yq" "$d/c$n" "$_TBG_CANARY" "$d/f$n.toml")"
        if (( n == 1024 )); then assert_eq "$second" "$first" "1024 bytes is kept"
        else assert_contains "$second" "treeload" "1023 bytes is not"; fi
    done
    rm -rf "$d"
}

#[test]
it_converts_the_text_it_read_where_the_file_is_swapped_for_another_meanwhile() {
    # awk leaves the file, so the floor reads, and between the first read and the
    # second the file is replaced: the JSON kept under the first text must be the
    # first text's, never the second's.
    local d ref swapped again; d="$(mktemp -d)"
    _tbg_file "$d/f.toml"
    cp "$d/f.toml" "$d/orig.toml"
    ref="$(_tbg_run "taplo yq" "$d/ref" "" "$d/f.toml")"
    swapped="$(_tbg_run "taplo yq" "$d/c" '_toml_awk_json() { printf "swapped = 1\n" > "'"$d"'/f.toml"; return 1; }' "$d/f.toml")"
    cp "$d/orig.toml" "$d/f.toml"
    again="$(_tbg_run "taplo yq" "$d/c" "" "$d/f.toml")"
    rm -rf "$d"
    assert_eq "$swapped" "$ref"
    assert_eq "$again" "$ref"
}

#[test]
it_cuts_a_byte_order_mark_on_the_large_path() {
    local d plain bom; d="$(mktemp -d)"
    _tbg_file "$d/plain.toml"
    { printf '\xef\xbb\xbf'; cat "$d/plain.toml"; } > "$d/bom.toml"
    plain="$(_tbg_run "yq" "$d/c1" "" "$d/plain.toml")"
    bom="$(_tbg_run "yq" "$d/c2" "" "$d/bom.toml")"
    rm -rf "$d"
    assert_eq "${plain:0:12}" '{"zero":0,":'
    assert_eq "$bom" "$plain"
}

#[test]
it_does_not_take_a_kept_json_that_is_a_link_or_sits_in_a_directory_others_can_write() {
    local d at first; d="$(mktemp -d)"
    _tbg_file "$d/f.toml"
    first="$(_tbg_run "taplo yq" "$d/c" "" "$d/f.toml")"
    at="$(find "$d/c" -type f -name '*.json' | head -n 1)"
    assert_eq "$(_tbg_run "taplo yq" "$d/c" "$_TBG_CANARY" "$d/f.toml")" "$first" "the control"
    cp "$at" "$d/copy"; rm -f "$at"; ln -s "$d/copy" "$at"
    assert_contains "$(_tbg_run "taplo yq" "$d/c" "$_TBG_CANARY" "$d/f.toml")" "parsed"
    rm -f "$at"
    _tbg_run "taplo yq" "$d/c" "" "$d/f.toml" > /dev/null
    chmod 775 "${at%/*}"
    assert_contains "$(_tbg_run "taplo yq" "$d/c" "$_TBG_CANARY" "$d/f.toml")" "parsed"
    chmod 700 "${at%/*}"
    rm -rf "$d"
}
