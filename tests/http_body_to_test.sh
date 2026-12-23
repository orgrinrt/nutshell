#!/usr/bin/env bash
# Tests for a body that goes to a file, and for one that comes compressed.
#
# A variable of bash holds no NUL, so an image asked for with `http_get` came back
# with holes in it, and `http_download`, which keeps the bytes, keeps none of an
# answer that is an error. Both tools are driven, against `nc` on the loopback.

use http deps test
source "${BASH_SOURCE[0]%/*}/fixtures/hide_tools.sh"
source "${BASH_SOURCE[0]%/*}/fixtures/http_server.sh"

HTTP_TIMEOUT=2
export NUT_HTTP_RETRIES=1 NUT_HTTP_RETRY_DELAY=0.01

# _hb_each <function> -> run with curl and with wget, a server's directory in `$DIR`
_hb_each() {
    srv_available || { skip "no nc on this machine"; return 0; }
    local tool ran=0
    for tool in curl wget; do
        deps_has "$tool" || continue
        ran=1
        ( [[ "$tool" == curl ]] || _hide_tools curl; http_detect
          DIR="$(mktemp -d)"; PORT="$(srv_port)"; URL="http://127.0.0.1:$PORT/x"
          "$1" "$tool"; srv_stop; rm -rf "$DIR" ) || return 1
    done
    [[ "$ran" == 1 ]] || skip "neither curl nor wget is on this machine"
}

# _hb_tries <n> <call...> -> the call, tried again so many times at most
_hb_tries() { local -x NUT_HTTP_RETRIES="$1"; shift; "$@"; }

# _hb_raw <headers, each ended> <body in printf's escapes> <its length> -> a behaviour
_hb_raw() { printf 'raw:HTTP/1.1 %s\\r\\n%sContent-Length: %s\\r\\nConnection: close\\r\\n\\r\\n%s' "$4" "$1" "$3" "$2"; }

_hb_bytes() {
    srv_start "$PORT" "$DIR" "$(_hb_raw 'Content-Type: image/x\r\n' 'a\x00b\xff\n\n' 6 '200 OK')" \
        "$(_hb_raw 'Content-Type: text/plain\r\n' 'no\x00pe' 5 '404 Not Found')"
    printf 'old and longer than the new one' > "$DIR/out"; chmod 640 "$DIR/out"
    assert_ok http_get "$URL" --body-to "$DIR/out"
    assert_eq "$(od -An -tx1 "$DIR/out" | tr -d ' \n')" "610062ff0a0a" "$1, every byte"
    assert_eq "$(http_status) $(http_header Content-Type) [$(http_body)]" "200 image/x []" "$1"
    assert_eq "$(find "$DIR/out" -perm 640 | grep -c .)" "1" "$1, its mode"
    assert_ok http_post "$URL" data "--body-to=$DIR/new"
    assert_eq "$(http_status) $(od -An -tx1 "$DIR/new" | tr -d ' \n')" "404 6e6f007065" "$1, of an error as well"
}

#[test]
it_puts_the_bytes_of_an_answer_in_a_file_whatever_its_status() { _hb_each _hb_bytes; }

_hb_nothing() {
    srv_start "$PORT" "$DIR" "503:a page of the try before" "$(_hb_raw '' '' 0 '200 OK')"
    printf 'old' > "$DIR/out"
    assert_ok http_get "$URL" --body-to "$DIR/out"
    assert_eq "$(http_status) $(wc -c < "$DIR/out" | tr -d ' ')" "200 0" "$1, a body of nothing"
}

#[test]
it_leaves_nothing_of_the_file_or_of_a_try_before_in_an_empty_body() { _hb_each _hb_nothing; }

_hb_broken() {
    srv_start "$PORT" "$DIR" 'cut:HTTP/1.1 200 OK\r\nContent-Length: 50\r\nConnection: close\r\n\r\nshort' \
        'cut:HTTP/1.1 200 OK\r\nContent-Length: 50\r\nConnection: close\r\n\r\nshort' "200:whole"
    printf 'old' > "$DIR/out"
    assert_fails http_get "$URL" --body-to "$DIR/out"
    assert_eq "$(http_status)|$(cat "$DIR/out")" "|old" "$1"
    assert_contains "$(http_body)" "$1 error: "
    assert_eq "$(find "$DIR" -name 'out.*' | grep -c .)" "0" "$1, nothing beside it"
    http_get "$URL" >/dev/null || true
    assert_eq "$(http_status)" "200" "$1, one that answers"
    assert_fails http_get "$URL" --body-to "$DIR/no/such/out"
    assert_contains "$(http_body)" "Cannot write"
    assert_eq "$(http_status)$(http_headers)" "" "$1, and no status of the call before"
    assert_fails http_get "$URL" --body-to "$DIR"
    assert_contains "$(http_body)" "Cannot write" "$1, a directory"
}

#[test]
it_leaves_the_file_as_it_was_where_there_was_no_answer() { _hb_each _hb_broken; }

