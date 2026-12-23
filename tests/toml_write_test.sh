#!/usr/bin/env bash
# Tests for the TOML writer.
#
# The whole point of a setter that edits in place rather than regenerating is
# that the file survives it: comments, order, blank lines, the neighbouring
# keys, and the key with the same name in the section next door. Most of these
# assert exactly that, because a writer that gets the value right and quietly
# eats the file around it looks correct in every test that only reads the
# value back.

use toml toml::write toml::rows test

_tw_dir() { mktemp -d; }

# _tw_bytes <file> -> `_tw_b`, every byte of it: `$(cat)` drops the line ends a
# file ends with, and a writer that adds or loses one would pass
_tw_bytes() { _tw_b=""; IFS= read -r -d '' _tw_b < "$1" || true; }

_tw_sample() {
    cat > "$1" <<'EOF'
# The user's preferences. Hand-written, and it stays that way.
title = "root level"

[ui]
# how wide the sidebar wants to be
width = 30
theme = "dark"

# a pause the writer must not close up
[net]
width = 99
timeout = 5
EOF
}

#[test]
it_changes_a_value_in_place() {
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    assert_ok toml_set "$d/t.toml" "ui.theme" "light"
    local got; got="$(toml_get "$d/t.toml" ui.theme)"
    rm -rf "$d"
    assert_eq "$got" "light"
}

#[test]
it_keeps_the_comment_above_the_key_it_changed() {
    # The reason this function exists rather than a regenerate-from-model one.
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    toml_set "$d/t.toml" "ui.width" 42
    local body; _tw_bytes "$d/t.toml"; body="$_tw_b"
    rm -rf "$d"
    assert_contains "$body" "# how wide the sidebar wants to be"
}

#[test]
it_keeps_the_leading_comment_and_the_blank_lines() {
    # Counted before and after rather than against a number written here: the
    # law is that the write changes neither, and a hardcoded count only
    # asserts that somebody counted the fixture correctly.
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    local before; before="$(grep -c '^$' "$d/t.toml")"
    local before_lines; before_lines="$(wc -l < "$d/t.toml" | tr -d ' ')"
    toml_set "$d/t.toml" "ui.theme" "light"
    local after; after="$(grep -c '^$' "$d/t.toml")"
    local body; _tw_bytes "$d/t.toml"; body="$_tw_b"
    local lines; lines="$(wc -l < "$d/t.toml" | tr -d ' ')"
    rm -rf "$d"
    assert_contains "$body" "# The user's preferences."
    assert_contains "$body" "# a pause the writer must not close up"
    assert_eq "$after" "$before"
    assert_eq "$lines" "$before_lines"
}

#[test]
it_leaves_every_other_key_readable() {
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    toml_set "$d/t.toml" "ui.theme" "light"
    local w t n title
    w="$(toml_get "$d/t.toml" ui.width)"
    t="$(toml_get "$d/t.toml" net.timeout)"
    n="$(toml_get "$d/t.toml" net.width)"
    title="$(toml_get "$d/t.toml" title)"
    rm -rf "$d"
    assert_eq "$w" "30"
    assert_eq "$t" "5"
    assert_eq "$n" "99"
    assert_eq "$title" "root level"
}

#[test]
it_changes_only_the_key_in_the_named_section() {
    # `width` exists in both. A writer matching on the leaf alone hits the
    # first one it sees, which is the wrong file half the time.
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    toml_set "$d/t.toml" "net.width" 7
    local ui net
    ui="$(toml_get "$d/t.toml" ui.width)"
    net="$(toml_get "$d/t.toml" net.width)"
    rm -rf "$d"
    assert_eq "$ui" "30"
    assert_eq "$net" "7"
}

#[test]
it_appends_a_new_key_inside_its_own_section() {
    # Not at the end of the file, which is somebody else's section.
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    toml_set "$d/t.toml" "ui.density" "compact"
    local got line_ui line_new line_net
    got="$(toml_get "$d/t.toml" ui.density)"
    line_ui="$(grep -n '^\[ui\]' "$d/t.toml" | cut -d: -f1)"
    line_new="$(grep -n '^density' "$d/t.toml" | cut -d: -f1)"
    line_net="$(grep -n '^\[net\]' "$d/t.toml" | cut -d: -f1)"
    rm -rf "$d"
    assert_eq "$got" "compact"
    # Asserted, not stated. The harness counts assertions and ignores the exit
    # status by design, so a bare `(( ))` here was a no-op and the ordering the
    # test is named for went unchecked.
    assert_ok test "$line_ui" -lt "$line_new"
    assert_ok test "$line_new" -lt "$line_net"
}

