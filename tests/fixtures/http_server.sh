#!/usr/bin/env bash
# Sourced by the http tests that need a server answering several requests in a
# row on the loopback. Not a test itself.
#
# `nc` answers one connection and exits, so a sequence is a loop of them in the
# background, one per behaviour. Each request is saved whole to `<dir>/req.<n>`,
# so a test reads what the client really sent rather than what it meant to.
#
# Every answer waits for the whole request, as a server's does. Handed to `nc`
# beforehand it went out at the connect, and a client that had its answer and
# closed with some of it unread reset the connection, which threw away a request
# `nc` had not come to yet: the client had made three tries and two were counted.
#
#   srv_start <port> <dir> <behaviour...>
#
# A behaviour is one of
#   <status>            answer with that status and the body `ok`
#   <status>:<body>     answer with that status and body
#   slow:<status>:<body> wait a second and a half, then answer
#   reset               read the request, then close without answering
#   hang                read the request and say nothing until the client gives up
#   cut:<text>          answer with the text, its escapes printf's, and close
#   after:<secs>:<status>  answer with that status and `Retry-After: <secs>`
#   raw:<text>          answer with the text and nothing else, its escapes printf's
#   tunnel:<behaviour>  answer a CONNECT as a proxy does, with a header of its own,
#                       then the request that follows on the same connection
#
# Where `nc` is absent there is nothing to serve from; `srv_available` says so.

[ -n "${_NUTSHELL_FIXTURE_HTTP_SERVER:-}" ] && return 0
_NUTSHELL_FIXTURE_HTTP_SERVER=1

_SRV_PID=""
_SRV_PORT=""

# srv_available -> 0 when there is a server to talk to
srv_available() {
    deps_has nc
}

# srv_port -> a port nothing listens on, below the range the kernel gives out
srv_port() {
    local p
    while :; do
        p="$(( 20000 + RANDOM % 12000 ))"
        [[ -r /proc/net/tcp ]] && grep -q "$(printf ':%04X 00000000:0000 0A' "$p")" /proc/net/tcp && continue
        printf '%s' "$p"
        return 0
    done
}

# _srv_answer <status> <body> -> the response, on stdout
_srv_answer() {
    # an optional third argument is one more header line
    printf 'HTTP/1.1 %s Status\r\nContent-Length: %s\r\nConnection: close\r\n%s\r\n%s' \
        "$1" "${#2}" "${3:+$3$'\r\n'}" "$2"
}

# _srv_serve <behaviour> <request file>: one connection, the request on stdin and
# the answer on stdout
_srv_serve() {
    local LC_ALL=C b="$1" req="$2" line len=0 body status
    while IFS= read -r line; do
        printf '%s\n' "$line" >> "$req"
        line="${line%$'\r'}"
        [[ -n "$line" ]] || break
        case "$line" in [Cc]ontent-[Ll]ength:*) len="${line#*:}"; len="${len// /}" ;; esac
    done
    if (( len > 0 )); then
        IFS= read -r -N "$len" body
        printf '%s' "$body" >> "$req"
    fi
    case "$b" in
        reset|cut:*) : > "$req.read" ;;
        hang) ;;
        slow:*)
            status="${b#slow:}"
            sleep 1.5
            _srv_answer "${status%%:*}" "${status#*:}" ;;
        after:*)
            status="${b#after:}"
            _srv_answer "${status#*:}" "ok" "Retry-After: ${status%%:*}" ;;
        raw:*) printf '%b' "${b#raw:}" ;;
        tunnel:*)
            printf 'HTTP/1.1 200 Connection established\r\nX-Which: proxy\r\n\r\n'
            _srv_serve "${b#tunnel:}" "$req"
            return ;;
        *:*) _srv_answer "${b%%:*}" "${b#*:}" ;;
        *) _srv_answer "$b" "ok" ;;
    esac
    # The connection is the client's to close.
    cat > /dev/null
}

# _srv_until_read <request file> -> ends once the whole request is on file, and
# with it the input of the `nc -N` that closes the connection then
_srv_until_read() {
    local i
    for ((i = 0; i < 1000; i++)); do
        [[ -e "$1.read" ]] && return 0
        sleep 0.02
    done
}

srv_start() {
    local port="$1" dir="$2"; shift 2
    mkdir -p "$dir"
    # One that was here before said how far it had come.
    rm -f "$dir/up"
    (
        local i=0 b
        for b in "$@"; do
            i=$((i + 1))
            : > "$dir/req.$i"
            # Open both ways, so neither end waits for the other to come. One
            # each, or an answer a client did not stay for is the next one's.
            mkfifo "$dir/answer.$i"
            exec 9<>"$dir/answer.$i"
            printf '%s' "$i" > "$dir/up"
            case "$b" in
                reset) _srv_until_read "$dir/req.$i" 9>&- | nc -N -l 127.0.0.1 "$port" 9>&- ;;
                cut:*) { _srv_until_read "$dir/req.$i"; printf '%b' "${b#cut:}"; } 9>&- | nc -N -l 127.0.0.1 "$port" 9>&- ;;
                *)     nc -l 127.0.0.1 "$port" <&9 9>&- ;;
            esac | _srv_serve "$b" "$dir/req.$i" >&9 9>&-
            exec 9>&-
        done
        printf 'over' > "$dir/up"
    ) >/dev/null 2>&1 &
    _SRV_PID=$!
    _SRV_PORT="$port"
    srv_ready "$dir" 0
}

# srv_ready <dir> <n> -> returns once <n> requests have been served and the server
# for the next listens, or the last one has been served; one that never does fails
# the test
#
# How many is the caller's to say: a request the client gave up on may not be on
# file yet, so what is there says nothing of what was sent.
#
# The one before has gone by then: while it had its connection its socket still
# took another, which it dropped when it ended. Read from the kernel's table, so
# the wait makes no connection of its own; a host without it waits a while.
srv_ready() {
    local hex i up n="$2"
    hex="$(printf '%04X' "$_SRV_PORT")"
    for ((i = 0; i < 400; i++)); do
        up=0; [[ -s "$1/up" ]] && up="$(cat "$1/up")"
        [[ "$up" == over ]] && return 0
        if [[ "$up" -gt "$n" ]]; then
            [[ -r /proc/net/tcp ]] || { sleep 0.3; return 0; }
            grep -q ":${hex} 00000000:0000 0A" /proc/net/tcp && return 0
        fi
        sleep 0.025
    done
    fail "the server for request $((n + 1)) never listened"
    return 1
}

# srv_requests <dir> -> how many requests the server was sent
# Each is on file before it is answered, so the count is whole once the client is
# back with an answer. A client that gave up may be back sooner: `srv_ready` first.
srv_requests() {
    local f n=0
    for f in "$1"/req.*; do
        [[ -s "$f" ]] && n=$((n + 1))
    done
    printf '%s' "$n"
}

# srv_request <dir> <n> -> the n-th request as received
srv_request() { cat "$1/req.$2"; }

srv_stop() {
    [[ -n "$_SRV_PID" ]] || return 0
    kill "$_SRV_PID" 2>/dev/null
    pkill -P "$_SRV_PID" 2>/dev/null
    pkill -f "nc .*127.0.0.1 $_SRV_PORT" 2>/dev/null
    wait "$_SRV_PID" 2>/dev/null
    _SRV_PID=""
    return 0
}
