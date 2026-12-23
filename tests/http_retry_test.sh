#!/usr/bin/env bash
# Tests for what http does with a failure that may pass on a second try.
#
# The server is `nc` on the loopback, answering a scripted sequence (see
# fixtures/http_server.sh), so each test says how many requests the client made
# and not only what it was finally told. Both tools are driven: curl as found,
# and wget by hiding curl, since the module must behave the same on either.
#
# Where `nc` or the second tool is absent a test skips and says why, because a
# test that returned early passed having asserted nothing.

use http deps test
source "${BASH_SOURCE[0]%/*}/fixtures/hide_tools.sh"
source "${BASH_SOURCE[0]%/*}/fixtures/http_server.sh"

HTTP_TIMEOUT=5

# The clock the tries are timed by, moved by the test and by nothing else, so a
# loaded machine counts the same tries. A wait takes no time: it is noted, moves
# the clock by what was asked, and holds the next try until the server for it
# listens. Every reading of the clock moves it by `_TRY_MS`, for tries that take
# time. The module's own two are kept under other names and tested last.
eval "$(declare -f _http_now_ms | sed '1s/^_http_now_ms/_real_now_ms/')"
eval "$(declare -f _http_backoff | sed '1s/^_http_backoff/_real_backoff/')"
_CLOCK=0 _TRY_MS=0 _WAITS="" _ON_WAIT=""
_http_now_ms() { _CLOCK=$(( _CLOCK + _TRY_MS )); _HTTP_NOW="$_CLOCK"; }
_http_backoff() {
    _CLOCK=$(( _CLOCK + $1 ))
    _WAITS+="${_WAITS:+ }$1"
    [[ -z "$_ON_WAIT" ]] || "$_ON_WAIT"
    srv_ready "$DIR"
}

# _want <curl|wget> -> 0 when the test can run with that tool, else skips it
_want() {
    srv_available || { skip "nc is not on this machine, so there is no loopback server"; return 1; }
    if [[ "$1" == "wget" ]]; then
        deps_has wget || { skip "wget is not on this machine"; return 1; }
        _hide_tools curl
        http_detect
        assert_eq "$(http_impl)" "wget" "curl was meant to be hidden"
    else
        deps_has curl || { skip "curl is not on this machine"; return 1; }
        assert_eq "$(http_impl)" "curl"
    fi
    return 0
}

# _begin <behaviour...> -> PORT and DIR set, the server up
_begin() {
    PORT="$(srv_port)"; DIR="$(mktemp -d)"
    _CLOCK=0 _TRY_MS=0 _WAITS="" _ON_WAIT=""
    srv_start "$PORT" "$DIR" "$@"
}

_end() { srv_stop; rm -rf "$DIR" "${OUT:-}"; }

#[test]
it_retries_a_503_on_a_get_until_the_200_arrives_on_curl() {
    _want curl || return 0
    _begin 503 503 "200:third time"
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_status)" "200"
    assert_eq "$(http_body)" "third time"
    assert_eq "$(srv_requests "$DIR")" "3"
    _end
}

#[test]
it_retries_a_503_on_a_get_until_the_200_arrives_on_wget() {
    _want wget || return 0
    _begin 503 503 "200:third time"
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_status)" "200"
    assert_eq "$(http_body)" "third time"
    assert_eq "$(srv_requests "$DIR")" "3"
    _end
}

#[test]
it_retries_a_503_on_a_download_until_the_200_arrives_on_curl() {
    _want curl || return 0
    _begin 503 503 "200:the payload"; OUT="$(mktemp)"
    assert_ok http_download "http://127.0.0.1:$PORT/f" "$OUT"
    assert_eq "$(cat "$OUT")" "the payload"
    assert_eq "$(srv_requests "$DIR")" "3"
    _end
}