#[test]
it_creates_a_section_that_is_not_there() {
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    assert_ok toml_set "$d/t.toml" "audio.volume" 80
    local got old
    got="$(toml_get "$d/t.toml" audio.volume)"
    old="$(toml_get "$d/t.toml" ui.theme)"
    rm -rf "$d"
    assert_eq "$got" "80"
    assert_eq "$old" "dark"
}

#[test]
it_writes_a_file_that_does_not_exist_yet() {
    local d; d="$(_tw_dir)"
    assert_ok toml_set "$d/new.toml" "ui.theme" "dark"
    local got; got="$(toml_get "$d/new.toml" ui.theme)"
    rm -rf "$d"
    assert_eq "$got" "dark"
}

#[test]
it_writes_a_root_level_key() {
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    toml_set "$d/t.toml" "title" "renamed"
    local got sect
    got="$(toml_get "$d/t.toml" title)"
    sect="$(toml_get "$d/t.toml" ui.theme)"
    rm -rf "$d"
    assert_eq "$got" "renamed"
    assert_eq "$sect" "dark"
}

#[test]
it_leaves_a_number_unquoted() {
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    toml_set "$d/t.toml" "ui.width" 42
    local line; line="$(grep '^width' "$d/t.toml" | head -1)"
    rm -rf "$d"
    assert_eq "$line" "width = 42"
}

#[test]
it_leaves_a_negative_and_a_float_unquoted() {
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" "a.n" -12
    toml_set "$d/t.toml" "a.f" 1.5
    local n f
    n="$(grep '^n = ' "$d/t.toml")"
    f="$(grep '^f = ' "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$n" "n = -12"
    assert_eq "$f" "f = 1.5"
}

#[test]
it_leaves_a_bool_unquoted() {
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" "a.on" true
    toml_set "$d/t.toml" "a.off" false
    local on off
    on="$(grep '^on = ' "$d/t.toml")"
    off="$(grep '^off = ' "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$on" "on = true"
    assert_eq "$off" "off = false"
}

#[test]
it_leaves_an_array_unquoted_and_readable() {
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" "a.list" '["one", "two"]'
    local -a out=()
    toml_array "$d/t.toml" a.list out
    local n="${#out[@]}" first="${out[0]:-}"
    rm -rf "$d"
    assert_eq "$n" "2"
    assert_eq "$first" "one"
}

#[test]
it_quotes_a_string_that_looks_like_neither() {
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" "a.v" "hello there"
    local line; line="$(grep '^v = ' "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$line" 'v = "hello there"'
}

#[test]
it_escapes_a_quote_in_the_value() {
    # Unescaped, this writes a file that no longer parses, and the next read
    # of any key in it fails for a reason nobody would connect to this write.
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" "a.v" 'say "hi"'
    local got; got="$(toml_get "$d/t.toml" a.v)"
    rm -rf "$d"
    assert_eq "$got" 'say "hi"'
}

#[test]
it_escapes_a_backslash_in_the_value() {
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" "a.path" 'C:\tools'
    local line; line="$(grep '^path = ' "$d/t.toml")"
    local got; got="$(toml_get "$d/t.toml" a.path)"
    rm -rf "$d"
    assert_eq "$line" 'path = "C:\\tools"'
    assert_eq "$got" 'C:\tools'
}

#[test]
it_reads_back_a_value_with_a_quote_and_a_backslash_together() {
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" "a.v" 'a\b"c'
    local got; got="$(toml_get "$d/t.toml" a.v)"
    rm -rf "$d"
    assert_eq "$got" 'a\b"c'
}

#[test]
it_does_not_read_a_hash_after_an_escaped_quote_as_a_comment() {
    # The line cleaner counts quotes to find the end of the string. Reading an
    # escaped one as the terminator puts the rest of the value outside it, and
    # a `#` there truncates the line.
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" "a.v" 'said "no" #1'
    local got; got="$(toml_get "$d/t.toml" a.v)"
    rm -rf "$d"
    assert_eq "$got" 'said "no" #1'
}

#[test]
it_keeps_a_hash_in_the_value_readable() {
    # The reader is quote-aware; the writer has to give it a quoted value for
    # that to help.
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" "a.v" '#[pub]'
    local got; got="$(toml_get "$d/t.toml" a.v)"
    rm -rf "$d"
    assert_eq "$got" '#[pub]'
}

#[test]
it_survives_being_written_twice() {
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    toml_set "$d/t.toml" "ui.theme" "light"
    toml_set "$d/t.toml" "ui.theme" "dark"
    local got count
    got="$(toml_get "$d/t.toml" ui.theme)"
    count="$(grep -c '^theme = ' "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" "dark"
    assert_eq "$count" "1"
}

