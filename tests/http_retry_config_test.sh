#!/usr/bin/env bash
# Tests for the settings a retry is made by, and for the clock and the wait that
# http_retry_test.sh puts its own in the place of. No server and no time in them:
# the readings the clock is made from are set, and `sleep` says what it was asked.

use http test

#[test]
it_reads_a_delay_in_seconds_and_parts_of_one() {
    local row d want
    for row in "0.2 200" "1.5 1500" ".25 250" "2. 2000" "2 2000" "0 0" "08.09 8090" "1.2349 1234" \
               "999999 999999000" "1000000 1000" "1.2.3 1000" ". 1000" "1s 1000" "-1 1000"; do
        read -r d want <<<"$row"
        NUT_HTTP_RETRY_DELAY="$d" _http_retry_config
        assert_eq "$_HTTP_RETRY_MS" "$want" "NUT_HTTP_RETRY_DELAY=$d"
    done
    unset NUT_HTTP_RETRY_DELAY
    _http_retry_config
    assert_eq "$_HTTP_RETRY_MS" "1000" "unset"
}

# Unset, both lose what bash makes of them and are variables like any other.
#[test]
it_reads_the_clock_in_milliseconds() {
    unset EPOCHREALTIME SECONDS
    local EPOCHREALTIME SECONDS=7
    for EPOCHREALTIME in 1700000000.123456 1700000000,123456; do
        _http_now_ms
        assert_eq "$_HTTP_NOW" "1700000000123" "EPOCHREALTIME=$EPOCHREALTIME"
    done
    EPOCHREALTIME=""
    _http_now_ms
    assert_eq "$_HTTP_NOW" "7000" "a bash without EPOCHREALTIME"
}

#[test]
it_reads_the_clock_bash_has() {
    [[ -n "${EPOCHREALTIME:-}" ]] || { skip "this bash has no EPOCHREALTIME"; return 0; }
    local before after
    before="$(date +%s)"; _http_now_ms; after="$(date +%s)"
    assert_ok test "$_HTTP_NOW" -ge "$(( before * 1000 ))"
    assert_ok test "$_HTTP_NOW" -lt "$(( (after + 1) * 1000 ))"
}

#[test]
it_sleeps_for_what_it_is_told() {
    local row ms want ASKED
    sleep() { ASKED+="$1 "; }
    for row in "250 0.250" "5 0.005" "1050 1.050" "2000 2.000" "30000 30.000"; do
        read -r ms want <<<"$row"
        ASKED=""; _http_backoff "$ms"
        assert_eq "$ASKED" "$want " "$ms ms"
    done
}

#[test]
it_sleeps_whole_seconds_and_no_less_where_sleep_takes_no_fraction() {
    local row ms want ASKED
    sleep() { [[ "$1" != *.* ]] || return 1; ASKED+="$1 "; }
    for row in "250 1" "1000 1" "1001 2" "30000 30"; do
        read -r ms want <<<"$row"
        ASKED=""; _http_backoff "$ms"
        assert_eq "$ASKED" "$want " "$ms ms"
    done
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
