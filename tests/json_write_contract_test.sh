#!/usr/bin/env bash
# One contract for the writes, and one for a document that is not UTF-8, held
# against every backend this machine has.
#
# `json_contract_test.sh` holds the reads to one text and one status whoever
# reads. The writes had each backend's own: a delete through a missing parent
# was status 1 under python, the document made anew under perl and the document
# as it was under jq, where a scalar on the way was jq's own status 5 and perl's
# 255. And a byte that is no part of UTF-8 came back as it was under python and
# the reader in bash, as U+FFFD under jq and as status 1 under perl.
#
# Every row is written out here and taken from no backend. `<ff>` in a row is the
# byte of that value, so the bytes can be read in the table.

use json deps test

# _jw_backends -> the backends that write which this machine can run, one a line
_jw_backends() {
    deps_has jq && printf 'jq\n'
    { deps_has python3 || deps_has python; } && printf 'python\n'
    deps_has perl && printf 'perl\n'
    return 0
}

# _jw_bytes <text> -> `_jwb`, the text with each `<xx>` the byte it names
_jw_bytes() {
    _jwb="$1"
    local b
    while [[ "$_jwb" =~ \<([0-9a-f][0-9a-f])\> ]]; do
        printf -v b "\\x${BASH_REMATCH[1]}"
        _jwb="${_jwb//"${BASH_REMATCH[0]}"/"$b"}"
    done
}

# _jw_check <rows> <backend>... -> every row answers as written under each. A row
# is op ~ document ~ second operand ~ third ~ status ~ text.
_jw_check() {
    local rows="$1" backend op doc a b rc want got out report="" n=0
    shift
    for backend in "$@"; do
        json_detect
        _JSON_IMPL="$backend"
        while IFS='~' read -r op doc a b rc want; do
            _jw_bytes "$doc"; doc="$_jwb"
            _jw_bytes "$a"; a="$_jwb"
            _jw_bytes "$b"; b="$_jwb"
            _jw_bytes "$want"; want="${_jwb}"
            [ "$op" != pretty ] || want="${want//'\n'/$'\n'}"
            got=0; out="$(json_"$op" "$doc" "$a" "$b" 2>/dev/null)" || got=$?
            n=$((n + 1))
            [ "$out|$got" = "$want|$rc" ] && continue
            report+="json_${op} [${doc}] [${a}] [${b}] under ${backend}: expected [${want}|${rc}], got [${out}|${got}]"$'\n'
        done <<<"$rows"
    done
    json_detect
    [ "$n" -gt 0 ] || report="no row was run"
    assert_empty "$report" "rows that answer otherwise than written"
}

_JW_DELETE=$(cat <<'CASES'
delete~{"a":1,"b":2}~a~~0~{"b":2}
delete~{"a":{"b":1,"c":2}}~a.b~~0~{"a":{"c":2}}
delete~{"a":{"b":{"c":1}}}~a.b.c~~0~{"a":{"b":{}}}
delete~{"a":[1,2,3]}~a.0~~0~{"a":[2,3]}
delete~{"a":[1,2,3]}~a.02~~0~{"a":[1,2]}
delete~[1,{"x":1,"y":2}]~1.x~~0~[1,{"y":2}]
delete~{"a":{"0":1,"1":2}}~a.0~~0~{"a":{"1":2}}
delete~{"0":1}~0~~0~{}
delete~{"a":null}~a~~0~{}
delete~{"a":{"b":false}}~a.b~~0~{"a":{}}
delete~{}~a~~0~{}
delete~{}~a.b.c~~0~{}
delete~{"b":2}~a.b.c~~0~{"b":2}
delete~{"a":{"x":1}}~a.b.c~~0~{"a":{"x":1}}
delete~{"a":null}~a.b~~0~{"a":null}
delete~{"a":5}~a.b~~0~{"a":5}
delete~{"a":5}~a.0~~0~{"a":5}
delete~{"a":"xyz"}~a.0~~0~{"a":"xyz"}
delete~{"a":[1,2]}~a.2~~0~{"a":[1,2]}
delete~{"a":[1,2]}~a.7.x~~0~{"a":[1,2]}
delete~{"a":[1,2]}~a.-1~~0~{"a":[1,2]}
delete~{"a":[1,2]}~a.b~~0~{"a":[1,2]}
delete~[]~0~~0~[]
delete~3~a~~0~3
delete~null~a~~0~null
delete~{"a":1}~~~1~
delete~{"a":1}~""~~1~
delete~~a~~1~
delete~nope~a~~1~
delete~{"a":1} x~a~~1~
delete~{"a":1}{"b":2}~a~~1~
delete~{"a":01}~a~~1~
CASES
)