#[test]
it_reads_back_everything_it_wrote() {
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" "a.one" "first"
    toml_set "$d/t.toml" "b.two" "second"
    toml_set "$d/t.toml" "a.three" "third"
    local one two three
    one="$(toml_get "$d/t.toml" a.one)"
    two="$(toml_get "$d/t.toml" b.two)"
    three="$(toml_get "$d/t.toml" a.three)"
    rm -rf "$d"
    assert_eq "$one" "first"
    assert_eq "$two" "second"
    assert_eq "$three" "third"
}

#[test]
it_refuses_a_call_with_no_key() {
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    assert_fails toml_set "$d/t.toml" "" "x"
    rm -rf "$d"
}

#[test]
it_refuses_a_call_with_no_file() {
    assert_fails toml_set "" "a.b" "x"
}

#[test]
it_leaves_no_temporary_file_beside_the_target() {
    # It writes through mktemp and renames, so a reader never sees half a
    # file. The rename has to actually happen.
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    toml_set "$d/t.toml" "ui.theme" "light"
    local n; n="$(find "$d" -type f | wc -l | tr -d ' ')"
    rm -rf "$d"
    assert_eq "$n" "1"
}

#[test]
it_removes_a_key() {
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    assert_ok toml_unset "$d/t.toml" "ui.theme"
    local gone; gone="$(toml_get "$d/t.toml" ui.theme 2>/dev/null || true)"
    local kept; kept="$(toml_get "$d/t.toml" ui.width)"
    rm -rf "$d"
    assert_empty "$gone"
    assert_eq "$kept" "30"
}

#[test]
it_removes_only_the_key_in_the_named_section() {
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    toml_unset "$d/t.toml" "net.width"
    local ui; ui="$(toml_get "$d/t.toml" ui.width)"
    local net; net="$(toml_get "$d/t.toml" net.width 2>/dev/null || true)"
    rm -rf "$d"
    assert_eq "$ui" "30"
    assert_empty "$net"
}

#[test]
it_keeps_the_comments_when_removing() {
    local d; d="$(_tw_dir)"; _tw_sample "$d/t.toml"
    toml_unset "$d/t.toml" "ui.theme"
    local body; _tw_bytes "$d/t.toml"; body="$_tw_b"
    rm -rf "$d"
    assert_contains "$body" "# how wide the sidebar wants to be"
    assert_contains "$body" "# a pause the writer must not close up"
}

#[test]
it_refuses_to_remove_from_a_file_that_is_not_there() {
    local d; d="$(_tw_dir)"
    assert_fails toml_unset "$d/nope.toml" "a.b"
    rm -rf "$d"
}

# --- root is a place, not the absence of one ---------------------------------
#
# Reading "no section" as "no section is open" made a root key match anywhere:
# `toml_unset f name` deleted `name` from every section in the file, and
# `toml_set f name x` rewrote the first sectioned key that happened to share
# the leaf.

#[test]
it_removes_a_root_key_without_touching_the_same_name_in_a_section() {
    local d; d="$(mktemp -d)"
    printf 'name = "root"\n[a]\nname = "x"\n[b]\nname = "y"\n' > "$d/t.toml"
    toml_unset "$d/t.toml" name
    local root a b
    root="$(toml_get "$d/t.toml" name 2>/dev/null || true)"
    a="$(toml_get "$d/t.toml" a.name)"
    b="$(toml_get "$d/t.toml" b.name)"
    rm -rf "$d"
    assert_empty "$root"
    assert_eq "$a" "x"
    assert_eq "$b" "y"
}

#[test]
it_removes_a_sectioned_key_without_touching_the_root_one() {
    # The other direction of the same law.
    local d; d="$(mktemp -d)"
    printf 'name = "root"\n[a]\nname = "x"\n[b]\nname = "y"\n' > "$d/t.toml"
    toml_unset "$d/t.toml" a.name
    local root a b
    root="$(toml_get "$d/t.toml" name)"
    a="$(toml_get "$d/t.toml" a.name 2>/dev/null || true)"
    b="$(toml_get "$d/t.toml" b.name)"
    rm -rf "$d"
    assert_eq "$root" "root"
    assert_empty "$a"
    assert_eq "$b" "y"
}

#[test]
it_writes_a_root_key_above_the_first_section() {
    # Appending it at the end of the file puts it inside whatever section ends
    # there, so the write and the read disagree about the same key.
    local d; d="$(mktemp -d)"
    printf '[a]\nname = "x"\n' > "$d/t.toml"
    toml_set "$d/t.toml" name root
    local root a first
    root="$(toml_get "$d/t.toml" name)"
    a="$(toml_get "$d/t.toml" a.name)"
    first="$(head -1 "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$root" "root"
    assert_eq "$a" "x"
    assert_eq "$first" 'name = "root"'
}

