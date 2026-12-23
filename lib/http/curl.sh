#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/http/curl.sh - a request through curl
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Loaded by `lib/http.sh`, which is where a caller gets it from.
#
# curl writes the headers of every answer on the way to the last one: a proxy's
# to a CONNECT, a redirect's, an interim one. They go to a file of their own,
# since in one stream with the body nothing says where the last of them ends, and
# a body may begin as a header block does.

[ -n "${_NUTSHELL_HTTP_CURL_SH:-}" ] && return 0
_NUTSHELL_HTTP_CURL_SH=1

use super::http::opts

# Usage: _http_headers_last <header blocks> -> _HTTP_LAST_HEADERS, the last of them, one header a line
#[pub(super)]
_http_headers_last() {
    local line
    _HTTP_LAST_HEADERS=""
    while IFS= read -r line; do
        line="${line%$'\r'}"
        case "$line" in
            HTTP/*) _HTTP_LAST_HEADERS="$line" ;;
            ?*)     _HTTP_LAST_HEADERS+="${_HTTP_LAST_HEADERS:+$'\n'}$line" ;;
        esac
    done <<< "$1"
}

# One attempt. The options are in _HTTP_O_REST and _HTTP_X_ARGS, taken by
# `_http_prepare`, and the tool is _HTTP_CALL_BIN.
# Usage: _http_request_curl <method> <url> <data> -> _HTTP_LAST_STATUS, _HTTP_LAST_HEADERS and _HTTP_LAST_BODY
#[pub(super)]
_http_request_curl() {
    local method="${1:-GET}"
    local url="${2:-}"
    local data="${3:-}"

    # What curl says goes apart as well, so that nothing of it is in the body.
    local apart
    apart="$(mktemp -d "${TMPDIR:-/tmp}/nut-http.XXXXXX")" || {
        _HTTP_LAST_STATUS=""; _HTTP_LAST_HEADERS=""
        _HTTP_LAST_BODY="curl error: no temporary file"
        return 1
    }

    local -a curl_args=(
        -s                              # Silent
        -S                              # Show errors
        -w '\n%{http_code}'             # Append status code
        -D "$apart/headers"             # Headers, apart from the body
        -X "$method"                    # HTTP method
        --max-time "$HTTP_TIMEOUT"      # Timeout
        -A "$HTTP_USER_AGENT"           # User agent
    )

    # Follow redirects
    if [[ "$HTTP_FOLLOW_REDIRECTS" == "1" ]]; then
        curl_args+=(-L --max-redirs "$HTTP_MAX_REDIRECTS")
    fi

    # Add data if provided
    if [[ -n "$data" ]]; then
        curl_args+=(-d "$data")
    fi

    # The options, then what the caller handed on, then the URL
    curl_args+=("${_HTTP_X_ARGS[@]}" "${_HTTP_O_REST[@]}" "$url")

    # Execute and capture output
    local output heads="" said exit_code=0
    output=$(_http_curl_run "${curl_args[@]}" 2>"$apart/said") || exit_code=$?
    [[ ! -e "$apart/headers" ]] || heads="$(cat "$apart/headers")"
    said="$(cat "$apart/said")"
    rm -rf "$apart"
    _HTTP_TRY_RC=$exit_code
    _HTTP_LAST_STATUS=""

    if [[ $exit_code -ne 0 ]]; then
        _HTTP_LAST_HEADERS=""
        _HTTP_LAST_BODY="curl error: $said"
        return 1
    fi

    # The body, then the status code on a line of its own
    _HTTP_LAST_STATUS="${output##*$'\n'}"
    output="${output%$'\n'*}"

    _http_headers_last "$heads"
    # A HEAD has no body, and curl prints the headers in its place.
    [[ "$method" == HEAD ]] && output=""
    _HTTP_LAST_BODY="$output"
    return 0
}
