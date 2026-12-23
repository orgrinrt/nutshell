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

[ -n "${_NUTSHELL_HTTP_WGET_SH:-}" ] && return 0
_NUTSHELL_HTTP_WGET_SH=1

# Usage: _http_wget_parse_err <stderr text> -> _HTTP_LAST_STATUS, _HTTP_LAST_HEADERS and _HTTP_TRY_NOSEND
# wget indents the block by two. The headers of the answer that was the last, one a
# line, as `_http_headers_last` gives them for curl.
#[pub(super)]
_http_wget_parse_err() {
    local line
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
            "  "?*) _HTTP_LAST_HEADERS+="${_HTTP_LAST_HEADERS:+$'\n'}${line#  }" ;;
            # Messages of a connection that was never made, with no request sent.
            failed:*|*"unable to resolve host"*|*"Unable to establish SSL"*)
                _HTTP_TRY_NOSEND=1 ;;
        esac
    done <<<"$1"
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
        -O -                            # Output to stdout
        -S                              # Print headers
        --tries=1                       # Retrying is `_http_retrying`'s
        --method="$method"              # HTTP method
        --timeout="$HTTP_TIMEOUT"       # Timeout
        --user-agent="$HTTP_USER_AGENT" # User agent
    )

    # Follow redirects (wget follows by default, limit with max-redirect)
    if [[ "$HTTP_FOLLOW_REDIRECTS" != "1" ]]; then
        wget_args+=(--max-redirect=0)
    else
        wget_args+=(--max-redirect="$HTTP_MAX_REDIRECTS")
    fi

    # Add data if provided
    if [[ -n "$data" ]]; then
        wget_args+=(--body-data="$data")
    fi

    # The options, then what the caller handed on, then the URL
    wget_args+=("${_HTTP_X_ARGS[@]}" "${_HTTP_O_REST[@]}" "$url")

    # Execute and capture output: stdout is the body, stderr the headers and
    # wget's own messages, kept apart so a body is never read as either.
    local body errf errtxt
    errf="$(mktemp "${TMPDIR:-/tmp}/nut-http.XXXXXX")" || {
        _HTTP_LAST_STATUS=""; _HTTP_LAST_HEADERS=""
        _HTTP_LAST_BODY="wget error: no temporary file"
        return 1
    }
    local exit_code=0
    body=$("$_HTTP_CALL_BIN" "${wget_args[@]}" 2>"$errf") || exit_code=$?
    _HTTP_TRY_RC=$exit_code
    errtxt="$(cat "$errf")"
    rm -f "$errf"

    _http_wget_parse_err "$errtxt"
    _HTTP_LAST_BODY="$body"

    if [[ $exit_code -ne 0 && -z "$_HTTP_LAST_STATUS" ]]; then
        _HTTP_LAST_BODY="wget error: $errtxt"
        return 1
    fi

    return 0
}
