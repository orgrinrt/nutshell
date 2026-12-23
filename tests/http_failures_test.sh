#!/usr/bin/env bash
# One answer for one failure, whichever tool the machine has.
#
# wget gave 0 for a body cut short and for a redirect too many, where curl gave 1,
# left out the body of a 404 and emptied the file a failed download was for. Each
# row is one call against a server that fails it one way, and what the caller is
# told, written here and the same for curl and wget: the status returned, the
# status of the answer, how many headers it had, how often it was asked for, what
# the file a download is for holds after, and the body, `!` for a tool's reason.

use http deps test
source "${BASH_SOURCE[0]%/*}/fixtures/hide_tools.sh"
source "${BASH_SOURCE[0]%/*}/fixtures/http_server.sh"

HTTP_TIMEOUT=1
export NUT_HTTP_RETRIES=1 NUT_HTTP_RETRY_DELAY=0.01
unset NUT_HTTP_DEADLINE

_HF_SHORT='HTTP/1.1 200 OK\r\nContent-Length: 50\r\nConnection: close\r\n\r\nshort'
_HF_NEXT='raw:HTTP/1.1 302 Found\r\nLocation: /y\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'

# call | what the server does, `none` where nothing listens | what the caller is told
_HF_ROWS='
get|none|1 - 0 0 old !
get|reset reset|1 - 0 2 old !
get|cut:SHORT cut:SHORT|1 - 0 2 old !
get|raw:SHORT raw:SHORT|1 - 0 2 old !
get|cut:SHORT 200:whole|0 200 3 2 old whole
get|404:gone|0 404 3 1 old gone
get|500:oops|0 500 3 1 old oops
get|503:a 503:b|0 503 3 2 old b
get|NEXT NEXT|1 - 0 2 old !
post|none|1 - 0 0 old !
post|reset|1 - 0 1 old !
post|cut:SHORT|1 - 0 1 old !
post|404:gone|0 404 3 1 old gone
post|raw:junk\r\n\r\n|1 - 0 1 old !
head|none|1 - 0 0 old !
head|reset reset|1 - 0 2 old !
head|500:oops|0 500 3 1 old -
head|cut:SHORT|0 200 3 1 old -
head|raw:junk\r\n\r\n|1 - 0 1 old !
head|NEXT NEXT|1 - 0 2 old !
down|none|1 - 0 0 old -
down|reset reset|1 - 0 2 old -
down|cut:SHORT cut:SHORT|1 - 0 2 old -
down|cut:SHORT 200:whole|0 200 3 2 whole -
down|404:gone|1 404 3 1 old -
down|401:who|1 401 3 1 old -
down|503:a 503:b|1 503 3 2 old -
down|NEXT NEXT|1 - 0 2 old -
new|404:gone|1 404 3 1 none -
new|cut:SHORT cut:SHORT|1 - 0 2 none -
new|200:whole|0 200 3 1 whole -
'

# _hf_told <call> <behaviours> -> what the caller is told, as a row has it
_hf_told() {
    local call="$1" rc=0 dir port url body file b
    local -a does=()
    for b in $2; do
        b="${b/SHORT/$_HF_SHORT}"
        [[ "$b" != NEXT ]] || b="$_HF_NEXT"
        does+=("$b")
    done
    dir="$(mktemp -d)"; port="$(srv_port)"; url="http://127.0.0.1:$port/x"
    [[ "$2" == none ]] || srv_start "$port" "$dir" "${does[@]}"
    printf 'old' > "$dir/out"
    [[ "$call" != new ]] || rm "$dir/out"
    case "$call" in
        get) http_get "$url" ;;
        post) http_post "$url" data ;;
        head) http_head "$url" ;;
        down|new) http_download "$url" "$dir/out" ;;
    esac || rc=$?
    body="$(http_body)"
    [[ "$body" != "$(http_impl) error: "?* ]] || body='!'
    file=none; [[ ! -e "$dir/out" ]] || file="$(cat "$dir/out")"
    # Nothing of a download that failed is left beside it either.
    [[ -z "$(find "$dir" -name 'out.*')" ]] || file+="+draft"
    printf '%s %s %s %s %s %s' "$rc" "$(http_status | sed 's/^$/-/')" "$(http_headers | grep -c .)" \
        "$(srv_requests "$dir")" "$file" "${body:--}"
    [[ "$2" == none ]] || srv_stop
    rm -rf "$dir"
}