#[test]
it_appends_a_root_key_after_the_root_content_it_already_has() {
    local d; d="$(mktemp -d)"
    printf '# top\ntitle = "t"\n\n[a]\nx = 1\n' > "$d/t.toml"
    toml_set "$d/t.toml" other v
    local got line_new line_a body
    got="$(toml_get "$d/t.toml" other)"
    line_new="$(grep -n '^other' "$d/t.toml" | cut -d: -f1)"
    line_a="$(grep -n '^\[a\]' "$d/t.toml" | cut -d: -f1)"
    _tw_bytes "$d/t.toml"; body="$_tw_b"
    rm -rf "$d"
    assert_eq "$got" "v"
    assert_ok test "$line_new" -lt "$line_a"
    assert_contains "$body" "# top"
}

#[test]
it_replaces_a_root_key_rather_than_the_sectioned_one_below_it() {
    local d; d="$(mktemp -d)"
    printf 'title = "t"\n[a]\ntitle = "inner"\n' > "$d/t.toml"
    toml_set "$d/t.toml" title new
    local root inner
    root="$(toml_get "$d/t.toml" title)"
    inner="$(toml_get "$d/t.toml" a.title)"
    rm -rf "$d"
    assert_eq "$root" "new"
    assert_eq "$inner" "inner"
}

# --- a section with nothing in it --------------------------------------------

#[test]
it_appends_into_a_section_that_is_empty() {
    # The section ends at its own header, and the header arm used to skip the
    # append, so the key landed at the end of the file inside the next section.
    local d; d="$(mktemp -d)"
    printf '[a]\n\n[b]\nx = 1\n' > "$d/t.toml"
    toml_set "$d/t.toml" a.k v
    local got wrong
    got="$(toml_get "$d/t.toml" a.k)"
    wrong="$(toml_get "$d/t.toml" b.k 2>/dev/null || true)"
    rm -rf "$d"
    assert_eq "$got" "v"
    assert_empty "$wrong"
}

#[test]
it_appends_into_an_empty_section_at_the_end_of_the_file() {
    local d; d="$(mktemp -d)"
    printf '[a]\nx = 1\n[b]\n' > "$d/t.toml"
    toml_set "$d/t.toml" b.k v
    local got
    got="$(toml_get "$d/t.toml" b.k)"
    rm -rf "$d"
    assert_eq "$got" "v"
}

# --- a value the reader can decode -------------------------------------------

#[test]
it_encodes_a_newline_rather_than_writing_one_into_the_file() {
    # An unescaped newline does not corrupt the value, it corrupts the file:
    # every key after it is on the wrong side of an unterminated string.
    local d; d="$(mktemp -d)"
    printf '[s]\nafter = 1\n' > "$d/t.toml"
    toml_set "$d/t.toml" "s.k" "$(printf 'a\nb')"
    local got after lines
    got="$(toml_get "$d/t.toml" s.k)"
    after="$(toml_get "$d/t.toml" s.after)"
    lines="$(grep -c '^k = ' "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" "$(printf 'a\nb')"
    assert_eq "$after" "1"
    assert_eq "$lines" "1"
}

#[test]
it_encodes_every_escape_the_reader_decodes() {
    # The pair has to be symmetric or the round trip is not one.
    local d; d="$(mktemp -d)"
    local want; want="$(printf 'a\tb\rc\nd')"
    toml_set "$d/t.toml" "s.k" "$want"
    local got line
    got="$(toml_get "$d/t.toml" s.k)"
    line="$(grep -c '^k = ' "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$got" "$want"
    assert_eq "$line" "1"
}

#[test]
# The writer walks lines and keys under names a caller is likely to be
# holding, `line`, `file`, `n` and `key` among them. Each is local to it, and
# this is a caller that holds all of them across a write and checks they
# survived.
it_does_not_write_into_the_callers_variables() {
    local d; d="$(mktemp -d)"
    printf '[ui]\ntheme = "dark"\n' > "$d/t.toml"

    local file="mine" key="mine" value="mine" line="mine" n="mine"
    local section="mine" leaf="mine" tmp="mine" hdr="mine" written="mine"
    local at_root="mine" in_section="mine" done_it="mine" esc="mine"

    assert_ok toml_set "$d/t.toml" "ui.theme" "light"
    assert_ok toml_unset "$d/t.toml" "ui.theme"

    local name
    for name in file key value line n section leaf tmp hdr written \
                at_root in_section done_it esc; do
        assert_eq "$(eval "printf '%s' \"\$${name}\"")" "mine" \
            "toml_set or toml_unset overwrote the caller's '${name}'"
    done
    rm -rf "$d"
}

