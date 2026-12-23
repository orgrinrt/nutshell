#!/usr/bin/env bash
# What a call keeps of an answer: the body, the status and the headers of the one
# that was the last, and nothing of those on the way to it.
#
# A redirect, a proxy asked for a tunnel and an interim answer each send a header
# block before the one that counts. curl prints them all, and what came after the
# first blank line was taken for the body, the rest of the blocks with it. wget
# gave the headers of all of them. Every server here is on the loopback.

use http deps test
source "${BASH_SOURCE[0]%/*}/fixtures/hide_tools.sh"
source "${BASH_SOURCE[0]%/*}/fixtures/http_server.sh"

HTTP_TIMEOUT=5
export NUT_HTTP_RETRIES=0
# A proxy of the machine's is not asked for the loopback.
export no_proxy=127.0.0.1 NO_PROXY=127.0.0.1

# _ha_each <function> -> the function run once under curl and once under wget,
# with what the machine lacks left out; a skip where it has neither
_ha_each() {
    local tool ran=0
    srv_available || { skip "nc is not on this machine, so there is no loopback server"; return 0; }
    for tool in curl wget; do
        deps_has "$tool" || continue
        ran=1
        (
            [[ "$tool" == curl ]] || { _hide_tools curl; http_detect; }
            assert_eq "$(http_impl)" "$tool"
            "$1" "$tool"
        )
    done
    [[ "$ran" == 1 ]] || skip "neither curl nor wget is on this machine"
}

# _ha_begin <behaviour...> -> a server of them on `$PORT`, `_ha_end` takes it away
_ha_begin() {
    DIR="$(mktemp -d)"
    PORT="$(srv_port)"
    srv_start "$PORT" "$DIR" "$@"
}
_ha_end() { srv_stop; rm -rf "$DIR"; }

# _ha_moved <location> -> a redirect there, as a behaviour
_ha_moved() { printf '%s' 'raw:HTTP/1.1 302 Found\r\nLocation: '"$1"'\r\nX-Which: first\r\nX-First: yes\r\nContent-Length: 4\r\nConnection: close\r\n\r\ngone'; }
_HA_LAST='raw:HTTP/1.1 200 OK\r\nX-Which: last\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: 9\r\nConnection: close\r\n\r\none\n\ntwo\n'

# _ha_begin_moved -> a redirect on `$PORT` to a server of the last answer. One of its
# own, since a port answers one connection at a time.
_ha_begin_moved() {
    _ha_begin "$_HA_LAST"
    _HA_PID="$_SRV_PID" _HA_PORT="$PORT" _HA_DIR="$DIR"
    _ha_begin "$(_ha_moved "http://127.0.0.1:$PORT/next")"
}
_ha_end_moved() {
    _ha_end
    _SRV_PID="$_HA_PID" _SRV_PORT="$_HA_PORT" DIR="$_HA_DIR"
    _ha_end
}

_ha_redirect() {
    _ha_begin_moved
    assert_ok http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_body)" $'one\n\ntwo' "$1, the body"
    assert_eq "$(http_status)" "200" "$1, the status"
    assert_eq "$(http_header x-which)" "last" "$1, a header of the last"
    assert_eq "$(http_header Content-Type)" "text/plain; charset=utf-8" "$1, no line end on it"
    assert_eq "$(http_header X-First)$(http_header Location)" "" "$1, none of the first"
    assert_eq "$(http_headers | head -1)" "HTTP/1.1 200 OK" "$1, the status line"
    assert_eq "$(http_headers | grep -c .)" "5" "$1, one block"
    _ha_end_moved
}

#[test]
it_keeps_the_last_answer_alone_after_a_redirect() { _ha_each _ha_redirect; }

_ha_not_followed() {
    _ha_begin "$(_ha_moved /next)"
    HTTP_FOLLOW_REDIRECTS=0 http_get "http://127.0.0.1:$PORT/x"
    assert_ok http_redirect
    assert_eq "$(http_header Location)" "/next" "$1"
    _ha_end
}

#[test]
it_keeps_a_redirect_that_is_not_followed() { _ha_each _ha_not_followed; }

_ha_like_headers() {
    _ha_begin 'raw:HTTP/1.1 200 OK\r\nContent-Length: 50\r\nConnection: close\r\n\r\nHTTP/1.1 404 Not Found\r\nX-Which: body\r\n\r\nthe rest.'
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_body)" $'HTTP/1.1 404 Not Found\r\nX-Which: body\r\n\r\nthe rest.' "$1, the body"
    assert_eq "$(http_status)$(http_header X-Which)" "200" "$1, nothing of it is a header"
    _ha_end
}

#[test]
it_keeps_a_body_that_reads_as_a_header_block() { _ha_each _ha_like_headers; }

_ha_head() {
    _ha_begin 'raw:HTTP/1.1 200 OK\r\nContent-Length: 9\r\nX-Which: head\r\nConnection: close\r\n\r\n'
    http_head "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_body)" "" "$1, no body"
    assert_eq "$(http_header X-Which)" "head" "$1"
    _ha_end
}

#[test]
it_gives_no_body_for_a_head() { _ha_each _ha_head; }