#[test]
it_retries_a_503_on_a_download_until_the_200_arrives_on_wget() {
    _want wget || return 0
    _begin 503 503 "200:the payload"; OUT="$(mktemp)"
    assert_ok http_download "http://127.0.0.1:$PORT/f" "$OUT"
    assert_eq "$(cat "$OUT")" "the payload"
    assert_eq "$(srv_requests "$DIR")" "3"
    _end
}

#[test]
it_retries_each_of_429_502_and_504_on_curl() {
    _want curl || return 0
    local s
    for s in 429 502 504; do
        _begin "$s" "200:after $s"
        http_get "http://127.0.0.1:$PORT/x"
        assert_eq "$(http_body)" "after $s"
        assert_eq "$(srv_requests "$DIR")" "2" "status $s"
        _end
    done
}

#[test]
it_retries_each_of_429_502_and_504_on_wget() {
    _want wget || return 0
    local s
    for s in 429 502 504; do
        _begin "$s" "200:after $s"
        http_get "http://127.0.0.1:$PORT/x"
        assert_eq "$(http_body)" "after $s"
        assert_eq "$(srv_requests "$DIR")" "2" "status $s"
        _end
    done
}

#[test]
it_never_retries_a_404_on_curl() {
    _want curl || return 0
    _begin 404 "200:too late"; OUT="$(mktemp)"
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_status)" "404"
    assert_eq "$(srv_requests "$DIR")" "1"
    _end
    _begin 404 "200:too late"; OUT="$(mktemp)"
    assert_fails http_download "http://127.0.0.1:$PORT/x" "$OUT"
    assert_eq "$(srv_requests "$DIR")" "1"
    _end
}

#[test]
it_never_retries_a_404_on_wget() {
    _want wget || return 0
    _begin 404 "200:too late"; OUT="$(mktemp)"
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_status)" "404"
    assert_eq "$(srv_requests "$DIR")" "1"
    _end
    _begin 404 "200:too late"; OUT="$(mktemp)"
    assert_fails http_download "http://127.0.0.1:$PORT/x" "$OUT"
    assert_eq "$(srv_requests "$DIR")" "1"
    _end
}

#[test]
it_turns_retrying_off_with_zero_retries_on_curl() {
    _want curl || return 0
    _begin 503 "200:too late"; OUT="$(mktemp)"
    NUT_HTTP_RETRIES=0 http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_status)" "503"
    assert_eq "$(srv_requests "$DIR")" "1"
    _end
}

#[test]
it_turns_retrying_off_with_zero_retries_on_wget() {
    _want wget || return 0
    _begin 503 "200:too late"; OUT="$(mktemp)"
    NUT_HTTP_RETRIES=0 http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_status)" "503"
    assert_eq "$(srv_requests "$DIR")" "1"
    _end
}

#[test]
it_gives_up_after_the_configured_retries_and_keeps_the_last_answer() {
    _want curl || return 0
    _begin 503 503 503 503 503 503; OUT="$(mktemp)"
    NUT_HTTP_RETRIES=2 http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_status)" "503"
    assert_eq "$(srv_requests "$DIR")" "3" "one try and two retries"
    _end
    _begin 503 503 503 503 503 503; OUT="$(mktemp)"
    NUT_HTTP_RETRIES=1 assert_fails http_download "http://127.0.0.1:$PORT/x" "$OUT"
    assert_eq "$(srv_requests "$DIR")" "2" "one try and one retry"
    _end
}

#[test]
it_makes_three_retries_when_nothing_is_configured() {
    _want curl || return 0
    _begin 503 503 503 503 503 503; OUT="$(mktemp)"
    unset NUT_HTTP_RETRIES
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_status)" "503"
    assert_eq "$(srv_requests "$DIR")" "4"
    _end
}

#[test]
it_retries_a_connection_closed_without_an_answer_on_curl() {
    _want curl || return 0
    _begin reset "200:second try"
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_body)" "second try"
    assert_eq "$(srv_requests "$DIR")" "2"
    _end
}