# The writer edits one line, so it refuses what one line cannot change without
# breaking the file: a key that a dotted key defined, a key inside an array of
# tables, a key inside an inline table. Each used to append a table TOML
# forbids and return 0.

_tw_refuse() {
    # _tw_refuse <content> <fn> <key> [value]: runs <fn> <file> <key> [value]
    # and sets _TW_RC, _TW_ERR, and _TW_SAME when the file is left untouched.
    local d; d="$(_tw_dir)"
    printf '%b' "$1" > "$d/t.toml"
    cp "$d/t.toml" "$d/before.toml"
    shift
    _TW_RC=0
    local fn="$1"; shift
    _TW_ERR="$("$fn" "$d/t.toml" "$@" 2>&1 >/dev/null)" || _TW_RC=$?
    _TW_SAME=0
    cmp -s "$d/t.toml" "$d/before.toml" && _TW_SAME=1
    rm -rf "$d"
}

#[test]
it_refuses_to_set_a_key_defined_by_a_dotted_key() {
    _tw_refuse 'fruit.apple.color = "red"\n' toml_set fruit.apple.color blue
    assert_eq "$_TW_RC" "2"
    assert_contains "$_TW_ERR" "dotted key"
    assert_eq "$_TW_SAME" "1"
}

#[test]
it_refuses_to_set_a_key_beside_one_a_dotted_key_made_in_a_table() {
    _tw_refuse '[server]\nnet.port = 80\n' toml_set server.net.host localhost
    assert_eq "$_TW_RC" "2"
    assert_contains "$_TW_ERR" "dotted key"
    assert_eq "$_TW_SAME" "1"
}

#[test]
it_refuses_to_set_a_key_inside_an_array_of_tables() {
    _tw_refuse '[[products]]\nname = "a"\n' toml_set products.name b
    assert_eq "$_TW_RC" "2"
    assert_contains "$_TW_ERR" "array of tables"
    assert_eq "$_TW_SAME" "1"
}

#[test]
it_refuses_to_set_a_key_under_a_table_of_an_array_of_tables() {
    _tw_refuse '[[servers]]\nname = "a"\n[servers.opts]\nfast = true\n' toml_set servers.opts.fast false
    assert_eq "$_TW_RC" "2"
    assert_contains "$_TW_ERR" "array of tables"
    assert_eq "$_TW_SAME" "1"
}

#[test]
it_refuses_to_set_a_key_inside_an_inline_table() {
    _tw_refuse 'i = { x = 1 }\n' toml_set i.x 2
    assert_eq "$_TW_RC" "2"
    assert_contains "$_TW_ERR" "inline table"
    assert_eq "$_TW_SAME" "1"
}

#[test]
it_refuses_to_unset_a_key_defined_by_a_dotted_key() {
    _tw_refuse 'fruit.apple.color = "red"\nx = 1\n' toml_unset fruit.apple.color
    assert_eq "$_TW_RC" "2"
    assert_contains "$_TW_ERR" "dotted key"
    assert_eq "$_TW_SAME" "1"
}

#[test]
it_refuses_to_unset_a_key_inside_an_array_of_tables() {
    _tw_refuse '[[products]]\nname = "a"\n' toml_unset products.name
    assert_eq "$_TW_RC" "2"
    assert_contains "$_TW_ERR" "array of tables"
    assert_eq "$_TW_SAME" "1"
}

#[test]
it_refuses_to_unset_a_key_inside_an_inline_table() {
    _tw_refuse 'i = { x = 1, y = 2 }\n' toml_unset i.x
    assert_eq "$_TW_RC" "2"
    assert_contains "$_TW_ERR" "inline table"
    assert_eq "$_TW_SAME" "1"
}


#[test]
it_keeps_a_trailing_comment_on_the_edited_line() {
    local d; d="$(_tw_dir)"
    printf 'title = "Hello"   # trailing comment\nn = 1 # count\n' > "$d/t.toml"
    assert_ok toml_set "$d/t.toml" title New
    assert_ok toml_set "$d/t.toml" n 2
    local got; _tw_bytes "$d/t.toml"; got="$_tw_b"
    rm -rf "$d"
    assert_eq "$got" $'title = "New"   # trailing comment\nn = 2 # count\n'
}