_JW_WRITE=$(cat <<'CASES'
set~{"a":5}~a.b~1~1~
set~{"a":[1]}~a.b~1~1~
set~{"a":{}}~a.0~1~1~
set~{"a":1}~~2~0~2
set~{}~a~é~0~{"a":"é"}
set~{}~é~1~0~{"é":1}
set~{}~a~[env]~0~{"a":"[env]"}
set~{}~a~[nope~0~{"a":"[nope"}
set~{}~a~[1, {"b":null}]~0~{"a":[1,{"b":null}]}
set~{}~a~a"b\c~0~{"a":"a\"b\\c"}
set~{}~a~~0~{"a":""}
set~{"a":1} x~a~2~1~
set~{"a":1}{"b":2}~a~2~1~
set~nope~a~2~1~
merge~{"a":1,"c":{"x":1}}~{"b":2,"c":{"y":2}}~~0~{"a":1,"b":2,"c":{"y":2}}
merge~{"a":1}~~~0~{"a":1}
merge~~{"a":1}~~0~{"a":1}
merge~{"a":1}~[1]~~1~
merge~[1]~{"a":1}~~1~
merge~[1]~[2]~~1~
merge~null~{"a":1}~~1~
merge~{"a":1}~env~~1~
merge~{"a":1}~{"b":2} x~~1~
compact~{ "b": [ 1, 2 ], "a": "s" }~~~0~{"a":"s","b":[1,2]}
compact~"s"~~~0~"s"
compact~null~~~0~null
compact~{"a":1}{"b":2}~~~1~
compact~{"a":01}~~~1~
compact~   ~~~1~
pretty~{"a":1}{"b":2}~~~1~
pretty~nope~~~1~
CASES
)

# What a write takes a value for: `true`, `false`, `null`, a plain decimal, and an
# array or an object that parses are JSON, and every other text is a string.
_JW_VALUE=$(cat <<'CASES'
set~{}~a~true~0~{"a":true}
set~{}~a~null~0~{"a":null}
set~{}~a~True~0~{"a":"True"}
set~{}~a~7~0~{"a":7}
set~{}~a~-7~0~{"a":-7}
set~{}~a~-0~0~{"a":-0}
set~{}~a~1.50~0~{"a":1.50}
set~{}~a~12345678901234567890123~0~{"a":12345678901234567890123}
set~{}~a~007~0~{"a":"007"}
set~{}~a~.5~0~{"a":".5"}
set~{}~a~1.~0~{"a":"1."}
set~{}~a~1.2.3~0~{"a":"1.2.3"}
set~{}~a~-~0~{"a":"-"}
set~{}~a~1e3~0~{"a":"1e3"}
set~{}~a~12e5678~0~{"a":"12e5678"}
set~{}~a~ 7~0~{"a":" 7"}
set~{}~a~7 ~0~{"a":"7 "}
set~{}~a~"q"~0~{"a":"\"q\""}
set~{}~a~ [1]~0~{"a":" [1]"}
set~{}~a~[1e3, 2.50]~0~{"a":[1e3,2.50]}
set~{}~a~{"b":1.0}~0~{"a":{"b":1.0}}
set~{}~a~{"b":}~0~{"a":"{\"b\":}"}
set~{}~a~[01]~0~{"a":"[01]"}
CASES
    )