_hb_broken_error() {
    # wget ends the same for an error whose body came whole and for one that broke off.
    local head='Content-Length: 50\r\nConnection: close\r\n\r\n' at
    local e404="cut:HTTP/1.1 404 Not Found\\r\\n$head" e500="cut:HTTP/1.1 500 Error\\r\\n$head"
    srv_start "$PORT" "$DIR" "${e404}short" "${e500}short" "$e500" "${e404}short" "${e404}short" \
        "${e500}short" "${e500}short" "${e500}short" "404:whole" "$e404"
    printf 'old' > "$DIR/out"
    for at in "a 404" "a 500" "one with no body at all"; do
        assert_fails _hb_tries 0 http_get "$URL" --body-to "$DIR/out"
        assert_eq "$(http_status)$(http_headers)|$(cat "$DIR/out")" "|old" "$1, $at"
        assert_contains "$(http_body)" "$1 error: "
    done
    assert_fails _hb_tries 0 http_get "$URL"
    assert_eq "$(http_status)" "" "$1, with the body in a variable"
    assert_fails _hb_tries 0 http_get "$URL" --body-to /dev/null
    # It is tried again where one with no answer is, and a POST is sent once.
    assert_fails _hb_tries 1 http_get "$URL" --body-to "$DIR/out"
    assert_fails _hb_tries 1 http_post "$URL" data --body-to "$DIR/out"
    assert_eq "$(cat "$DIR/out")" "old" "$1"
    assert_ok _hb_tries 0 http_get "$URL" --body-to "$DIR/out"
    assert_eq "$(http_status)|$(cat "$DIR/out")" "404|whole" "$1, the one after is the one that is whole"
    assert_ok _hb_tries 0 http_head "$URL"
    assert_eq "$(http_status)" "404" "$1, and a HEAD, which has a length and no body"
}

#[test]
it_takes_no_error_that_broke_off_for_a_whole_one() { _hb_each _hb_broken_error; }

_hb_measured() {
    [[ "$1" == wget ]] || return 0
    local head='cut:HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 50\r\n'
    srv_start "$PORT" "$DIR" "${head}Content-Encoding: identity\\r\\n\\r\\nshort" \
        "${head}Content-Encoding: gzip\\r\\n\\r\\nshort" "404:the whole page"
    printf 'old' > "$DIR/out"
    assert_fails _hb_tries 0 http_get "$URL" --body-to "$DIR/out"
    assert_eq "$(http_status)|$(cat "$DIR/out")" "|old" "one named as not packed"
    assert_ok _hb_tries 0 http_get "$URL" --body-to "$DIR/out"
    assert_eq "$(http_status)|$(cat "$DIR/out")" "404|short" "one packed that nobody asked to be"
    assert_ok _hb_tries 0 http_get "$URL" --body-to "$DIR/out" --no-content-on-error
    assert_eq "$(http_status)|$(cat "$DIR/out")" "404|" "one an option of the caller's asked no body of"
}

#[test]
it_measures_an_error_wget_took_only_where_its_length_is_that_of_what_comes() {
    deps_has wget || { skip "no wget on this machine"; return 0; }
    _hb_each _hb_measured
}