#[test]
it_edits_a_key_under_a_padded_or_commented_header_in_place() {
    local d; d="$(_tw_dir)"
    printf '[ sp ]\nk = 1\n\n[b] # the b table\nk = 1\n' > "$d/t.toml"
    assert_ok toml_set "$d/t.toml" sp.k 2
    assert_ok toml_set "$d/t.toml" b.k 3
    local got; _tw_bytes "$d/t.toml"; got="$_tw_b"
    rm -rf "$d"
    assert_eq "$got" $'[ sp ]\nk = 2\n\n[b] # the b table\nk = 3\n'
}

# --- the line comes from the reader's tree -----------------------------------
#
# A quoted key holding a dot is one segment, and a line inside a multi-line
# value is part of that value. A writer with a scanner of its own got both
# wrong: it split `a."b.c"` at the dot inside the quotes, and it took a `[t]`
# or a `k = 9` inside a string or an array for the header or the key.

#[test]
it_sets_a_quoted_key_holding_a_dot() {
    local d; d="$(_tw_dir)"
    printf '[a]\n"b.c" = 1\n' > "$d/t.toml"
    assert_ok toml_set "$d/t.toml" 'a."b.c"' 7
    local got body; got="$(toml_get "$d/t.toml" 'a."b.c"')"; _tw_bytes "$d/t.toml"; body="$_tw_b"
    rm -rf "$d"
    assert_eq "$got" "7"
    assert_eq "$body" $'[a]\n"b.c" = 7\n'
}

#[test]
it_adds_a_quoted_key_holding_a_dot_to_its_table() {
    local d; d="$(_tw_dir)"
    printf '[a]\nx = 1\n' > "$d/t.toml"
    assert_ok toml_set "$d/t.toml" 'a."b.c"' 7
    local got x; got="$(toml_get "$d/t.toml" 'a."b.c"')"; x="$(toml_get "$d/t.toml" a.x)"
    rm -rf "$d"
    assert_eq "$got" "7"
    assert_eq "$x" "1"
}

#[test]
it_unsets_a_quoted_key_holding_a_dot() {
    local d; d="$(_tw_dir)"
    printf '[a]\n"b.c" = 1\nx = 2\n' > "$d/t.toml"
    assert_ok toml_unset "$d/t.toml" 'a."b.c"'
    local body; _tw_bytes "$d/t.toml"; body="$_tw_b"
    rm -rf "$d"
    assert_eq "$body" $'[a]\nx = 2\n'
}

# The value of `s.doc` holds a header line and a key line. Setting `t.k` has
# to change the real `[t]` at the end and leave the string as it was.
_tw_ml_case() {
    local d; d="$(_tw_dir)"
    printf '%b' "$1" > "$d/t.toml"
    cp "$d/t.toml" "$d/want.toml"
    _TW_RC=0
    toml_set "$d/t.toml" t.k 6 2>/dev/null || _TW_RC=$?
    _TW_K="$(toml_get "$d/t.toml" t.k 2>&1)"
    _tw_bytes "$d/t.toml"; _TW_BODY="$_tw_b"
    rm -rf "$d"
}

#[test]
it_sets_past_a_multi_line_basic_string_holding_a_header() {
    _tw_ml_case '[s]\ndoc = """\n[t]\nk = 9\n"""\n\n[t]\nk = 5\n'
    assert_eq "$_TW_RC" "0"
    assert_eq "$_TW_K" "6"
    assert_eq "$_TW_BODY" $'[s]\ndoc = """\n[t]\nk = 9\n"""\n\n[t]\nk = 6\n'
}

#[test]
it_sets_past_a_multi_line_literal_string_holding_a_header() {
    _tw_ml_case "[s]\ndoc = '''\n[t]\nk = 9\n'''\n\n[t]\nk = 5\n"
    assert_eq "$_TW_RC" "0"
    assert_eq "$_TW_K" "6"
    assert_eq "$_TW_BODY" $'[s]\ndoc = \'\'\'\n[t]\nk = 9\n\'\'\'\n\n[t]\nk = 6\n'
}

#[test]
it_sets_past_a_multi_line_array_holding_a_key_line() {
    _tw_ml_case '[t]\nlist = [\n  "k = 9",\n]\nk = 5\n'
    assert_eq "$_TW_RC" "0"
    assert_eq "$_TW_K" "6"
    assert_eq "$_TW_BODY" $'[t]\nlist = [\n  "k = 9",\n]\nk = 6\n'
}

#[test]
it_replaces_a_multi_line_value_whole() {
    local d; d="$(_tw_dir)"
    printf '[t]\nk = """\nk = 1\n""" # note\nafter = 2\n' > "$d/t.toml"
    assert_ok toml_set "$d/t.toml" t.k v
    local body; _tw_bytes "$d/t.toml"; body="$_tw_b"
    rm -rf "$d"
    assert_eq "$body" $'[t]\nk = "v" # note\nafter = 2\n'
}

