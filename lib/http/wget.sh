#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/http/wget.sh - a request through wget, and what its stderr says
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Loaded by `lib/http.sh`, which is where a caller gets it from.
#
# Wget writes the response headers (`-S`) and its own messages (`-nv`) to
# stderr and the body to stdout. Read apart from the body, stderr gives the
# status and headers of the answer and, where there was none, whether the
# connection was ever made: its exit status 4 covers a name that did not
# resolve and a reset after the request was sent alike, and `http/retry.sh`
# must tell them apart to know whether a POST may be sent again.
#
# What it ends with is taken for the answer curl gives: an answer that came is
# one whatever its status, its body with it, and an answer that broke off, one
# redirect too many and one that is no HTTP are none.
#
# Its messages are read, so it is run to give them untranslated: `LANGUAGE=C` says
# that and leaves the characters of the locale alone, which it spells a url by.

[ -n "${_NUTSHELL_HTTP_WGET_SH:-}" ] && return 0
_NUTSHELL_HTTP_WGET_SH=1

use super::http::opts

# Usage: _http_wget_parse_err <stderr text> -> _HTTP_LAST_STATUS, _HTTP_LAST_HEADERS and _HTTP_TRY_NOSEND
# wget indents the block by two. The headers of the answer that was the last, one a
# line, as `_http_headers_last` gives them for curl. What is not a header is wget's
# own and is left in `_hw_said`.
#[pub(super)]
_http_wget_parse_err() {
    local line
    _hw_said=""
    _HTTP_LAST_HEADERS=""
    _HTTP_LAST_STATUS=""
    _HTTP_TRY_NOSEND=0
    while IFS= read -r line; do
        line="${line%$'\r'}"
        case "$line" in
            "  HTTP/"*)
                _HTTP_LAST_HEADERS="${line#  }"
                if [[ "$line" =~ HTTP/[0-9.]+" "([0-9]+) ]]; then
                    _HTTP_LAST_STATUS="${BASH_REMATCH[1]}"
                fi ;;
            "  "?*) _HTTP_LAST_HEADERS+="${_HTTP_LAST_HEADERS:+$'\n'}${line#  }" ; continue ;;
            # Messages of a connection that was never made, with no request sent.
            failed:*|*"unable to resolve host"*|*"Unable to establish SSL"*)
                _HTTP_TRY_NOSEND=1 ;;
        esac
        [[ "$line" == "  "* || -z "$line" ]] || _hw_said+="${_hw_said:+$'\n'}$line"
    done <<<"$1"
}

# Whether what wget ended with, and what `_http_wget_parse_err` read of it, is an
# answer. Its 8 is an answer that says an error, 6 one that asks for a password,
# and 8 is a chain of redirects longer than it may follow as well. To a HEAD with
# an answer of 500 or more it ends with 4, as where the connection failed.
# Usage: _http_wget_answered <method> <status> <redirects it may follow> -> returns 1 where there was no answer to take
#[pub(super)]
_http_wget_answered() {
    [[ -n "$_HTTP_LAST_STATUS" ]] || return 1
    case "$2" in
        0|6) return 0 ;;
        4) [[ "$1" == HEAD && "$_HTTP_LAST_STATUS" == 5* ]] ;;
        8) [[ "$3" == 0 || "$_hw_said" != *"redirections exceeded"* ]] ;;
        *) return 1 ;;
    esac
}

# One attempt, as `_http_request_curl` makes one.
# Usage: _http_request_wget <method> <url> <data> -> _HTTP_LAST_STATUS, _HTTP_LAST_HEADERS and _HTTP_LAST_BODY
#[pub(super)]
_http_request_wget() {
    local method="${1:-GET}"
    local url="${2:-}"
    local data="${3:-}"

    # One try: the retries are the module's, so the count means the same on
    # curl, which has none of its own, and wget, which has twenty.
    local -a wget_args=(
        -nv                             # Messages on one line each, for the retry test
        -S                              # Print headers
        --tries=1                       # Retrying is `_http_retrying`'s
        --method="$method"              # HTTP method
        --timeout="$HTTP_TIMEOUT"       # Timeout
        --user-agent="$HTTP_USER_AGENT" # User agent
    )

    # The body of a 404 as of a 200. wget reads none of a 401 whatever it is told,
    # and of a HEAD would wait for the one the headers speak of.
    [[ "$method" == HEAD ]] || wget_args+=(--content-on-error)

    # Follow redirects (wget follows by default, limit with max-redirect)
    local hops="$HTTP_MAX_REDIRECTS"
    [[ "$HTTP_FOLLOW_REDIRECTS" == "1" ]] || hops=0
    wget_args+=(--max-redirect="$hops")

    # Add data if provided
    if [[ -n "$data" ]]; then
        wget_args+=(--body-data="$data")
    fi

    # The options, then what the caller handed on, then the URL
    wget_args+=("${_HTTP_X_ARGS[@]}" "${_HTTP_O_REST[@]}" "$url")

    # The body goes to one file and stderr, the headers and wget's own messages,
    # to another, so a body is never read as either, and one wget fetched again by
    # an option handed on is one body and not two.
    local apart body _http_text _hw_said exit_code=0
    apart="$(mktemp -d "${TMPDIR:-/tmp}/nut-http.XXXXXX")" || {
        _HTTP_LAST_STATUS=""; _HTTP_LAST_HEADERS=""
        _HTTP_LAST_BODY="wget error: no temporary file"
        return 1
    }
    # What an `-O -` handed on sends to the output is the body as well.
    _http_body_begin
    LANGUAGE=C "$_HTTP_CALL_BIN" -O "${_HTTP_BODY_AT:-$apart/body}" "${wget_args[@]}" >"$apart/out" 2>"$apart/said" || exit_code=$?
    _HTTP_TRY_RC=$exit_code
    _http_text_of "$apart/out"; body="$_http_text"
    _http_text_of "$apart/body"; body+="$_http_text"
    _http_text_of "$apart/said"
    rm -rf "$apart"

    _http_wget_parse_err "$_http_text"
    _HTTP_LAST_BODY="$body"
    _http_wget_answered "$method" "$exit_code" "$hops" && return 0

    _HTTP_LAST_STATUS=""; _HTTP_LAST_HEADERS=""
    _HTTP_LAST_BODY="wget error: ${_hw_said:-the answer is not HTTP}"
    return 1
}
