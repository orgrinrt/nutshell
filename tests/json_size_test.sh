#!/usr/bin/env bash
# A read costs about what the document weighs, not what it weighs squared.
#
# jq was asked to check every token of the document against JSON before reading
# it, with `gsub` and `scan` over the whole text, and that is quadratic: a read
# of a string out of a megabyte took three minutes. Each call here runs against
# a clock and is stopped by `timeout` where the clock fails it, so a regression
# goes red in seconds and not in minutes. The budget is a hundred times what a
# correct read takes on this machine; it is a bound and not a benchmark, and a
# number that feeds a decision comes from `benches/`.

use json deps test

# The seconds a read of any size here may take
_JS_BUDGET=5

# _js_doc <kind> <bytes> -> a document of about that size on stdout
#   strings: an array of strings of a thousand characters
#   tokens:  an array of small objects, one token each of number, string, null
_js_doc() {
    local kind="$1" bytes="$2" n chunk
    case "$kind" in
        strings)
            chunk="$(printf 'abcdefghij%.0s' $(seq 1 100))"
            n=$(( bytes / 1004 ))
            printf '['
            printf '"%s",' $(seq 1 "$n" | sed "s/.*/$chunk/")
            printf '"last"]' ;;
        tokens)
            n=$(( bytes / 29 ))
            printf '['
            printf "{\"n\":${3:-1},\"s\":\"ab\\\\\"c\",\"f\":null},%.0s" $(seq 1 "$n")
            printf '{"n":2}]' ;;
    esac
}

# _js_timed <backend> <document> <path> -> `text|status|seconds`, killed at the budget
_js_timed() { _js_timed_hiding "" "$@"; }

# _js_timed_hiding <tools to hide> <backend> <document> <path> -> the same with
# those tools hidden from deps in the child; the call is `_JS_CALL`, or a json_get
_js_timed_hiding() {
    local hide="$1" backend="$2" doc="$3" path="$4" out rc=0 t0 t1 f
    t0="$EPOCHREALTIME"
    # The document goes through a file: it is more than an argument can hold.
    f="$(mktemp)"; printf '%s' "$doc" > "$f"
    out="$(NUT_DEPS_HIDE="$hide" timeout "$_JS_BUDGET" bash -c '
        . "$1/init" || exit 1
        use json
        json_detect; _JSON_IMPL="$2"
        "$5" "$(cat "$3")" "$4"' _ "$NUTSHELL_ROOT" "$backend" "$f" "$path" "${_JS_CALL:-json_get}" 2>/dev/null)" || rc=$?
    rm -f "$f"
    t1="$EPOCHREALTIME"
    printf '%s|%s|%s' "$out" "$rc" "$(( (${t1/./} - ${t0/./}) / 1000000 ))"
}

#[test]
it_reads_a_string_out_of_a_megabyte_under_jq_inside_the_budget() {
    deps_has jq || { skip "no jq on this machine"; return 0; }
    local doc got; doc="$(_js_doc strings 1000000)"
    assert_eq "$(( ${#doc} > 900000 ))" "1" "the document is a megabyte"
    got="$(_js_timed jq "$doc" 10)"
    assert_eq "${got%|*|*}" "abcdefghij$(printf 'abcdefghij%.0s' $(seq 1 99))" "jq, a string out of a megabyte"
    assert_eq "$(( ${got##*|} < _JS_BUDGET ))" "1" "jq took ${got##*|} s of $_JS_BUDGET"
}

#[test]
it_reads_an_integer_out_of_a_megabyte_of_small_tokens_under_jq_inside_the_budget() {
    deps_has jq || { skip "no jq on this machine"; return 0; }
    local doc got; doc="$(_js_doc tokens 900000)"
    got="$(_js_timed jq "$doc" 5.n)"
    assert_eq "${got%|*|*}" "1" "jq, an integer out of small tokens"
    assert_eq "$(( ${got##*|} < _JS_BUDGET ))" "1" "jq took ${got##*|} s of $_JS_BUDGET"
}