# _hf_table <tool> <the other> -> every row as written under that tool
_hf_table() {
    local call does want got report="" HTTP_MAX_REDIRECTS=1
    srv_available || { skip "no nc on this machine"; return 0; }
    deps_has "$1" || { skip "no $1 on this machine"; return 0; }
    _hide_tools "$2"; http_detect
    assert_eq "$(http_impl)" "$1"
    while IFS='|' read -r call does want; do
        [[ -n "$call" ]] || continue
        got="$(_hf_told "$call" "$does")"
        [[ "$got" == "$want" ]] || report+="$call, $does: expected [$want], got [$got]"$'\n'
    done <<< "$_HF_ROWS"
    assert_empty "$report" "what a caller is told by $1"
}

#[test]
it_tells_every_failure_as_written_on_curl() { _hf_table curl wget; }

#[test]
it_tells_every_failure_as_written_on_wget() { _hf_table wget curl; }

# _hf_each <function> -> run with curl and with wget, each where it is
_hf_each() {
    srv_available || { skip "no nc on this machine"; return 0; }
    local tool ran=0
    for tool in curl wget; do
        deps_has "$tool" || continue
        ran=1
        ( case "$tool" in curl) _hide_tools wget ;; *) _hide_tools curl ;; esac; http_detect; "$1" "$tool" ) || return 1
    done
    [[ "$ran" == 1 ]] || skip "neither curl nor wget is on this machine"
}

_hf_under_set_e() {
    local dir port hide=curl; dir="$(mktemp -d)"; port="$(srv_port)"
    [[ "$1" == wget ]] || hide=wget
    srv_start "$port" "$dir" 503:a 200:b
    assert_eq "$(NUT_DEPS_HIDE="$hide" bash -c 'set -e; . "$1/init"; use http; http_get "$2"; http_body' _ "$NUTSHELL_ROOT" "http://127.0.0.1:$port/x")" "b" "$1"
    assert_eq "$(srv_requests "$dir")" "2" "$1, the requests"
    srv_stop; rm -rf "$dir"
    # And a failure that stays one is the caller's to end on.
    assert_eq "$(NUT_DEPS_HIDE="$hide" bash -c 'set -e; . "$1/init"; use http; http_get http://127.0.0.1:1/ || printf "rc %s" "$?"' _ "$NUTSHELL_ROOT")" "rc 1" "$1"
}

#[test]
it_tries_again_for_a_caller_that_ends_at_a_failure() { _hf_each _hf_under_set_e; }

_hf_own_retry() {
    local dir port; dir="$(mktemp -d)"; port="$(srv_port)"
    local -a again=(--retry 1 --retry-delay 1)
    [[ "$1" == curl ]] || again=(--tries=2 --retry-on-http-error=503 --waitretry=0)
    srv_start "$port" "$dir" 503:first 200:second
    assert_ok http_get "http://127.0.0.1:$port/x" "${again[@]}"
    assert_eq "$(http_status) $(http_body)" "200 second" "$1"
    srv_stop; rm -rf "$dir"
}

#[test]
it_gives_the_last_answer_alone_where_the_tool_itself_retried() { _hf_each _hf_own_retry; }

