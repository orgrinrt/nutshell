#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/http/download.sh - one try at a file, and where it is kept till whole
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Loaded by `lib/http.sh`, which is where a caller gets `http_download` from.

[ -n "${_NUTSHELL_HTTP_DOWNLOAD_SH:-}" ] && return 0
_NUTSHELL_HTTP_DOWNLOAD_SH=1

use fs super::http::opts super::http::curl super::http::wget super::http::retry

# One attempt at a download. Leaves the status and headers of an answer that says
# an error, so an error page is told from a network failure and a Retry-After
# is read, and none of one that broke off; and no body, not that of the call
# before it either. The module's options only: `http_download` refuses the rest.
# Usage: _http_download_once <url> <file> -> returns 1 where it was not fetched whole
_http_download_once() {
    local url="$1" output="$2" rc=0 raw _hw_said
    _HTTP_LAST_STATUS=""
    _HTTP_LAST_BODY=""
    _HTTP_LAST_HEADERS=""
    if [[ "$_HTTP_CALL_IMPL" == "curl" ]]; then
        raw="$(_http_curl_run -fsS -L --max-redirs "$HTTP_MAX_REDIRECTS" -D - -o "$output" -w '%{http_code}' \
            --max-time "$HTTP_TIMEOUT" \
            -A "$HTTP_USER_AGENT" \
            "${_HTTP_X_ARGS[@]}" \
            "$url")" || rc=$?
        _http_headers_last "${raw%???}"
        raw="${raw: -3}"
        [[ "$raw" =~ ^[1-5][0-9][0-9]$ ]] && _HTTP_LAST_STATUS="$raw"
    else
        raw="$(LANGUAGE=C "$_HTTP_CALL_BIN" -nv -S -O "$output" --tries=1 --max-redirect="$HTTP_MAX_REDIRECTS" \
            --timeout="$HTTP_TIMEOUT" \
            --user-agent="$HTTP_USER_AGENT" \
            "${_HTTP_X_ARGS[@]}" \
            "$url" 2>&1 >/dev/null)" || rc=$?
        _http_wget_parse_err "$raw"
        [[ "$rc" -ne 0 ]] || _http_wget_unpack "$output" || rc=1
    fi
    _HTTP_TRY_RC=$rc
    # Asked for only where it is newer, and it is not: an answer, with no file.
    [[ "$rc" -ne 0 && "$_HTTP_LAST_STATUS" != 304 ]] || return 0
    [[ "$_HTTP_LAST_STATUS" == [45]* ]] || { _HTTP_LAST_STATUS=""; _HTTP_LAST_HEADERS=""; }
    return 1
}

# The file a download is written to until it is whole, into `_hd_at`: beside the one
# it is for, with its mode, so a download that fails leaves what was there. For a
# pipe, a device and what the caller has open, which take each byte once, and for a
# file in a directory where no other can be made, it is a temporary one, copied out
# by `_http_download_put`. One that may not be written is refused, though the one
# beside it could take its place. A signal that ends the shell in the middle of a
# download leaves the one it was written to.
# Usage: _http_download_draft <file> -> returns 1 where it cannot be written, with no status, no headers and the reason as the body
_http_download_draft() {
    _hd_at="" _fsd="" _fsl="" _fsw=""
    case "$1" in
        /dev/null) _hd_at="$1"; return 0 ;;
        # A name there that is no number is no descriptor, and `>&` would make a file of it.
        /dev/fd/|/proc/self/fd/|/dev/fd/*[!0-9]*|/proc/self/fd/*[!0-9]*) _http_download_refused "$1"; return 1 ;;
        /dev/stdout|/dev/stderr|/dev/fd/*|/proc/self/fd/*) ;;
        *)  if [[ -f "$1" ]]; then
                [[ -w "$1" ]] || { _http_download_refused "$1"; return 1; }
                fs_draft "$1" 2>/dev/null || _fsd=""
            elif [[ ! -e "$1" ]]; then
                fs_follow "$1" && _fsd="${_fsl}.$$.${RANDOM}" \
                    && ( set -C; : > "$_fsd" ) 2>/dev/null || { _http_download_refused "$1"; return 1; }
            elif [[ -d "$1" || ! -w "$1" ]]; then
                _http_download_refused "$1"; return 1
            fi ;;
    esac
    _hd_at="$_fsd"
    [[ -n "$_hd_at" ]] || _hd_at="$(mktemp "${TMPDIR:-/tmp}/nut-http.XXXXXX")" \
        || { _http_download_refused "$1"; return 1; }
}

# _http_download_refused <file> -> what a call leaves where its file cannot be written
_http_download_refused() {
    _HTTP_LAST_STATUS=""; _HTTP_LAST_HEADERS=""; _HTTP_LAST_BODY="Cannot write: $1"
}

# What was written to `_hd_at` put where it is for.
# Usage: _http_download_put <file> -> returns 1 where it cannot be written
_http_download_put() {
    local rc=0
    [[ "$_hd_at" != /dev/null ]] || return 0
    if [[ -n "$_fsd" ]]; then
        fs_draft_put || rc=1
    else
        # What the caller has open is written where it stands: opened again by its
        # name, a file there would be written from its start.
        case "$1" in
            /dev/stdout) cat "$_hd_at" || rc=1 ;;
            /dev/stderr) cat "$_hd_at" >&2 || rc=1 ;;
            /dev/fd/*|/proc/self/fd/*) cat "$_hd_at" >&"${1##*/}" || rc=1 ;;
            *) cat "$_hd_at" > "$1" || rc=1 ;;
        esac
        rm -f "$_hd_at"
    fi
    [[ "$rc" -eq 0 ]] || { _http_download_refused "$1"; return 1; }
}

# _http_download_drop -> what was written to `_hd_at` taken away
_http_download_drop() { [[ "$_hd_at" == /dev/null ]] || rm -f "$_hd_at"; }

# A request whose body goes to a file, `--body-to`: written beside it, and put there
# where there was an answer, whatever its status.
# Usage: _http_to_file <file> <command...> -> the command's status, or 1 where the file cannot be written
#[pub(super)]
_http_to_file() {
    local _hd_at _fsd _fsl _fsw _fso to="$1" rc=0; shift
    _http_download_draft "$to" || return 1
    _HTTP_BODY_AT="$_hd_at"
    "$@" || rc=$?
    _HTTP_BODY_AT=""
    [[ "$rc" -eq 0 ]] || { _http_download_drop; return "$rc"; }
    _http_download_put "$to"
}

# A url to a file, tried again as `http/retry.sh` says. The options are taken and
# the tool is picked by then.
# Usage: _http_download_to <url> <file> -> returns 1 where the file is not written, and is as it was
#[pub(super)]
_http_download_to() {
    local _hd_at _fsd _fsl _fsw _fso
    _http_download_draft "$2" || return 1
    _http_retrying _http_download_once "$1" "$_hd_at" || { _http_download_drop; return 1; }
    [[ "$_HTTP_LAST_STATUS" != 304 ]] || { _http_download_drop; return 0; }
    _http_download_put "$2"
}