#[test]
it_reads_a_fraction_out_of_a_megabyte_under_jq_inside_the_budget() {
    # jq 1.7 prints a fraction as written, so nothing has to read the document
    # again; handing it to the reader in bash took fifteen seconds.
    deps_has jq || { skip "no jq on this machine"; return 0; }
    local doc got; doc="$(_js_doc tokens 900000 0.5)"
    got="$(_js_timed jq "$doc" 5.n)"
    assert_eq "${got%|*|*}" "0.5" "jq, a fraction out of small tokens"
    assert_eq "$(( ${got##*|} < _JS_BUDGET ))" "1" "jq took ${got##*|} s of $_JS_BUDGET"
}

#[test]
it_reads_an_exponent_out_of_a_megabyte_under_jq_inside_the_budget() {
    # jq spells an exponent its own way, so it runs twice for one, the second time
    # over the document with its numbers in strings, and asks nothing else.
    deps_has jq || { skip "no jq on this machine"; return 0; }
    local doc got; doc="$(_js_doc tokens 900000 1e3)"
    got="$(_js_timed_hiding "python python3 perl" jq "$doc" 5.n)"
    assert_eq "${got%|*|*}" "1e3" "jq alone, an exponent out of small tokens"
    assert_eq "$(( ${got##*|} < _JS_BUDGET ))" "1" "jq took ${got##*|} s of $_JS_BUDGET"
}

#[test]
it_writes_a_large_document_with_exponents_in_it_inside_the_budget() {
    local doc got want b ran=0
    doc="$(_js_doc tokens 200000 1e3)"
    want="[$(printf "{\"f\":null,\"n\":1e3,\"s\":\"ab\\\\\"c\"},%.0s" $(seq 2 $(( 200000 / 29 )))){\"n\":2}]"
    for b in jq python perl; do
        case "$b" in
            python) { deps_has python3 || deps_has python; } || continue ;;
            *) deps_has "$b" || continue ;;
        esac
        ran=1
        got="$(_JS_CALL=json_delete _js_timed "$b" "$doc" 0)"
        assert_eq "$([[ "${got%|*|*}" == "$want" ]]; echo "$?")" "0" "$b"
        assert_eq "$(( ${got##*|} < _JS_BUDGET ))" "1" "$b took ${got##*|} s of $_JS_BUDGET"
    done
    [ "$ran" = 1 ] || skip "no jq, python or perl on this machine"
}

#[test]
it_reads_a_string_and_an_integer_out_of_a_megabyte_under_python_and_perl() {
    # They took the document as an argument, which the kernel caps at about
    # 128 KB, and answered nothing above it.
    local doc got b ran=0; doc="$(_js_doc tokens 900000)"
    for b in python perl; do
        case "$b" in
            python) { deps_has python3 || deps_has python; } || continue ;;
            perl) deps_has perl || continue ;;
        esac
        ran=1
        got="$(_js_timed "$b" "$doc" 5.n)"
        assert_eq "${got%|*|*}" "1" "$b, an integer out of a megabyte"
        assert_eq "$(( ${got##*|} < _JS_BUDGET ))" "1" "$b took ${got##*|} s of $_JS_BUDGET"
        got="$(_js_timed "$b" "$doc" 5.s)"
        assert_eq "${got%|*|*}" 'ab"c' "$b, a string out of a megabyte"
    done
    [ "$ran" = 1 ] || skip "no python or perl on this machine"
}

#[test]
it_reads_an_integer_out_of_a_hundred_kilobytes_under_python_and_perl_inside_the_budget() {
    local doc got b ran=0; doc="$(_js_doc tokens 100000)"
    for b in python perl; do
        case "$b" in
            python) { deps_has python3 || deps_has python; } || continue ;;
            perl) deps_has perl || continue ;;
        esac
        ran=1
        got="$(_js_timed "$b" "$doc" 5.n)"
        assert_eq "${got%|*|*}" "1" "$b, an integer out of 100 KB"
        assert_eq "$(( ${got##*|} < _JS_BUDGET ))" "1" "$b took ${got##*|} s of $_JS_BUDGET"
    done
    [ "$ran" = 1 ] || skip "no python or perl on this machine"
}