_ha_download() {
    _ha_begin_moved
    assert_ok http_download "http://127.0.0.1:$PORT/x" "$DIR/out"
    assert_eq "$(cat "$DIR/out")" $'one\n\ntwo' "$1, the file"
    assert_eq "$(http_status) $(http_header X-Which)$(http_header X-First)" "200 last" "$1, the headers"
    _ha_end_moved
}

#[test]
it_keeps_the_headers_of_the_last_answer_of_a_download() { _ha_each _ha_download; }

# _ha_want_curl -> 0 where the test can run, else it is skipped
_ha_want_curl() {
    srv_available || { skip "nc is not on this machine, so there is no loopback server"; return 1; }
    deps_has curl || { skip "curl is not on this machine"; return 1; }
}

#[test]
it_keeps_nothing_of_a_proxy_that_was_asked_for_a_tunnel() {
    # What an https url through a proxy does, over a tunnel to a plain one: the
    # host is a name that resolves nowhere, and only the proxy is asked.
    _ha_want_curl || return 0
    _ha_begin "tunnel:$_HA_LAST"
    no_proxy="" NO_PROXY="" http_get "http://answer.invalid/x" --proxytunnel --proxy "http://127.0.0.1:$PORT"
    assert_eq "$(http_body)" $'one\n\ntwo' "the body"
    assert_eq "$(http_status) $(http_header X-Which)" "200 last"
    assert_contains "$(srv_request "$DIR" 1)" "CONNECT answer.invalid:80"
    _ha_end
}

#[test]
it_keeps_nothing_of_an_interim_answer() {
    _ha_want_curl || return 0
    _ha_begin "raw:HTTP/1.1 103 Early Hints\r\nX-First: yes\r\n\r\n${_HA_LAST#raw:}"
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_body)" $'one\n\ntwo'
    assert_eq "$(http_status) $(http_header X-Which)$(http_header X-First)" "200 last"
    _ha_end
}

#[test]
it_says_that_it_has_nowhere_to_put_the_headers() {
    _ha_want_curl || return 0
    local rc=0
    ( TMPDIR=/nonexistent/dir; http_get "http://127.0.0.1:1/x"; rc=$?; printf '%s ' "$rc"; http_body ) > "$TMPDIR/said" 2>/dev/null
    assert_eq "$(cat "$TMPDIR/said")" "1 curl error: no temporary file"
    rm -f "$TMPDIR/said"
}

_ha_errexit() {
    # Under `set -e` the failed command ended the shell with its files still there,
    # and what they hold is a server's headers.
    local d; d="$(mktemp -d)"
    _ha_begin 404:none
    ( set -e; TMPDIR="$d"; http_get "http://127.0.0.1:$PORT/x"; http_get "http://127.0.0.1:1/" ) >/dev/null 2>&1
    assert_empty "$(ls -A "$d")" "$1, left behind"
    rm -rf "$d"
    _ha_end
}

#[test]
it_leaves_no_file_behind_a_call_that_ends_the_shell() { _ha_each _ha_errexit; }

_ha_download_body() {
    _ha_begin 200:before 404:none
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_body)" "before" "$1"
    srv_ready "$DIR" 1
    assert_fails http_download "http://127.0.0.1:$PORT/x" "$DIR/out"
    assert_eq "$(http_status)|$(http_body)" "404|" "$1, not the body of the call before"
    _ha_end
}

#[test]
it_keeps_no_body_of_an_earlier_call_after_a_download() { _ha_each _ha_download_body; }

#[test]
it_keeps_what_curl_says_out_of_the_body() {
    _ha_want_curl || return 0
    _ha_begin 200:fine
    http_get "http://127.0.0.1:$PORT/x" --verbose
    assert_eq "$(http_status)|$(http_body)" "200|fine"
    _ha_end
    http_get "http://127.0.0.1:1/"
    assert_contains "$(http_body)" "curl error: curl: (7)"
}

_ha_refused() {
    _ha_begin 200:before
    http_get "http://127.0.0.1:$PORT/x"
    assert_fails http_download "" "$DIR/out"
    assert_eq "$(http_status)|$(http_body)" "|URL required" "$1, no url"
    assert_fails http_download "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_status)|$(http_body)" "|Output path required" "$1, nowhere to put it"
    _ha_end
}

#[test]
it_says_why_a_download_was_not_made() { _ha_each _ha_refused; }

#[test]
it_keeps_an_uploads_answer_and_fails_where_there_is_none() {
    _ha_want_curl || return 0
    _ha_begin "$_HA_LAST"
    printf 'sent\n' > "$DIR/f"
    assert_ok http_upload "http://127.0.0.1:$PORT/x" "$DIR/f"
    assert_eq "$(http_status) $(http_header X-Which) $(http_body)" $'200 last one\n\ntwo'
    assert_contains "$(srv_request "$DIR" 1)" "sent"
    assert_fails http_upload "http://127.0.0.1:1/x" "$DIR/f"
    assert_eq "$(http_status)" ""
    assert_contains "$(http_body)" "curl error: curl: (7)"
    _ha_end
}
