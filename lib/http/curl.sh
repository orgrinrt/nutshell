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
# a body may begin as a header block does. The body goes to a file as well: curl
# told to retry on its own, by an option handed on, begins the file again for each
# try and writes a pipe on.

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

# One run of curl, and what it answered. The headers and what curl itself says go
# to files, apart from the body and from each other.
# Usage: _http_curl_answer <curl args...> -> _HTTP_LAST_STATUS, _HTTP_LAST_HEADERS and _HTTP_LAST_BODY, the reason in the last where it returns 1
#[pub(super)]
_http_curl_answer() {
    local apart output _http_text body heads said rc=0
    _HTTP_LAST_STATUS=""; _HTTP_LAST_HEADERS=""
    apart="$(mktemp -d "${TMPDIR:-/tmp}/nut-http.XXXXXX")" || {
        _HTTP_LAST_BODY="curl error: no temporary file"
        return 1
    }
    # -s with -S: no progress, and the errors all the same. The status code is what
    # is left for the output, after the body where a `-o -` handed on sends it there.
    # The file for the body comes last, so a `-o` handed on is the one curl takes.
    _http_body_begin
    output=$(_http_curl_run -sS -w '\n%{http_code}' -D "$apart/headers" "$@" -o "${_HTTP_BODY_AT:-$apart/body}" 2>"$apart/said") || rc=$?
    _http_text_of "$apart/body"; body="$_http_text"
    _http_text_of "$apart/headers"; heads="$_http_text"
    said="$(cat "$apart/said")"
    rm -rf "$apart"
    _HTTP_TRY_RC=$rc
    if [[ "$rc" -ne 0 ]]; then
        _HTTP_LAST_BODY="curl error: $said"
        return 1
    fi
    _HTTP_LAST_STATUS="${output##*$'\n'}"
    _HTTP_LAST_BODY="${output%$'\n'*}$body"
    _http_headers_last "$heads"
}

# One attempt. The options are in _HTTP_O_REST and _HTTP_X_ARGS, taken by
# `_http_prepare`, and the tool is _HTTP_CALL_BIN.
# Usage: _http_request_curl <method> <url> <data> -> _HTTP_LAST_STATUS, _HTTP_LAST_HEADERS and _HTTP_LAST_BODY
#[pub(super)]
_http_request_curl() {
    local method="${1:-GET}"
    local url="${2:-}"
    local data="${3:-}"

    local -a curl_args=(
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

    _http_curl_answer "${curl_args[@]}" || return 1
    # A HEAD has no body, and curl prints the headers in its place.
    [[ "$method" != HEAD ]] || _HTTP_LAST_BODY=""
    return 0
}