#[test]
it_downloads_over_a_link_and_a_pipe_as_they_are() {
    srv_available || { skip "no nc on this machine"; return 0; }
    http_ready 2>/dev/null || { skip "neither curl nor wget is on this machine"; return 0; }
    local dir port url; dir="$(mktemp -d)"; port="$(srv_port)"; url="http://127.0.0.1:$port/x"
    srv_start "$port" "$dir" 200:whole 200:whole
    printf 'old' > "$dir/real"; chmod 640 "$dir/real"; ln -s real "$dir/link"
    assert_ok http_download "$url" "$dir/link"
    assert_ok test -L "$dir/link"
    assert_eq "$(cat "$dir/real") $(find "$dir/real" -perm 640 | grep -c .)" "whole 1"
    mkfifo "$dir/pipe"
    cat "$dir/pipe" > "$dir/read" &
    assert_ok http_download "$url" "$dir/pipe"
    wait "$!"
    assert_eq "$(cat "$dir/read")" "whole"
    assert_ok test -p "$dir/pipe"
    srv_stop
    assert_fails http_download "$url" "$dir/no/such/file"
    assert_contains "$(http_body)" "Cannot write: $dir/no/such/file"
    rm -rf "$dir"
}

_hf_text_whole() {
    local dir port; dir="$(mktemp -d)"; port="$(srv_port)"
    srv_start "$port" "$dir" $'raw:HTTP/1.1 200 OK\\r\\nContent-Length: 7\\r\\nConnection: close\\r\\n\\r\\nline\\n\\n\\n' \
        404:gone
    http_get "http://127.0.0.1:$port/x"
    assert_eq "$_HTTP_LAST_BODY" $'line\n\n\n' "$1, the line ends it ends with"
    # A body the tool is told to put on its output is the body all the same.
    local -a out=(-o -); [[ "$1" == curl ]] || out=(-O -)
    http_get "http://127.0.0.1:$port/x" "${out[@]}"
    assert_eq "$(http_status) $_HTTP_LAST_BODY" "404 gone" "$1, on its output"
    srv_stop; rm -rf "$dir"
}

#[test]
it_gives_a_body_to_its_last_line_end() { _hf_each _hf_text_whole; }

_hf_not_newer() {
    local dir port; dir="$(mktemp -d)"; port="$(srv_port)"
    local none='raw:HTTP/1.1 304 Not Modified\r\nETag: "a"\r\nConnection: close\r\n\r\n'
    srv_start "$port" "$dir" "$none" "$none"
    printf 'old' > "$dir/out"
    assert_ok http_download "http://127.0.0.1:$port/x" "$dir/out" --header 'If-None-Match: "a"'
    assert_eq "$(http_status) $(cat "$dir/out")" "304 old" "$1"
    assert_ok http_download "http://127.0.0.1:$port/x" "$dir/new" --header 'If-None-Match: "a"'
    assert_eq "$(ls "$dir" | grep -c '^new')" "0" "$1, and no file is made of it"
    srv_stop; rm -rf "$dir"
}

#[test]
it_leaves_the_file_where_the_answer_is_that_it_is_not_newer() { _hf_each _hf_not_newer; }

#[test]
it_reads_wgets_messages_in_the_language_they_are_looked_for_in() {
    # Whether a request was sent at all, and whether a redirect was one too many,
    # is only in what wget says, which it says in the language of whoever runs it.
    deps_has wget || { skip "no wget on this machine"; return 0; }
    local d; d="$(mktemp -d)"
    printf '#!/bin/sh\nif [ "$LANGUAGE" = C ]; then echo "failed: Connection refused." >&2\nelse echo "fehlgeschlagen: Verbindungsaufbau abgelehnt." >&2; fi\nexit 4\n' > "$d/wget"
    chmod +x "$d/wget"
    PATH="$d:$PATH"; _hide_tools curl; http_detect
    LANGUAGE=de NUT_HTTP_RETRIES=0 http_post "http://127.0.0.1:1/" data
    assert_contains "$(http_body)" "Connection refused"
    assert_eq "$_HTTP_TRY_NOSEND" "1" "a request that was never sent may be sent again"
    LANGUAGE=de NUT_HTTP_RETRIES=0 http_download "http://127.0.0.1:1/" "$d/out"
    assert_eq "$_HTTP_TRY_NOSEND" "1" "nor a download"
    rm -rf "$d"
}
