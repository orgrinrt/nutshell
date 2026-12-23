#!/usr/bin/env bash
# What the TOML writers write, over a table of files and calls, held to the byte.
#
# `fixtures/toml/writes.txt` holds one line for each call on each file: the
# call, what it returned and every byte of the file after it. A writer that
# changes what it writes for a file it wrote rightly before shows here as a line
# that differs, whatever the change was made for. A line changed on purpose is
# changed in the table, by hand, beside the code.

use toml toml::write toml::rows test

# The files, by name.
_tws_files() {
    printf '%s\n' empty plain unended crlf crlf_unended crlf_blank bom bom_crlf table rows crlf_rows lines
}

# _tws_file <name> -> that file's text
_tws_file() {
    case "$1" in
        empty)        ;;
        plain)        printf '# top\na = 1 # one\nb = "two"\n\n[t]\nk = 1\n\n# end\n' ;;
        unended)      printf 'a = 1\n[t]\nk = 1' ;;
        crlf)         printf 'a = 1 # one\r\n\r\n[t]\r\nk = 1\r\n' ;;
        crlf_unended) printf 'b = 0\r\na = 1' ;;
        crlf_blank)   printf '\r\n' ;;
        bom)          printf '\xef\xbb\xbfa = 1\n' ;;
        bom_crlf)     printf '\xef\xbb\xbf[t]\r\nk = 1\r\n' ;;
        table)        printf '[t]\nk = 1\n[u]\n[v]\nx = 1\n' ;;
        rows)         printf '[[r]]\nid = "p"\na = 1\n\n[[r]]\nid = "q" # keep\n[r.s]\nk = 1\n\n[z]\nk = 2\n' ;;
        crlf_rows)    printf '[[r]]\r\nid = "p"\r\n\r\n[[r]]\r\nid = "q"\r\n' ;;
        lines)        printf 'a = """\n[t]\nk = 9\n""" # after\nb = [\n  1, # k = 2\n]\n[t]\nk = 1\n' ;;
    esac
}

# The calls, one a line, each word as the shell quotes it.
_tws_calls() {
    cat <<'CALLS'
toml_set a 2
toml_set a two
toml_set a ''
toml_set a -1.50
toml_set a true
toml_set a '[1, "x"]'
toml_set a $'[\n  1,\n  2, # two\n]'
toml_set a $'q"b\\n\n\t\r.'
toml_set a 'é [1] = #'
toml_set new v
toml_set t.k 2
toml_set t.new '["x"]'
toml_set u.w.k v
toml_set '"a.b"."c d"' 1
toml_set r.1.id w
toml_set r.0.new 7
toml_set r.id w
toml_set a '[x] done, see [y]'
toml_set a $'[1]\nb = [2]'
toml_set a 007
toml_set a 9223372036854775808
toml_set a $'\x01\x7f'
toml_set $'"l\ne"' 1
toml_unset a
toml_unset t.k
toml_unset gone
toml_unset r.1.id
toml_append_table r
toml_append_table t.r
toml_append_table t
toml_row_set r id q id w
toml_row_set r id q new '[1, 2]'
toml_row_set r id p new $'[\n 1]'
toml_row_set r id q new '[x] [y]'
toml_row_set r id gone new 1
CALLS
}

# _tws_table <dir> -> `table` in it, one line for each call on each file, and
# `unread`, the calls that left a file the reader refuses
_tws_table() {
    local d="$1" name call rc body
    local -a args
    : > "$d/unread"
    while IFS= read -r name; do
        while IFS= read -r call; do
            _tws_file "$name" > "$d/t.toml"
            eval "args=($call)"
            rc=0
            "${args[0]}" "$d/t.toml" "${args[@]:1}" > /dev/null 2>&1 || rc=$?
            body=""; IFS= read -r -d '' body < "$d/t.toml" || true
            LC_ALL=C printf '%s: %s -> %s %q\n' "$name" "$call" "$rc" "$body"
            _toml_load "$d/t.toml" || printf '%s: %s\n' "$name" "$call" >> "$d/unread"
        done < <(_tws_calls)
    done < <(_tws_files) > "$d/table"
}

#[test]
it_writes_every_file_of_the_table_as_the_table_says() {
    local d moved unread; d="$(mktemp -d)"
    _tws_table "$d"
    moved="$(diff "$NUTSHELL_ROOT/tests/fixtures/toml/writes.txt" "$d/table" 2>&1)"
    unread="$(cat "$d/unread")"
    rm -rf "$d"
    assert_empty "$moved" "calls that write other than the table says"
    assert_empty "$unread" "calls that leave a file the reader refuses"
}