#[test]
it_retries_a_connection_closed_without_an_answer_on_wget() {
    _want wget || return 0
    _begin reset "200:second try"; OUT="$(mktemp)"
    assert_ok http_download "http://127.0.0.1:$PORT/x" "$OUT"
    assert_eq "$(cat "$OUT")" "second try"
    assert_eq "$(srv_requests "$DIR")" "2"
    _end
}

# Short for the try the server says nothing to, and as long as any after it.
_patient() { HTTP_TIMEOUT=5; }

#[test]
it_retries_a_timeout_on_curl() {
    _want curl || return 0
    _begin hang "200:after the wait"; HTTP_TIMEOUT=1 _ON_WAIT=_patient
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_body)" "after the wait"
    _end
}

#[test]
it_retries_a_timeout_on_wget() {
    _want wget || return 0
    _begin hang "200:after the wait"; OUT="$(mktemp)"; HTTP_TIMEOUT=1 _ON_WAIT=_patient
    assert_ok http_download "http://127.0.0.1:$PORT/x" "$OUT"
    assert_eq "$(cat "$OUT")" "after the wait"
    _end
}

# -----------------------------------------------------------------------------
# A request that is not a GET, HEAD or DELETE is sent once unless the server
# said, or the connection showed, that it did nothing with it.

#[test]
it_sends_a_post_once_when_the_connection_is_closed_without_an_answer_on_curl() {
    _want curl || return 0
    _begin reset 200
    http_post "http://127.0.0.1:$PORT/pay" "charge=100"
    assert_eq "$(srv_requests "$DIR")" "1" "a POST that reached the server was sent again"
    _end
}

#[test]
it_sends_a_post_once_when_the_connection_is_closed_without_an_answer_on_wget() {
    _want wget || return 0
    _begin reset 200
    http_post "http://127.0.0.1:$PORT/pay" "charge=100"
    assert_eq "$(srv_requests "$DIR")" "1" "a POST that reached the server was sent again"
    _end
}

# The 200 behind the `hang` listens before a second try would start, so one that
# was made is one that is counted.
#[test]
it_sends_a_put_and_a_patch_once_after_a_timeout_on_curl() {
    _want curl || return 0
    _begin hang 200
    HTTP_TIMEOUT=1 http_put "http://127.0.0.1:$PORT/x" "v=1"
    assert_eq "$(srv_requests "$DIR")" "1" "PUT"
    _end
    _begin hang 200
    HTTP_TIMEOUT=1 http_patch "http://127.0.0.1:$PORT/x" "v=1"
    assert_eq "$(srv_requests "$DIR")" "1" "PATCH"
    _end
}

#[test]
it_sends_a_put_once_after_a_timeout_on_wget() {
    _want wget || return 0
    _begin hang 200
    HTTP_TIMEOUT=1 http_put "http://127.0.0.1:$PORT/x" "v=1"
    assert_eq "$(srv_requests "$DIR")" "1"
    _end
}

#[test]
it_retries_a_post_on_a_503_because_the_server_did_nothing_on_curl() {
    _want curl || return 0
    _begin 503 "200:done"
    http_post "http://127.0.0.1:$PORT/pay" "charge=100"
    assert_eq "$(http_body)" "done"
    assert_eq "$(srv_requests "$DIR")" "2"
    assert_contains "$(srv_request "$DIR" 2)" "charge=100" "the retry lost its body"
    _end
}

#[test]
it_retries_a_post_on_a_503_because_the_server_did_nothing_on_wget() {
    _want wget || return 0
    _begin 503 "200:done"
    http_post "http://127.0.0.1:$PORT/pay" "charge=100"
    assert_eq "$(http_body)" "done"
    assert_eq "$(srv_requests "$DIR")" "2"
    _end
}