#[test]
it_writes_a_value_of_many_numbers_on_every_backend() {
    # Under what one argument may hold as it is, and over it with each number
    # marked, which a document with an exponent has jq do.
    local value out b ran=0
    value="[$(printf '1,%.0s' {1..30000})\"é\"]"
    for b in jq python perl; do
        case "$b" in
            python) { deps_has python3 || deps_has python; } || continue ;;
            *) deps_has "$b" || continue ;;
        esac
        ran=1
        out="$(json_detect; _JSON_IMPL="$b"; json_set '{"p":1e3}' k "$value")"
        assert_eq "$([[ "$out" == "{\"k\":$value,\"p\":1e3}" ]]; echo "$?")" "0" "a set under $b"
        out="$(json_detect; _JSON_IMPL="$b"; json_merge '{"p":1e3}' "{\"k\":$value}")"
        assert_eq "$([[ "$out" == "{\"k\":$value,\"p\":1e3}" ]]; echo "$?")" "0" "a merge under $b"
    done
    [ "$ran" = 1 ] || skip "no jq, python or perl on this machine"
}

# _js_write <backend> <call> <arguments...> -> `text|status`, stderr dropped
_js_write() {
    local rc=0 out b="$1"; shift
    out="$(json_detect; _JSON_IMPL="$b"; "$@" 2>/dev/null)" || rc=$?
    printf '%s|%s' "$out" "$rc"
}

#[test]
it_writes_a_value_longer_than_one_argument_holds() {
    # A value was handed to the tool as an argument, which linux caps at 128 KB,
    # and past it the write printed nothing, status 1.
    local many text json odd broken b ran=0
    many="[$(printf '1234567,%.0s' {1..30000})\"é\"]"
    # A character of two bytes at every offset of a tool's read buffer.
    text="$(printf 'é"x\\ y\tz%.0s' {1..25000})"
    json="$(json_array "$text")"; json="${json#[}"; json="${json%]}"
    # Shaped like JSON and none, and a number jq would respell in one that is.
    broken="${many%]}"
    odd="[$(printf '1.50,%.0s' {1..40000})1e3]"
    for b in jq python perl; do
        case "$b" in
            python) { deps_has python3 || deps_has python; } || continue ;;
            *) deps_has "$b" || continue ;;
        esac
        ran=1
        assert_ok test "$(_js_write "$b" json_set '{"p":1e3}' k.0 "$many")" = "{\"k\":[$many],\"p\":1e3}|0"
        assert_ok test "$(_js_write "$b" json_set '{"p":1}' k "$odd")" = "{\"k\":$odd,\"p\":1}|0"
        assert_ok test "$(_js_write "$b" json_set '{"p":1}' k "$text")" = "{\"k\":$json,\"p\":1}|0"
        assert_ok test "$(_js_write "$b" json_set '{}' k "${broken//\"/}")" = "{\"k\":\"${broken//\"/}\"}|0"
        assert_ok test "$(_js_write "$b" json_merge '{"a":1e3}' "{\"k\":$many}")" = "{\"a\":1e3,\"k\":$many}|0"
        # What is no document is still none, whatever the value would make of it.
        assert_eq "$(_js_write "$b" json_set '1,2' k "$many")" "|1" "$b, a set in two values"
        assert_eq "$(_js_write "$b" json_merge '{}' "$many")" "|1" "$b, a merge of an array"
        assert_eq "$(_js_write "$b" json_merge '{}' "{\"k\":$broken")" "|1" "$b, a merge of no JSON"
        assert_eq "$(_js_write "$b" json_merge '{},{}' "{\"k\":$many}")" "|1" "$b, a merge into two values"
    done
    [ "$ran" = 1 ] || skip "no jq, python or perl on this machine"
}

#[test]
it_says_why_it_refuses_a_path_no_tool_could_be_given() {
    local path b out rc call
    path="$(printf 'k%.0s' {1..140000})"
    for b in jq python perl; do
        case "$b" in
            python) { deps_has python3 || deps_has python; } || continue ;;
            *) deps_has "$b" || continue ;;
        esac
        for call in json_get json_keys json_delete json_set; do
            rc=0; out="$(json_detect; _JSON_IMPL="$b"; "$call" '{"a":1}' "$path" 1 2>&1)" || rc=$?
            assert_eq "$rc" "2" "$call under $b"
            assert_contains "$out" "path" "$call under $b"
        done
    done
}