# A number is written as the document has it, and a string with the one spelling
# every reader here gives it.
_JW_TEXT=$(cat <<'CASES'
compact~{"x":1e3,"y":[1E5,-1.0e+2,1e-5]}~~~0~{"x":1e3,"y":[1E5,-1.0e+2,1e-5]}
compact~{"x":1e400}~~~0~{"x":1e400}
compact~{"x":1.50,"y":0.10,"z":-0}~~~0~{"x":1.50,"y":0.10,"z":-0}
compact~{"x":0.00000001,"y":0.0000000,"z":10.0000001}~~~0~{"x":0.00000001,"y":0.0000000,"z":10.0000001}
compact~{"x":12345678901234567890123}~~~0~{"x":12345678901234567890123}
compact~[9007199254740993,0.1000000000000000055511151231257827]~~~0~[9007199254740993,0.1000000000000000055511151231257827]
compact~1e3~~~0~1e3
compact~ [ 1e3 , "1e3" , "a\\\"2e4" , {"3e5":"6e7"} ] ~~~0~[1e3,"1e3","a\\\"2e4",{"3e5":"6e7"}]
compact~{"x":1e3,"x":2e3}~~~0~{"x":2e3}
compact~{"b":1e3,"a":{"d":2,"c":[]},"é":{}}~~~0~{"a":{"c":[],"d":2},"b":1e3,"é":{}}
compact~{"1":1,"a":-1.5e3}~~~0~{"1":1,"a":-1.5e3}
compact~{"n":1e3,"p":"<ee><80><80>1","q":"\ue000\ue0002","r":"<ee><80><80>\uE000"}~~~0~{"n":1e3,"p":"<ee><80><80>1","q":"<ee><80><80><ee><80><80>2","r":"<ee><80><80><ee><80><80>"}
compact~{1e3:2}~~~1~
compact~{"a" 1.5}~~~1~
compact~[1.5 2.5]~~~1~
compact~[1.5,,2]~~~1~
compact~[1e]~~~1~
compact~[1.5.2]~~~1~
compact~[1e3~~~1~
compact~["1e3]~~~1~
compact~{"x":"\u007f<7f>"}~~~0~{"x":"\u007f\u007f"}
compact~{"<7f>":1.5}~~~0~{"\u007f":1.5}
compact~{"x":"\u0001\u001f\b\f\n\r\t\/\u00e9\u2028"}~~~0~{"x":"\u0001\u001f\b\f\n\r\t/é<e2><80><a8>"}
compact~{"x":"a<01>b"}~~~1~
compact~{"<ef><bf><bf>":["\uffff","<ef><b7><90>","\ud83f\udfff",1.5]}~~~0~{"<ef><bf><bf>":["<ef><bf><bf>","<ef><b7><90>","<f0><9f><bf><bf>",1.5]}
compact~<0b>1~~~1~
set~{"n":1e3}~a~[1] [2]~0~{"a":"[1] [2]","n":1e3}
set~{"n":1e3}~a~[nope~0~{"a":"[nope","n":1e3}
set~{"n":1e3}~a~{"b":[1.50,"é"]}~0~{"a":{"b":[1.50,"é"]},"n":1e3}
set~{}~a~[<0b>1]~0~{"a":"[\u000b1]"}
get~{"<ef><bf><bf>":"<ef><bf><be>"}~<ef><bf><bf>~~0~<ef><bf><be>
compact~{"x":"a<09>b","y":1e3}~~~1~
set~{"x":1e3,"y":1.50}~k~2~0~{"k":2,"x":1e3,"y":1.50}
set~{"x":[1e3]}~x.2~[2.50]~0~{"x":[1e3,null,[2.50]]}
set~{"x":1e3}~x~s~0~{"x":"s"}
set~{"x":1e3}~x.y~s~1~
set~{"x":1e3}~~<ee><80><80>9~0~"<ee><80><80>9"
set~{"x":1e3}~s~<ee><80><80>9~0~{"s":"<ee><80><80>9","x":1e3}
delete~{"x":1e3,"y":1.50}~nope~~0~{"x":1e3,"y":1.50}
delete~{"x":[1e3,2,-0]}~x.1~~0~{"x":[1e3,-0]}
delete~{"x":1e3}~x.0~~0~{"x":1e3}
merge~{"x":1e3}~{"y":2.50,"z":[0.00000001]}~~0~{"x":1e3,"y":2.50,"z":[0.00000001]}
merge~{"x":1e3}~{"x":1E3}~~0~{"x":1E3}
merge~{"x":1e3}~1e3~~1~
pretty~{"b":[1e3,{}],"a":{"c":1.50,"d":[]}}~~~0~{\n  "a": {\n    "c": 1.50,\n    "d": []\n  },\n  "b": [\n    1e3,\n    {}\n  ]\n}
pretty~{"b":[1,{}],"a":{"c":"é"}}~~~0~{\n  "a": {\n    "c": "é"\n  },\n  "b": [\n    1,\n    {}\n  ]\n}
pretty~[]~~~0~[]
pretty~"s<7f>"~~~0~"s\u007f"
pretty~1e3~~~0~1e3
get~{"x":0.00000001}~x~~0~0.00000001
get~{"x":[0.0000000,"\ue0001",1e3]}~x~~0~[0.0000000,"<ee><80><80>1",1e3]
get~{"x":"<ee><80><80>1","y":1e3}~x~~0~<ee><80><80>1
get~{"x":["\u007f"]}~x~~0~["\u007f"]
get~{"x":"a<01>b"}~x~~1~
type~{"x":12345678901234567890123}~x~~0~number
length~{"x":12345678901234567890123}~x~~1~
length~{"x":1e3}~x~~1~
CASES
    )

# Every form of a byte that is no part of UTF-8: one no sequence holds, a lead
# with nothing after it, a continuation alone, an overlong form, a surrogate half
# and a code point past the last, in a value, in a key and outside a string. Then
# what stands beside them and is UTF-8: U+FFFD itself, the last code point, a
# control character past ASCII.
_JW_BYTES=$(cat <<'CASES'
get~{"a":"x<ff>y","b":1}~a~~1~
get~{"a":"x<ff>y","b":1}~b~~1~
get~{"a":"<c3>"}~a~~1~
get~{"a":"<80>"}~a~~1~
get~{"a":"<c0><af>"}~a~~1~
get~{"a":"<e0><80><80>"}~a~~1~
get~{"a":"<ed><a0><80>"}~a~~1~
get~{"a":"<f4><90><80><80>"}~a~~1~
get~{"a":"<ef><bf><bd><ff>"}~a~~1~
get~{"<ff>":1,"a":2}~a~~1~
get~{"a":1}<ff>~a~~1~
get~{"a":"<ff>","a":"ok"}~a~~1~
get~{"a":{"<ff>":1},"a":2}~a~~1~
valid~{"a":"<ff>","a":"ok"}~~~1~
get~{"a":1}~<ff>~~1~
length~{"a":"x<ff>y"}~a~~1~
type~{"a":"x<ff>y"}~a~~1~
type~{"a":"<ed><a0><80>"}~a~~1~
keys~{"a":"x<ff>y"}~~~1~
has~{"a":"x<ff>y","b":1}~b~~1~
valid~{"a":"x<ff>y"}~~~1~
valid~{"a":"<ed><a0><80>"}~~~1~
valid~{"a":"<f4><90><80><80>"}~~~1~
valid~{"a":"<c0><af>"}~~~1~
get~{"a":"<ef><bf><bd>"}~a~~0~�
length~{"a":"<ef><bf><bd>"}~a~~0~1
valid~{"a":"<ef><bf><bd>"}~~~0~
valid~{"a":"<f4><8f><bf><bf>"}~~~0~
valid~{"a":"<ef><bf><bf><ef><b7><90><ed><9f><bf><ee><80><80>"}~~~0~
get~{"a":"é","b":"漢😀"}~b~~0~漢😀
length~{"a":"<c2><80>"}~a~~0~1
CASES
)

_JW_BYTES_WRITE=$(cat <<'CASES'
set~{"a":"x<ff>y"}~b~1~1~
set~{}~a~x<ff>y~1~
set~{}~<ff>~1~1~
set~{"a":"<ef><bf><bd>"}~b~1~0~{"a":"�","b":1}
set~{}~a~<ef><bf><bd>~0~{"a":"�"}
delete~{"a":"x<ff>y","b":1}~b~~1~
delete~{"a":"<ed><a0><80>","b":1}~b~~1~
delete~{"a":"<ef><bf><bd>","b":1}~b~~0~{"a":"�"}
merge~{"a":"x<ff>y"}~{}~~1~
merge~{}~{"a":"x<ff>y"}~~1~
compact~{"a":"x<ff>y"}~~~1~
compact~{"a":"<ef><bf><bd>"}~~~0~{"a":"�"}
pretty~{"a":"x<ff>y"}~~~1~
CASES
)

# _jw_tools <rows> -> the rows under every backend that writes, or a skip
_jw_tools() {
    local -a tools=()
    mapfile -t tools < <(_jw_backends)
    if (( ${#tools[@]} == 0 )); then skip "no jq, python or perl on this machine"; return 0; fi
    _jw_check "$1" "${tools[@]}"
}

#[test]
it_deletes_what_a_path_finds_and_leaves_the_rest_on_every_backend() { _jw_tools "$_JW_DELETE"; }

#[test]
it_writes_one_document_and_gives_one_status_on_every_backend() { _jw_tools "$_JW_WRITE"; }

#[test]
it_takes_one_set_of_texts_for_json_on_every_backend() { _jw_tools "$_JW_VALUE"; }

#[test]
it_writes_a_number_and_a_string_with_one_text_on_every_backend() { _jw_tools "$_JW_TEXT"; }

#[test]
it_reads_no_document_that_is_not_utf8_on_any_backend() {
    local -a all=()
    mapfile -t all < <(_jw_backends)
    _jw_check "$_JW_BYTES" "${all[@]}" bash
}

#[test]
it_reads_no_document_that_is_not_utf8_where_the_reader_in_bash_goes_first() {
    # No backend named, so a small document is the reader's in bash and the tool
    # is behind it.
    _jw_check "$_JW_BYTES" ""
}

#[test]
it_writes_nothing_that_is_not_utf8_on_any_backend() { _jw_tools "$_JW_BYTES_WRITE"; }

#[test]
it_keeps_json_get_from_finding_what_json_delete_took_out() {
    # The rule the delete rows spell, over every path of one document: what is
    # there goes, and what is not changes nothing.
    local doc='{"a":{"b":[1,{"c":null}],"0":"z"},"d":""}' backend path before after
    for backend in $(_jw_backends); do
        json_detect
        _JSON_IMPL="$backend"
        before="$(json_compact "$doc")"
        for path in a a.b a.b.0 a.b.1 a.b.1.c a.0 d a.b.2 a.x a.b.1.c.e d.e x.y; do
            after="$(json_delete "$doc" "$path")"
            if json_get "$doc" "$path" >/dev/null 2>&1; then
                [ "$after" != "$before" ]; assert_eq "$?" "0" "$path is taken out, under $backend"
            else
                assert_eq "$after" "$before" "$path leads nowhere, under $backend"
            fi
        done
    done
    json_detect
}

#[test]
it_tells_a_replaced_byte_from_the_character_itself_in_a_large_document() {
    # Past the size the reader in bash checks for the others, one U+FFFD that
    # the document holds, and then one byte that jq would read as it.
    local -a tools=()
    mapfile -t tools < <(_jw_backends)
    if (( ${#tools[@]} == 0 )); then skip "no jq, python or perl on this machine"; return 0; fi
    local pad backend
    printf -v pad '%*s' "$(( _JSON_FLOOR_MAX + 10 ))" ''
    for backend in "${tools[@]}"; do
        json_detect
        _JSON_IMPL="$backend"
        assert_eq "$(json_get '{"a":"�","b":"'"$pad"'"}' a; echo "$?")" $'�\n0' "the character, under $backend"
        assert_eq "$(json_get $'{"a":"\xff","b":"'"$pad"'"}' a; echo "$?")" "1" "the byte, under $backend"
    done
    json_detect
}

#[test]
it_gives_a_long_text_back_whole_on_every_backend() {
    # jq reads its input in pieces, and a character across the end of one came out
    # as two U+FFFD from a document read as text, in what a write printed and a
    # get found alike. Characters of two, three and four bytes, each at every
    # place it can fall, past the size the reader in bash answers for.
    local -a tools=()
    mapfile -t tools < <(_jw_backends)
    if (( ${#tools[@]} == 0 )); then skip "no jq, python or perl on this machine"; return 0; fi
    local backend ch pad s doc
    for backend in "${tools[@]}"; do
        json_detect
        _JSON_IMPL="$backend"
        for ch in é 漢 😀; do
            for pad in "" x xx xxx; do
                printf -v s '%*s' 20000 ''
                s="$pad${s// /"$ch"}"
                doc="{\"a\":\"$s\",\"b\":1}"
                [[ "$(json_get "$doc" a)" == "$s" ]]; assert_eq "$?" "0" "get, $ch after [$pad], under $backend"
                [[ "$(json_delete "$doc" b)" == "{\"a\":\"$s\"}" ]]; assert_eq "$?" "0" "delete, $ch after [$pad], under $backend"
            done
            [[ "$(json_set "$doc" b 2)" == "{\"a\":\"$s\",\"b\":2}" ]]; assert_eq "$?" "0" "set, $ch, under $backend"
            [[ "$(json_compact "$doc")" == "$doc" ]]; assert_eq "$?" "0" "compact, $ch, under $backend"
            [[ "$(json_merge "$doc" '{"b":2}')" == "{\"a\":\"$s\",\"b\":2}" ]]; assert_eq "$?" "0" "merge, $ch, under $backend"
            [[ "$(json_pretty "$doc")" == *"$s"* ]]; assert_eq "$?" "0" "pretty, $ch, under $backend"
        done
    done
    json_detect
}

#[test]
it_hands_jq_a_document_through_no_file_and_says_nothing_of_a_pipe() {
    # A here-document is a file under the temporary directory, which may not be
    # there, and a caller that ignores SIGPIPE was told of a pipe jq closed early.
    deps_has jq || { skip "no jq on this machine"; return 0; }
    json_detect
    _JSON_IMPL=jq
    local pad out here
    printf -v pad '%*s' 200000 ''
    here="$(sed -n '/<<[^<]/p' "${NUTSHELL_ROOT}/lib/json/impl/jq.sh")"
    assert_empty "$here" "no here-document"
    out="$(trap '' PIPE; json_get "{\"a\":\"x\",\"b\":\"$pad\"}" a 2>&1; json_get "nope $pad" a 2>&1; echo "$?")"
    assert_eq "$out" $'x\n1'
    json_detect
}

#[test]
it_says_that_jq_cannot_be_asked_and_not_that_a_document_is_not_json() {
    deps_has jq || { skip "no jq on this machine"; return 0; }
    local d out rc=0
    d="$(mktemp -d "${TMPDIR:-/tmp}/nutshell-jw.XXXXXX")"
    printf '#!/bin/sh\nexit 2\n' > "$d/jq"; chmod +x "$d/jq"
    json_detect
    _JSON_IMPL=jq
    _json_now
    out="$(_TOOL_PATH_jq="$d/jq"; json_get '{"a":1}' a 2>&1)" || rc=$?
    json_detect
    rm -rf "$d"
    assert_eq "$rc" "2"
    assert_contains "$out" "/dev/fd"
}

#[test]
it_does_not_blame_what_jq_was_given_for_an_answer_it_could_not_write() {
    # jq ends with the same status for both.
    deps_has jq || { skip "no jq on this machine"; return 0; }
    [[ -c /dev/full ]] || { skip "no /dev/full on this machine"; return 0; }
    json_detect
    _JSON_IMPL=jq
    local out rc=0
    out="$(json_compact '{"a":1}' 2>&1 >/dev/full)" || rc=$?
    json_detect
    assert_eq "$rc $out" "1 "
}

#[test]
it_leaves_a_file_as_it_was_where_there_is_nothing_to_write_to_it() {
    local backend d doc rc
    d="$(mktemp -d "${TMPDIR:-/tmp}/nutshell-jw.XXXXXX")"
    for backend in $(_jw_backends); do
        json_detect
        _JSON_IMPL="$backend"
        for doc in '{"a":1}{"b":2}' nope $'{"a":"\xff"}' ''; do
            printf 'kept' > "$d/f.json"
            rc=0; json_write "$doc" "$d/f.json" 2>/dev/null || rc=$?
            assert_eq "$rc $(cat "$d/f.json")" "1 kept" "[$doc] under $backend"
        done
        assert_ok json_write '{"a":1}' "$d/f.json"
        assert_eq "$(json_compact "$(cat "$d/f.json")")" '{"a":1}'
    done
    json_detect
    rm -rf "$d"
}

#[test]
it_refuses_a_row_a_backend_gets_wrong() {
    # The control: a row off by one character, or by its status, has to fail.
    local -a tools=()
    mapfile -t tools < <(_jw_backends)
    if (( ${#tools[@]} == 0 )); then skip "no jq, python or perl on this machine"; return 0; fi
    assert_refused _jw_check 'delete~{"a":1,"b":2}~a~~0~{"b":3}' "${tools[0]}"
    assert_refused _jw_check 'delete~{"a":1,"b":2}~a~~1~{"b":2}' "${tools[0]}"
}