#[test]
it_retries_a_post_on_a_429_on_curl() {
    _want curl || return 0
    _begin 429 "200:done"
    http_post "http://127.0.0.1:$PORT/pay" "charge=100"
    assert_eq "$(srv_requests "$DIR")" "2"
    _end
}

#[test]
it_sends_a_post_once_on_a_502_and_a_504_on_curl() {
    _want curl || return 0
    local s
    for s in 502 504; do
        _begin "$s" "200:done"
        http_post "http://127.0.0.1:$PORT/pay" "charge=100"
        assert_eq "$(srv_requests "$DIR")" "1" "status $s"
        _end
    done
}

#[test]
it_still_retries_a_delete_after_a_reset_on_curl() {
    _want curl || return 0
    _begin reset "200:done"
    http_delete "http://127.0.0.1:$PORT/x"
    assert_eq "$(srv_requests "$DIR")" "2"
    _end
}

# A server that is not there yet is a connection never made, so even a POST
# is tried again until it is. It comes up in the second wait.
_arrive() { [[ "$_WAITS" != *" "* ]] || [[ -n "$_SRV_PID" ]] || srv_start "$PORT" "$DIR" "200:arrived"; }

_refused_then_there() {
    PORT="$(srv_port)"; DIR="$(mktemp -d)"
    _CLOCK=0 _TRY_MS=0 _WAITS="" _ON_WAIT=_arrive
    _SRV_PORT="$PORT"; printf 'over' > "$DIR/up"
    http_post "http://127.0.0.1:$PORT/pay" "charge=100"
    assert_eq "$(http_body)" "arrived"
    assert_eq "$(srv_requests "$DIR")" "1"
    assert_eq "$_WAITS" "1000 2000" "two tries were refused"
    _end
}

#[test]
it_retries_a_post_while_the_connection_is_refused_on_curl() {
    _want curl || return 0
    _refused_then_there
}

#[test]
it_retries_a_post_while_the_connection_is_refused_on_wget() {
    _want wget || return 0
    _refused_then_there
}

# What `_http_transient` makes of a status, with the method fixed: the codes
# below are curl's own (5 6 7 35 never connected; 18 28 52 55 56 after the request
# may have been sent).
#[test]
it_tells_by_curl_status_whether_a_post_may_be_sent_again() {
    local rc
    _HTTP_CALL_IMPL=curl; _HTTP_LAST_STATUS=""; _HTTP_TRY_METHOD=POST
    for rc in 5 6 7 35; do
        _HTTP_TRY_RC=$rc
        assert_ok _http_transient
    done
    for rc in 18 28 52 55 56; do
        _HTTP_TRY_RC=$rc
        assert_refused assert_ok _http_transient
    done
}

#[test]
it_tells_by_curl_status_whether_a_get_may_be_sent_again() {
    local rc
    _HTTP_CALL_IMPL=curl; _HTTP_LAST_STATUS=""; _HTTP_TRY_METHOD=GET
    for rc in 5 6 7 18 28 35 52 55 56; do
        _HTTP_TRY_RC=$rc
        assert_ok _http_transient
    done
}

# -----------------------------------------------------------------------------
# Retry-After, the overall deadline and the cap on the count

# _waits_out <curl|wget> -> a 429 that asks for two seconds is given two, on a
# get and on a download, and one the delay already covers changes nothing
_waits_out() {
    _begin after:2:429 "200:done"
    http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_body)" "done"
    assert_eq "$_WAITS" "2000"
    _end
    _begin after:2:429 "200:the payload"; OUT="$(mktemp)"
    http_download "http://127.0.0.1:$PORT/f" "$OUT"
    assert_eq "$(cat "$OUT")" "the payload"
    assert_eq "$_WAITS" "2000" "a download"
    _end
    _begin after:2:429 "200:done"
    NUT_HTTP_RETRY_DELAY=3 http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_body)" "done"
    assert_eq "$_WAITS" "3000" "a delay longer than was asked for"
    _end
}