#[test]
it_unsets_past_a_multi_line_string_holding_the_same_key() {
    local d; d="$(_tw_dir)"
    printf '[s]\ndoc = """\nk = 9\n"""\nk = 5\n' > "$d/t.toml"
    assert_ok toml_unset "$d/t.toml" s.k
    local body; _tw_bytes "$d/t.toml"; body="$_tw_b"
    rm -rf "$d"
    assert_eq "$body" $'[s]\ndoc = """\nk = 9\n"""\n'
}

#[test]
it_refuses_to_write_a_file_the_reader_refuses() {
    _tw_refuse 'a = 1\na = 2\n' toml_set b 3
    assert_eq "$_TW_RC" "2"
    assert_contains "$_TW_ERR" "defined twice"
    assert_eq "$_TW_SAME" "1"
}

# --- a value that is no TOML value is a string -------------------------------
#
# The writer took any text between brackets for an array and any run of digits
# for a number, so a note that starts with `[x]` left a file no reader reads.

#[test]
it_reads_back_every_text_it_was_given() {
    local d v; d="$(_tw_dir)"
    for v in '[x] done, see [y]' '[' '[]]' '[1, 2' '["a", b]' $'[1]\nb = [2]' '[1] # c]' $'[1]\n[t]' \
        01 -007 00.5 9223372036854775808 -9223372036854775809 1.2.3 $'a\x01b\x1f\x7f' $'[\x01]' $'["\x02"]' $'\x1e'; do
        printf 'a = "x"\nb = 1\n' > "$d/t.toml"
        assert_ok toml_set "$d/t.toml" a "$v"
        assert_eq "$(toml_get "$d/t.toml" a; printf x)" "$v"$'\nx'
        assert_eq "$(toml_get "$d/t.toml" b)" "1"
    done
    rm -rf "$d"
}

#[test]
it_still_writes_numbers_bools_and_arrays_bare() {
    local d v; d="$(_tw_dir)"
    for v in 0 -0 7 -12 9223372036854775807 -9223372036854775808 0.0 1.50 -3.25 true false '[]' '[ 1, 2, ]' \
        '["a]", [true], { k = "[" }]' $'[\n  1, # one ]\n  2\n]' "['é']"; do
        : > "$d/t.toml"
        assert_ok toml_set "$d/t.toml" a "$v"
        _tw_bytes "$d/t.toml"
        assert_eq "$_tw_b" "a = $v"$'\n'
    done
    rm -rf "$d"
}

#[test]
it_escapes_a_control_character_no_reader_has_to_take_raw() {
    local d; d="$(_tw_dir)"
    toml_set "$d/t.toml" a $'\x01-\x0b-\x1b-\x7f'
    _tw_bytes "$d/t.toml"
    rm -rf "$d"
    assert_eq "$_tw_b" 'a = "\u0001-\u000B-\u001B-\u007F"'$'\n'
}

#[test]
it_spells_a_key_with_a_line_end_or_a_quote_in_it_as_toml_does() {
    local d; d="$(_tw_dir)"
    assert_ok toml_set "$d/t.toml" $'"l\ne"' 1
    assert_ok toml_set "$d/t.toml" $'"h\t\\"q".k' 2
    local p; p="$(toml_append_table "$d/t.toml" $'"r\nr"')"
    _tw_bytes "$d/t.toml"
    assert_eq "$_tw_b" $'"l\\ne" = 1\n\n["h\\t\\"q"]\nk = 2\n\n[["r\\nr"]]\n'
    assert_eq "$p" $'"r\nr".0'
    assert_ok toml_set "$d/t.toml" "$p.id" 3
    assert_eq "$(toml_get "$d/t.toml" "$p.id")" "3"
    rm -rf "$d"
}

#[test]
it_refuses_a_key_the_reader_could_not_read_back() {
    local call
    for call in toml_set toml_append_table; do
        _tw_refuse 'a = 1\n' "$call" $'"b\x1fc"' 1
        assert_eq "$_TW_RC" "2"
        assert_contains "$_TW_ERR" "separator"
        assert_eq "$_TW_SAME" "1"
    done
    # There is none to take out, and the key of the path that spelling runs into
    # is not the one asked for.
    local key
    for key in $'"a\x1fb"' $'a\x1fb' $'"a\x1eb"' $'a."b\x1fc"'; do
        _tw_refuse '[a]\nb = 1\n[a.d]\nc = 2\n' toml_unset "$key"
        assert_eq "$_TW_RC" "0"
        assert_eq "$_TW_SAME" "1"
    done
}