#[test]
it_makes_no_file_of_a_descriptor_that_is_none() {
    http_ready 2>/dev/null || { skip "neither curl nor wget is on this machine"; return 0; }
    local d at; d="$(mktemp -d)"
    for at in /dev/fd/zz /dev/fd/../fd/zz /dev/fd/ /proc/self/fd/zz; do
        ( CDPATH= cd -- "$d" && http_get http://127.0.0.1:1/ --body-to "$at"; http_body > "$d/said" ) 2>/dev/null
        assert_contains "$(cat "$d/said")" "Cannot write" "$at"
        assert_eq "$(ls "$d")" "said" "$at"
    done
    rm -rf "$d"
}

_hb_open() {
    # A 503 and then the answer: a pipe and what the caller has open get one body.
    srv_start "$PORT" "$DIR" "503:the page of a try" "200:first" "200:second" "200:third" "200:fourth" "200:fifth"
    mkfifo "$DIR/pipe"; ( cat "$DIR/pipe" > "$DIR/piped" ) &
    assert_ok http_get "$URL" --body-to "$DIR/pipe"
    wait "$!"
    assert_eq "$(cat "$DIR/piped")" "first" "$1, a pipe"
    { echo before; http_get "$URL" --body-to /dev/stdout; echo ":$?"; } > "$DIR/cap"
    assert_eq "$(cat "$DIR/cap")" "before
second:0" "$1, the output, where it is a file"
    assert_eq "$(http_get "$URL" --body-to /dev/stdout | cat)" "third" "$1, and a pipe"
    { echo before >&7; http_get "$URL" --body-to /dev/fd/7; echo ":$?" >&7; } 7> "$DIR/cap"
    assert_eq "$(cat "$DIR/cap")" "before
fourth:0" "$1, a descriptor"
    { echo before; http_download "$URL" /dev/stdout; echo ":$?"; } > "$DIR/cap"
    assert_eq "$(cat "$DIR/cap")" "before
fifth:0" "$1, a download"
}

#[test]
it_writes_a_body_once_to_a_pipe_and_to_what_the_caller_has_open() { _hb_each _hb_open; }

# _hb_packed <text> -> `$text`, it packed, in printf's escapes, and `$n` how long that is
_hb_packed() {
    local packed; packed="$(printf '%s' "$1" | gzip -nc | od -An -v -tx1 | tr -d ' \n')"
    n="$(( ${#packed} / 2 ))" text=""
    while [[ -n "$packed" ]]; do text+="\\x${packed:0:2}"; packed="${packed:2}"; done
}

_hb_gzip_not_whole() {
    local n text; _hb_packed 'plain words, and some more of them to have some length'
    local cut="${text:0:$(( ${#text} / 8 * 4 ))}" short long
    # Broken off before its length, and whole by its length and no whole gzip.
    long="cut:HTTP/1.1 200 OK\\r\\nContent-Encoding: gzip\\r\\nContent-Length: $n\\r\\nConnection: close\\r\\n\\r\\n$cut"
    short="$(_hb_raw 'Content-Encoding: gzip\r\n' "$cut" "$(( ${#cut} / 4 ))" '200 OK')"
    srv_start "$PORT" "$DIR" "$long" "$long" "$long" "$long" "$short" "$short"
    printf 'old' > "$DIR/out"
    assert_fails http_get "$URL" --compressed --body-to "$DIR/out"
    assert_eq "$(http_status)|$(cat "$DIR/out")" "|old" "$1, broken off"
    assert_fails http_download "$URL" "$DIR/out" --compressed
    assert_eq "$(cat "$DIR/out")" "old" "$1, a download broken off"
    # curl gives what it could unpack of this one, and says nothing.
    [[ "$1" == wget ]] || return 0
    assert_fails http_get "$URL" --compressed --body-to "$DIR/out"
    assert_eq "$(http_status)|$(cat "$DIR/out")" "|old" "$1, no whole gzip"
}

#[test]
it_takes_no_compressed_answer_that_broke_off_for_a_whole_one() {
    deps_has gzip || { skip "no gzip on this machine"; return 0; }
    _hb_each _hb_gzip_not_whole
}

_hb_gzip_named() {
    local n text answer; _hb_packed 'plain words'
    answer="$(_hb_raw 'Content-Type: application/x-gzip\r\ncontent-encoding: GZIP\r\n' "$text" "$n" '200 OK')"
    URL="${URL%/x}/x.tgz"
    srv_start "$PORT" "$DIR" "$answer" "$answer" "$(_hb_raw '' "$text" "$n" '200 OK')"
    assert_ok http_get "$URL" --compressed
    assert_eq "$(http_body)" "plain words" "$1"
    assert_ok http_download "$URL" "$DIR/out" --compressed
    assert_eq "$(cat "$DIR/out")" "plain words" "$1, a download"
    assert_ok http_get "$URL" --compressed --body-to "$DIR/out"
    assert_eq "$(wc -c < "$DIR/out" | tr -d ' ')" "$n" "$1, a file that is gzip itself stays so"
}

#[test]
it_gives_a_compressed_answer_plain_whatever_its_name_and_type() {
    deps_has gzip || { skip "no gzip on this machine"; return 0; }
    _hb_each _hb_gzip_named
}

_hb_gzip() {
    local n text; _hb_packed $'plain words\n'
    local answer; answer="$(_hb_raw 'Content-Encoding: gzip\r\n' "$text" "$n" '200 OK')"
    srv_start "$PORT" "$DIR" "$answer" "$answer" "$answer"
    assert_ok http_get "$URL" --compressed
    assert_eq "$(http_body)" "plain words" "$1"
    assert_contains "$(srv_request "$DIR" 1)" "gzip" "$1 says it takes it"
    assert_ok http_get "$URL" --compressed --body-to "$DIR/out"
    assert_eq "$(cat "$DIR/out")" "plain words" "$1, to a file"
    assert_ok http_download "$URL" "$DIR/down" --compressed
    assert_eq "$(cat "$DIR/down")" "plain words" "$1, a download"
}

#[test]
it_gives_an_answer_that_came_compressed_plain() {
    deps_has gzip || { skip "no gzip on this machine"; return 0; }
    _hb_each _hb_gzip
}

#[test]
it_refuses_a_file_for_the_body_where_there_is_none_to_put_there() {
    http_ready 2>/dev/null || { skip "neither curl nor wget is on this machine"; return 0; }
    local d call rc; d="$(mktemp -d)"; printf x > "$d/up"
    for call in 'http_head http://127.0.0.1:1/' "http_download http://127.0.0.1:1/ $d/out" "http_upload http://127.0.0.1:1/ $d/up file"; do
        rc=0
        # shellcheck disable=SC2086
        $call --body-to "$d/x" 2>/dev/null || rc=$?
        assert_eq "$rc" "2" "$call"
    done
    rc=0; http_get http://127.0.0.1:1/ --body-to 2>/dev/null || rc=$?
    assert_eq "$rc" "2" "no file named"
    assert_eq "$(ls "$d")" "up"
    rm -rf "$d"
}