#[test]
it_waits_for_a_429s_retry_after_on_curl() {
    _want curl || return 0
    _waits_out
}

#[test]
it_waits_for_a_429s_retry_after_on_wget() {
    _want wget || return 0
    _waits_out
}

#[test]
it_does_not_wait_for_a_retry_after_that_passes_the_deadline() {
    _want curl || return 0
    _begin after:100:429 "200:too late"
    NUT_HTTP_DEADLINE=3 http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$(http_status)" "429"
    assert_eq "$(srv_requests "$DIR")" "1"
    assert_eq "$_WAITS" "" "nothing was waited for"
    _end
}

# _stops_at_the_deadline -> tries begin at 0, 1, 3 and 7 seconds where a try takes
# none, and the fourth is past 4; where each takes 0.6 the third would begin at
# 4.2, so two are made, and with a second more of deadline three
_stops_at_the_deadline() {
    local row cost deadline want waits
    for row in "0 4 3 1000 2000" "600 4 2 1000" "600 5 3 1000 2000" "0 1 1" "0 0 1"; do
        read -r cost deadline want waits <<<"$row"
        _begin 503 503 503 503 503 503; _TRY_MS="$cost"
        NUT_HTTP_RETRIES=10 NUT_HTTP_DEADLINE="$deadline" http_get "http://127.0.0.1:$PORT/x"
        assert_eq "$(http_status)" "503"
        assert_eq "$(srv_requests "$DIR")" "$want" "a try takes $cost ms, the deadline is $deadline s"
        assert_eq "$_WAITS" "$waits" "a try takes $cost ms, the deadline is $deadline s"
        _end
    done
}

#[test]
it_starts_no_attempt_after_the_deadline_on_curl() {
    _want curl || return 0
    _stops_at_the_deadline
}

#[test]
it_starts_no_attempt_after_the_deadline_on_wget() {
    _want wget || return 0
    _stops_at_the_deadline
}

#[test]
it_doubles_the_wait_up_to_thirty_seconds() {
    _want curl || return 0
    _begin 503 503 503 503 503 503 503 503
    NUT_HTTP_RETRIES=7 http_get "http://127.0.0.1:$PORT/x"
    assert_eq "$_WAITS" "1000 2000 4000 8000 16000 30000 30000"
    _end
}

#[test]
it_waits_at_least_what_it_is_told_by_the_clock_it_reads() {
    # The module's own wait and clock, which every test above has replaced. Never
    # less is all a busy machine can be held to.
    local t0
    _real_now_ms; t0="$_HTTP_NOW"
    _real_backoff 250
    _real_now_ms
    assert_ok test "$(( _HTTP_NOW - t0 ))" -ge 250
}

#[test]
it_caps_the_retries_at_ten() {
    local v
    for v in 11 1000 99999999999999999999; do
        NUT_HTTP_RETRIES="$v" _http_retry_config
        assert_eq "$_HTTP_RETRY_MAX" "10" "NUT_HTTP_RETRIES=$v"
    done
    NUT_HTTP_RETRIES=10 _http_retry_config
    assert_eq "$_HTTP_RETRY_MAX" "10"
    NUT_HTTP_RETRIES=4 _http_retry_config
    assert_eq "$_HTTP_RETRY_MAX" "4"
}

#[test]
it_reads_the_deadline_in_seconds_with_two_minutes_where_unset() {
    unset NUT_HTTP_DEADLINE
    _http_retry_config
    assert_eq "$_HTTP_RETRY_DEADLINE_MS" "120000"
    NUT_HTTP_DEADLINE=7 _http_retry_config
    assert_eq "$_HTTP_RETRY_DEADLINE_MS" "7000"
    NUT_HTTP_DEADLINE=soon _http_retry_config
    assert_eq "$_HTTP_RETRY_DEADLINE_MS" "120000" "a value that is no number is taken as unset"
}