# --- line ends, and the mark at the head -------------------------------------

# _tw_after <content> <fn> <args...> -> `_tw_b`, the bytes of the file after
_tw_after() {
    local d fn="$2"; d="$(_tw_dir)"
    printf '%b' "$1" > "$d/t.toml"
    shift 2
    "$fn" "$d/t.toml" "$@"
    _tw_bytes "$d/t.toml"
    rm -rf "$d"
}

#[test]
it_ends_every_line_it_adds_as_the_files_lines_end() {
    _tw_after 'a = 1\r\nb = 2\r\n' toml_set t.n 9
    assert_eq "$_tw_b" $'a = 1\r\nb = 2\r\n\r\n[t]\r\nn = 9\r\n'
    _tw_after 'a = 1\r\nb = 2' toml_set t.n 9
    assert_eq "$_tw_b" $'a = 1\r\nb = 2\r\n\r\n[t]\r\nn = 9'
    _tw_after '\r\n' toml_set a 1
    assert_eq "$_tw_b" $'a = 1\r\n\r\n'
    _tw_after '[t]\r\nn = 1\r\n' toml_set a 1
    assert_eq "$_tw_b" $'a = 1\r\n[t]\r\nn = 1\r\n'
    _tw_after 'a = 1\r\nb = 2\r\n' toml_set a $'[\n1,\r\n2]'
    assert_eq "$_tw_b" $'a = [\r\n1,\r\n2]\r\nb = 2\r\n'
    # And no return where the file has none.
    _tw_after 'a = 1\nb = 2\n' toml_set a $'[\r\n1,\n2]'
    assert_eq "$_tw_b" $'a = [\n1,\n2]\nb = 2\n'
}

#[test]
it_leaves_the_line_ends_inside_a_string_of_an_array_as_they_were_given() {
    # They are the string's own, and a reader may give them as they stand.
    local v
    for v in $'["""x\ny"""]' $'["""x\r\ny"""]' $'[\n\'\'\'x\ny\'\'\']'; do
        _tw_after 'a = 1\r\nb = 2\r\n' toml_set a "$v"
        assert_eq "$_tw_b" "a = $v"$'\r\nb = 2\r\n'
        _tw_after 'a = 1\nb = 2\n' toml_set a "$v"
        assert_eq "$_tw_b" "a = $v"$'\nb = 2\n'
    done
}

#[test]
it_keeps_the_mark_of_a_file_whose_only_key_goes() {
    _tw_after '\xef\xbb\xbfa = 1\r\n' toml_unset a
    assert_eq "$_tw_b" $'\xef\xbb\xbf'
    _tw_after '\xef\xbb\xbf' toml_set a 1
    assert_eq "$_tw_b" $'\xef\xbb\xbfa = 1\n'
}

# --- a link stays a link -----------------------------------------------------

#[test]
it_writes_the_file_a_link_leads_to_and_leaves_the_link() {
    local d; d="$(_tw_dir)"
    mkdir "$d/real" "$d/links"
    printf '[[r]]\nid = "a"\n' > "$d/real/x.toml"
    ln -s ../real/x.toml "$d/links/one.toml"
    ln -s "$d/links/one.toml" "$d/two.toml"
    assert_ok toml_set "$d/two.toml" k 1
    assert_ok toml_row_set "$d/two.toml" r id a n 2
    assert_ok toml_append_table "$d/links/one.toml" r
    assert_ok toml_unset "$d/links/one.toml" k
    ( cd "$d/links" && toml_set one.toml k 3 )
    _tw_bytes "$d/real/x.toml"
    assert_eq "$_tw_b" $'k = 3\n[[r]]\nid = "a"\nn = 2\n\n[[r]]\n'
    assert_ok test -L "$d/two.toml"
    assert_ok test -L "$d/links/one.toml"
    assert_eq "$(ls "$d/real" "$d/links" | tr '\n' ' ')" "$d/links: one.toml  $d/real: x.toml "
    rm -rf "$d"
}

#[test]
it_makes_the_file_a_link_names_and_does_not_have() {
    local d; d="$(_tw_dir)"
    ln -s new.toml "$d/l.toml"
    assert_ok toml_set "$d/l.toml" a 1
    assert_ok test -L "$d/l.toml"
    _tw_bytes "$d/new.toml"
    assert_eq "$_tw_b" $'a = 1\n'
    ln -s round.toml "$d/round.toml"
    assert_fails toml_set "$d/round.toml" a 1
    assert_ok test -L "$d/round.toml"
    rm -rf "$d"
}
