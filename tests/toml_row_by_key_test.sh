#!/usr/bin/env bash
# Tests for `toml::rows`: the row of an array of tables whose key holds a value,
# one field of it read, and one field set.
#
# The rows are found by a walk over the lines, and the cases that matter are the
# ones a line scan gets wrong: a header, a key and the value itself inside a
# string of another row. An edit is held to the bytes: what stands before the row
# and after it is cut out of the file as it was and compared with the file as it
# is, so a line end that moved is a failure as much as a lost comment is.

use toml toml::rows toml::write test

_rk_dir() { mktemp -d; }

# Four rows. The second holds, inside strings and an array, a header, a key and a
# value that belong to other rows; the first and the last stand at the ends of
# the file, and the last line has no line end.
_rk_file() {
    cat > "$1" <<'EOF'
[[task]] # the first
id = "T-1"
note = "one"
[[task]]
# id = "T-1" is not this one
id = "T-2" # keep me
title = "about id = \"T-3\" and [[task]]"
note = """
[[task]]
id = "T-3"
note = "not a row"
"""
other = '''
id = "T-4"'''
list = [
  "a", # [[task]]
  "]",
]

  [[ task ]]
  "id"   =   'T-3'
  note = 'three'

[task.sub]
id = "T-9"
k = 1

[[task]]
id = "T-4"
note = "four"   # the last
EOF
    # No line end after the last line.
    printf '%s' "$(cat "$1")" > "$1.cut" && mv "$1.cut" "$1"
}

# _rk_bytes <file> -> `_rk_b`, every byte of it, the last line ends too
_rk_bytes() { _rk_b=""; IFS= read -r -d '' _rk_b < "$1" || true; }

# _rk_set <id> <field> <value> -> the edit over `_rk_file`, `_RK_WAS` and `_RK_IS`
# the bytes before and after, `_RK_RC` and `_RK_ERR` what it said
_rk_set() {
    local d; d="$(_rk_dir)"
    _rk_file "$d/t.toml"
    _rk_bytes "$d/t.toml"; _RK_WAS="$_rk_b"
    _RK_RC=0
    _RK_ERR="$(toml_row_set "$d/t.toml" task id "$@" 2>&1)" || _RK_RC=$?
    _rk_bytes "$d/t.toml"; _RK_IS="$_rk_b"
    rm -rf "$d"
}

# _rk_swapped <old> <new> -> the file as it was with that one text swapped
_rk_swapped() { printf '%s' "${_RK_WAS%%"$1"*}$2${_RK_WAS#*"$1"}"; }

#[test]
it_finds_each_row_by_its_key_and_no_row_by_what_a_string_holds() {
    local d out; d="$(_rk_dir)"; _rk_file "$d/t.toml"
    local id got=""
    for id in T-1 T-2 T-3 T-4 T-9; do
        out="$(cd "$d" && toml_row_find task id "$id" t.toml)" || out="none"
        got+="$id ${out/$'\t'/ },"
    done
    rm -rf "$d"
    assert_eq "$got" "T-1 t.toml task.0,T-2 t.toml task.1,T-3 t.toml task.2,T-4 t.toml task.3,T-9 none,"
}

#[test]
it_gives_a_path_the_whole_files_reader_answers_the_same_from() {
    local d id at; d="$(_rk_dir)"; _rk_file "$d/t.toml"
    for id in T-1 T-2 T-3 T-4; do
        at="$(toml_row_find task id "$id" "$d/t.toml")"
        assert_eq "$(toml_get "$d/t.toml" "${at#*$'\t'}.id")" "$id"
        assert_eq "$(toml_row_get "$d/t.toml" task id "$id" note; printf x)" \
            "$(toml_get "$d/t.toml" "${at#*$'\t'}.note"; printf x)"
    done
    rm -rf "$d"
}

#[test]
it_finds_the_same_rows_where_there_is_no_grep_to_pick_the_lines() {
    local d with without; d="$(_rk_dir)"; _rk_file "$d/t.toml"
    printf '\n[[task]]\r\n\tid\t=\t"T-5"\r\n[task.a.b]\r\nid = "T-1"\r\n' >> "$d/t.toml"
    _rk_all() { local id; for id in T-1 T-2 T-3 T-4 T-5 T-9; do toml_row_find task id "$id" "$1" || printf 'none\n'; done; }
    with="$(_rk_all "$d/t.toml")"
    without="$(grep() { return 127; }; _rk_all "$d/t.toml")"
    rm -rf "$d"
    assert_eq "${with//"$d/"/}" $'t.toml\ttask.0\nt.toml\ttask.1\nt.toml\ttask.2\nt.toml\ttask.3\nt.toml\ttask.4\nnone'
    assert_eq "$without" "$with"
}

#[test]
it_answers_without_reading_the_whole_file() {
    # A fault in another row is the witness: the reader of the whole file refuses
    # it, and a row that stands apart from it is still found, read and set.
    local d rc=0; d="$(_rk_dir)"
    printf '[[t]]\nid = "a"\nn = 1\n[[t]]\nid = "b"\nn = 1\nn = 2\n' > "$d/t.toml"
    toml_get "$d/t.toml" t.0.n > /dev/null 2>&1 || rc=$?
    assert_eq "$rc" "2" "the file is one the reader refuses"
    assert_eq "$(toml_row_get "$d/t.toml" t id a n)" "1"
    assert_ok toml_row_set "$d/t.toml" t id a n 7
    _rk_bytes "$d/t.toml"
    assert_eq "$_rk_b" $'[[t]]\nid = "a"\nn = 7\n[[t]]\nid = "b"\nn = 1\nn = 2\n'
    rm -rf "$d"
}

#[test]
it_names_the_line_of_the_file_where_the_row_asked_for_is_not_toml() {
    local d rc=0 err; d="$(_rk_dir)"
    printf '[[t]]\nid = "a"\n[[t]]\nid = "b"\nn = 1\nn = 2\n' > "$d/t.toml"
    err="$(toml_row_find t id b "$d/t.toml" 2>&1)" || rc=$?
    rm -rf "$d"
    assert_eq "$rc" "2"
    assert_contains "$err" "t.toml:6: key n defined twice"
}

#[test]
it_finds_a_value_however_the_row_spells_it() {
    local d got; d="$(_rk_dir)"
    printf '[[r]]\nid = "\\u0054-1"\n[[r]]\nid = """\nT-1"""\n[[r]]\nid = 0xFF\n[[r]]\n"i\\u0064" = "T-1"\n[[r]]\nid.x = "T-1"\n' > "$d/t.toml"
    got="$(cd "$d" && toml_row_find r id T-1 t.toml; toml_row_find r id 255 t.toml)"
    rm -rf "$d"
    assert_eq "$got" $'t.toml\tr.0\nt.toml\tr.1\nt.toml\tr.3\nt.toml\tr.2'
}

#[test]
it_names_the_file_of_many_that_has_the_row_in_the_order_given() {
    local d got rc=0; d="$(_rk_dir)"
    printf '[[r]]\nid = "x"\n' > "$d/a.toml"
    printf '[[r]]\nid = "y"\n[[r]]\nid = "x"\n' > "$d/b.toml"
    printf 'r = "x"\n' > "$d/c.toml"
    got="$(cd "$d" && toml_row_find r id x b.toml gone.toml c.toml a.toml)"
    (cd "$d" && toml_row_find r id nobody a.toml b.toml c.toml) || rc=$?
    rm -rf "$d"
    assert_eq "$got" $'b.toml\tr.1\na.toml\tr.0'
    assert_eq "$rc" "1"
}

#[test]
it_reads_the_whole_file_where_the_lines_cannot_say_which_row_is_which() {
    local d; d="$(_rk_dir)"
    # An array under a table, one under a row, a table that stands apart from
    # its row, and an array that is a value and has no row.
    printf '[a]\nx = 1\n[[a.r]]\nid = "p"\n[[a.r]]\nid = "q"\n' > "$d/deep.toml"
    printf '[[o]]\n[[o.r]]\nid = "p"\n[[o]]\n[[o.r]]\nid = "q"\n' > "$d/nested.toml"
    printf '[[r]]\nid = "p"\n[z]\nk = 1\n[r.sub]\nk = 2\n' > "$d/apart.toml"
    printf 'r = [ { id = "p" } ]\n' > "$d/value.toml"
    local got rc=0
    got="$(cd "$d" && toml_row_find a.r id q deep.toml; toml_row_find o.1.r id q nested.toml; toml_row_get apart.toml r id p sub.k)"
    toml_row_find r id p "$d/value.toml" || rc=$?
    toml_row_set "$d/apart.toml" r id p sub.k 3
    toml_row_set "$d/deep.toml" a.r id q n 5
    local apart deep
    _rk_bytes "$d/apart.toml"; apart="$_rk_b"
    _rk_bytes "$d/deep.toml"; deep="$_rk_b"
    rm -rf "$d"
    assert_eq "$got" $'deep.toml\ta.r.1\nnested.toml\to.1.r.0\n2'
    assert_eq "$rc" "1"
    assert_eq "$apart" $'[[r]]\nid = "p"\n[z]\nk = 1\n[r.sub]\nk = 3\n'
    assert_eq "$deep" $'[a]\nx = 1\n[[a.r]]\nid = "p"\n[[a.r]]\nid = "q"\nn = 5\n'
}

#[test]
it_sets_a_field_of_the_first_row_and_no_other_byte() {
    _rk_set T-1 note 'a "new" one'
    assert_eq "$_RK_RC$_RK_ERR" "0"
    assert_eq "$_RK_IS" "$(_rk_swapped 'note = "one"' 'note = "a \"new\" one"')"
}

#[test]
it_sets_a_field_of_the_last_row_and_leaves_its_comment_and_the_missing_line_end() {
    _rk_set T-4 note changed
    assert_eq "$_RK_RC$_RK_ERR" "0"
    assert_eq "$_RK_IS" "$(_rk_swapped 'note = "four"' 'note = "changed"')"
}

#[test]
it_sets_a_field_over_every_line_its_string_spans() {
    _rk_set T-2 note short
    assert_eq "$_RK_RC$_RK_ERR" "0"
    assert_eq "$_RK_IS" "$(_rk_swapped $'note = """\n[[task]]\nid = "T-3"\nnote = "not a row"\n"""' 'note = "short"')"
}

#[test]
it_sets_the_field_of_a_row_whose_key_another_rows_string_repeats() {
    _rk_set T-3 note 3
    assert_eq "$_RK_RC$_RK_ERR" "0"
    assert_eq "$_RK_IS" "$(_rk_swapped "note = 'three'" 'note = 3')"
}

#[test]
it_adds_a_field_after_the_rows_last_key_and_above_the_tables_under_it() {
    _rk_set T-3 done true
    assert_eq "$_RK_RC$_RK_ERR" "0"
    assert_eq "$_RK_IS" "$(_rk_swapped $'note = \'three\'\n' $'note = \'three\'\ndone = true\n')"
}

#[test]
it_sets_a_field_of_a_table_under_the_row() {
    _rk_set T-3 sub.k 2
    assert_eq "$_RK_RC$_RK_ERR" "0"
    assert_eq "$_RK_IS" "$(_rk_swapped 'k = 1' 'k = 2')"
}

#[test]
it_keeps_the_blank_lines_and_carriage_returns_at_the_end_of_the_file() {
    local d; d="$(_rk_dir)"
    printf '\xef\xbb\xbf[[r]]\r\nid = "a"\r\n\r\n[[r]]\r\nid = "b"\r\n\r\n\r\n' > "$d/t.toml"
    toml_row_set "$d/t.toml" r id b n 1
    toml_row_set "$d/t.toml" r id a n 2
    _rk_bytes "$d/t.toml"
    rm -rf "$d"
    assert_eq "$_rk_b" $'\xef\xbb\xbf[[r]]\r\nid = "a"\r\nn = 2\r\n\r\n[[r]]\r\nid = "b"\r\nn = 1\r\n\r\n\r\n'
}

#[test]
it_refuses_two_rows_that_hold_the_value_and_names_both() {
    local d rc=0 err; d="$(_rk_dir)"
    printf '[[r]]\nid = "a"\n[[r]]\nid = "b"\n[[r]]\nid = "a"\n' > "$d/t.toml"
    err="$(toml_row_set "$d/t.toml" r id a n 1 2>&1)" || rc=$?
    _rk_bytes "$d/t.toml"; local body="$_rk_b"
    rm -rf "$d"
    assert_eq "$rc" "2"
    assert_contains "$err" "2 rows of [[r]] have id = a: 0 2"
    assert_eq "$body" $'[[r]]\nid = "a"\n[[r]]\nid = "b"\n[[r]]\nid = "a"\n'
}

#[test]
it_says_a_row_or_a_field_is_not_there_and_leaves_the_file() {
    _rk_set T-7 note x
    assert_eq "$_RK_RC" "1"
    assert_eq "$_RK_IS" "$_RK_WAS"
    local d rc=0; d="$(_rk_dir)"; _rk_file "$d/t.toml"
    toml_row_get "$d/t.toml" task id T-1 title || rc=$?
    rm -rf "$d"
    assert_eq "$rc" "1"
}

#[test]
it_refuses_what_one_line_cannot_change_by_the_rows_place_in_the_file() {
    _rk_set T-4 new.k 1
    assert_eq "$_RK_RC" "2"
    assert_contains "$_RK_ERR" "cannot set task.3.new.k"
    assert_eq "$_RK_IS" "$_RK_WAS"
}

#[test]
it_sets_a_text_in_brackets_that_is_no_array_as_a_string() {
    _rk_set T-4 note '[x] done, see [y]'
    assert_eq "$_RK_RC$_RK_ERR" "0"
    assert_eq "$_RK_IS" "$(_rk_swapped 'note = "four"' 'note = "[x] done, see [y]"')"
}

#[test]
it_leaves_no_tree_a_later_read_of_the_file_would_take_for_its_own() {
    local d; d="$(_rk_dir)"; _rk_file "$d/t.toml"
    toml_get "$d/t.toml" task.3.id > /dev/null
    toml_row_get "$d/t.toml" task id T-3 note > /dev/null
    toml_get "$d/t.toml" task.3.id > "$d/out"
    assert_eq "$(cat "$d/out")" "T-4"
    rm -rf "$d"
}

#[test]
it_keeps_the_mode_and_the_missing_last_line_end_of_a_file_any_write_edits() {
    local d; d="$(_rk_dir)"
    printf 'a = 1\nb = 2' > "$d/t.toml"
    chmod 640 "$d/t.toml"
    toml_set "$d/t.toml" a 3
    _rk_bytes "$d/t.toml"
    local mode; mode="$(ls -l "$d/t.toml")"
    toml_unset "$d/t.toml" a
    local after; after="$(cat "$d/t.toml"; printf x)"
    rm -rf "$d"
    assert_eq "$_rk_b" $'a = 3\nb = 2'
    assert_eq "${mode:0:10}" "-rw-r-----"
    assert_eq "$after" "b = 2x"
}

# _rk_strict <script> [<IFS>] -> what a shell of its own prints where the script
# runs under `set -euo pipefail` in a directory with two files of rows, and `end`
# where it got to its last line
_rk_strict() {
    local d; d="$(_rk_dir)"
    printf '[[r]]\nid = "a"\nn = 1\n' > "$d/a.toml"
    printf '[[r]]\nid = "b"\nn = 2\n' > "$d/b.toml"
    printf 'id = "b"\n' > "$d/c.toml"
    ( cd "$d" && bash -c '. "$1/init" || exit 1; use toml toml::find toml::rows toml::write
        set -euo pipefail; [[ -z "$3" ]] || IFS="$3"; eval "$2"; echo end' _ "$NUTSHELL_ROOT" "$1" "${2:-}" 2>&1 )
    rm -rf "$d"
}

#[test]
it_edits_a_file_for_a_caller_that_stops_at_the_first_failure() {
    assert_eq "$(_rk_strict 'toml_set c.toml k v; cat c.toml')" $'id = "b"\nk = "v"\nend'
    assert_eq "$(_rk_strict 'toml_unset b.toml r.0.n; cat b.toml')" $'[[r]]\nid = "b"\nend'
    assert_eq "$(_rk_strict 'toml_append_table a.toml r')" $'r.1\nend'
    assert_eq "$(_rk_strict 'toml_row_set a.toml r id a n 5; toml_row_get a.toml r id a n')" $'5\nend'
}

#[test]
it_looks_past_a_file_with_no_match_for_a_caller_that_stops_at_the_first_failure() {
    assert_eq "$(_rk_strict 'toml_row_find r id b a.toml b.toml')" $'b.toml\tr.0\nend'
    assert_eq "$(_rk_strict 'toml_find id b a.toml c.toml')" $'c.toml\nend'
}

#[test]
it_finds_and_sets_a_row_whatever_the_callers_IFS_is() {
    local ifs
    for ifs in , 0123 r; do
        assert_eq "$(_rk_strict 'toml_row_set b.toml r id b n 5; toml_row_find r id b a.toml b.toml; toml_row_get b.toml r id b n; toml_set c.toml id z; toml_unset c.toml id' "$ifs")" \
            $'b.toml\tr.0\n5\nend' "IFS=${ifs}"
    done
}

#[test]
it_counts_the_rows_past_a_byte_the_callers_locale_cannot_read() {
    local d got; d="$(_rk_dir)"
    printf '[[t]]\nid = "a"\n[["t"]] # \xe9\nid = "b"\n[[t]]\nid = "c"\n' > "$d/t.toml"
    got="$(unset LC_ALL; LANG=C.UTF-8 bash -c '. "$1/init"; use toml::rows; toml_row_find t id c "$2"' _ "$NUTSHELL_ROOT" "$d/t.toml")"
    rm -rf "$d"
    assert_eq "${got#*$'\t'}" "t.2"
}

#[test]
it_ends_the_line_above_a_last_key_it_takes_out_and_keeps_a_read_only_mode() {
    local d; d="$(_rk_dir)"
    printf 'a = 1\nb = 2' > "$d/t.toml"
    chmod 444 "$d/t.toml"
    toml_unset "$d/t.toml" b
    _rk_bytes "$d/t.toml"
    local mode; mode="$(ls -l "$d/t.toml")"
    rm -rf "$d"
    assert_eq "$_rk_b" $'a = 1\n'
    assert_eq "${mode:0:10}" "-r--r--r--"
}

#[test]
it_sets_a_text_that_is_no_array_where_it_read_the_whole_file_too() {
    local d n; d="$(_rk_dir)"
    printf '[[x.r]]\nid = "a"\nn = 1' > "$d/t.toml"
    # In one shell, so the tree the edit left is the one a read after it would take.
    toml_row_set "$d/t.toml" x.r id a n '[oops]'
    toml_get "$d/t.toml" x.r.0.n > "$d/n"
    _rk_bytes "$d/t.toml"
    n="$(cat "$d/n")"
    rm -rf "$d"
    assert_eq "$n" "[oops]"
    assert_eq "$_rk_b" $'[[x.r]]\nid = "a"\nn = "[oops]"'
}

#[test]
it_adds_past_line_ten_whatever_the_callers_IFS_is() {
    local ifs want got
    local s='for i in 1 2 3 4 5 6 7 8 9 10 11 12; do printf "k%s = 1\n" "$i"; done > l.toml
        printf "[[r]]\nx = 1\n[z]\ny = 1\n" >> l.toml
        toml_set l.toml new 1; toml_append_table l.toml r; toml_unset l.toml k11; cat l.toml'
    want="$(_rk_strict "$s")"
    assert_contains "$want" $'k12 = 1\nnew = 1\n[[r]]'
    for ifs in 1 2 0123456789 ,; do
        got="$(_rk_strict "$s" "$ifs")"
        assert_eq "$got" "$want" "IFS=${ifs}"
    done
}

#[test]
it_ends_a_last_line_the_way_the_lines_above_it_end() {
    local d; d="$(_rk_dir)"
    printf '[[r]]\r\nid = "b"' > "$d/t.toml"
    printf 'a = 1\r\nb = 2' > "$d/u.toml"
    toml_row_set "$d/t.toml" r id b n 1
    toml_set "$d/u.toml" c 3
    _rk_bytes "$d/t.toml"; local t="$_rk_b"
    _rk_bytes "$d/u.toml"
    rm -rf "$d"
    assert_eq "$t" $'[[r]]\r\nid = "b"\r\nn = 1'
    assert_eq "$_rk_b" $'a = 1\r\nb = 2\r\nc = 3'
}

#[test]
it_keeps_the_mark_at_the_head_of_a_file_whose_first_key_goes() {
    local d; d="$(_rk_dir)"
    printf '\xef\xbb\xbfa = 1\nb = 2\n' > "$d/t.toml"
    toml_unset "$d/t.toml" a
    _rk_bytes "$d/t.toml"
    rm -rf "$d"
    assert_eq "$_rk_b" $'\xef\xbb\xbfb = 2\n'
}

#[test]
it_writes_for_a_caller_that_lets_no_redirection_overwrite_a_file() {
    assert_eq "$(_rk_strict 'set -o noclobber; toml_set c.toml id z; cat c.toml')" $'id = "z"\nend'
}

#[test]
it_matches_no_row_by_a_key_with_a_separator_in_it() {
    # The separator joins the steps of a path, so `q\x1fs` read as `s` of the
    # table `q` under the row, and the row was written.
    local d rc=0 file; d="$(_rk_dir)"
    for file in '[[p.r]]\nid = 1\n[p.r.q]\ns = 2\n' '[[r]]\nid = 1\n[r.q]\ns = 2\n'; do
        printf "$file" > "$d/t.toml"; cp "$d/t.toml" "$d/was"
        rc=0; toml_row_set "$d/t.toml" "$([[ "$file" == *p.r* ]] && echo p.r || echo r)" $'q\x1fs' 2 id 9 || rc=$?
        assert_eq "$rc" "1"
        assert_ok cmp "$d/t.toml" "$d/was"
    done
    rm -rf "$d"
}

# _tra_same <file text> <array> <fields...> -> the file after `toml_row_append`, and
# whether it is what `toml_append_table` and a `toml_set` a field leave of the same
_tra_both() {
    local d text="$1" array="$2" at one two; shift 2
    d="$(mktemp -d)"
    printf '%b' "$text" > "$d/one.toml"; cp "$d/one.toml" "$d/two.toml"
    one="$(toml_row_append "$d/one.toml" "$array" "$@")"
    two="$(toml_append_table "$d/two.toml" "$array")"
    at="$two"
    while (( $# )); do toml_set "$d/two.toml" "$at.$1" "$2" || at=refused; shift 2; done
    _TRA_AT="$one|$two"
    _TRA_ONE="$(cat "$d/one.toml"; printf .)" _TRA_TWO="$(cat "$d/two.toml"; printf .)"
    rm -rf "$d"
}

#[test]
it_appends_a_row_with_its_fields_as_a_table_and_a_write_for_each_would() {
    local text name
    while IFS='|' read -r name text; do
        [[ -n "$name" ]] || continue
        _tra_both "$text" task id T-9 n 42 done false note $'two\n"lines"' tags '["a", "b"]' odd "a '''b"
        assert_eq "${_TRA_AT%|*}" "${_TRA_AT#*|}" "$name, the path"
        assert_eq "$_TRA_ONE" "$_TRA_TWO" "$name"
    done <<'CASES'
an empty file|
no such array|a = 1\n[b]\nc = 2\n
one row|[[task]]\nid = "T-1"\n
rows at the end|x = 1\n\n[[task]]\nid = "T-1"\n\n[[task]]\nid = "T-2" # c\n
rows and then a table|[[task]]\nid = "T-1"\n\n# about b\n[b]\nc = 2\n
a table under the last row|[[task]]\nid = "T-1"\n[task.more]\nk = 1\n\n[b]\nc = 2\n
a comment and blanks after the last|[[task]]\nid = "T-1"\n\n# the end\n\n
a last line with no end|[[task]]\nid = "T-1"
a string over lines at the end|[[task]]\nid = """\n# not one\n\n"""\n[b]\n
an array over lines at the end|[[task]]\nid = [\n  1, # one\n\n]\n[b]\n
a string that ends as a comment looks|[[task]]\nid = 1\nnote = """\nx\n# end"""\n\n# about b\n[b]\nc = 1\n
a literal one that does|[[task]]\nid = 1\nnote = '''\nx\n# end'''\n[b]\nc = 1\n
one under the last row|[[task]]\nid = 1\n[task.sub]\nnote = """\nx\n# end"""\n[b]\nc = 1\n
one of the row before the last|[[task]]\nnote = """\n# end"""\n[[task]]\nid = 2\n# c\n[b]\nd = """\n# end"""\n
one at the end of the file|[[task]]\nnote = """\n# end"""\n
lines ended as on Windows|[[task]]\r\nid = "T-1"\r\n[b]\r\nc = 1\r\n
a mark at the head|\xef\xbb\xbf[[task]]\nid = "T-1"\n
a header in a string|note = """\n[[task]]\n"""\n[[task]]\nid = 1\n
CASES
}

#[test]
it_appends_a_row_to_an_array_named_by_a_path_as_well() {
    _tra_both '[a]\nb = 1\n[[a.rows]]\nid = 1\n[c]\n' a.rows id 2
    assert_eq "$_TRA_AT" "a.rows.1|a.rows.1"
    assert_eq "$_TRA_ONE" "$_TRA_TWO"
}

#[test]
it_refuses_a_row_it_cannot_write_with_the_file_as_it_was() {
    local d out rc args; d="$(mktemp -d)"
    while IFS='|' read -r text args out; do
        [[ -n "$args" ]] || continue
        printf '%b' "$text" > "$d/f.toml"
        rc=0
        # shellcheck disable=SC2086
        got="$(toml_row_append "$d/f.toml" $args 2>&1)" || rc=$?
        assert_eq "$rc" "2" "$args"
        assert_contains "$got" "$out" "$args"
        assert_eq "$(cat "$d/f.toml"; printf .)" "$(printf '%b' "$text"; printf .)" "$args, the file"
    done <<'CASES'
[[t]]\nid = 1\n|t id 2 id 3|defined twice
[[t]]\nid = 1\n|t id|has no value
[t]\nid = 1\n|t id 2|not an array of tables
t = 1\n|t id 2|not an array of tables
t = [1]\n|t id 2|not an array of tables
CASES
    # No fields, a file that is not there and one key with a dot in it.
    assert_eq "$(toml_row_append "$d/new.toml" t a.b 1) $(toml_row_append "$d/new.toml" t)" "t.0 t.1"
    assert_eq "$(cat "$d/new.toml")" $'[[t]]\n"a.b" = 1\n\n[[t]]'
    rm -rf "$d"
}

#[test]
it_appends_to_many_rows_without_reading_each() {
    local d t0; d="$(mktemp -d)"
    { local i; for i in {1..6000}; do printf '[[task]]\nid = "T-%s"\nnote = "some words on it"\nstate = "open"\n\n' "$i"; done; } > "$d/f.toml"
    # A parse of the whole file says so.
    t0="$(eval "$(declare -f _toml_open | sed '1s/.*/_tra_open()/')"; _toml_open() { printf 'opened '; _tra_open "$@"; }; toml_row_append "$d/f.toml" task id T-x)"
    assert_eq "$t0" "task.6000"
    assert_eq "$(tail -n 4 "$d/f.toml")" $'state = "open"\n\n[[task]]\nid = "T-x"'
    rm -rf "$d"
}

# _rk_meanwhile <function> <file> <text> -> the function made to leave that text in the
# file once, after it has done its own work: another's write in the middle of an edit
_rk_meanwhile() {
    eval "$(declare -f "$1" | sed '1s/.*/_rk_own()/')"
    _RK_THEIRS="$3" _RK_FILE="$2" _RK_ROUNDS=0
    eval "$1() { _rk_own \"\$@\" || return \$?; (( _RK_ROUNDS++ )) || printf '%b' \"\$_RK_THEIRS\" > \"\$_RK_FILE\"; }"
}

#[test]
it_puts_a_row_in_what_another_wrote_while_its_place_was_looked_for() {
    # Put where its place had been it was inside a string of theirs, and put in the
    # file as it was read first it took their write away.
    local d name theirs want at; d="$(mktemp -d)"
    while IFS='|' read -r name theirs at want; do
        [[ -n "$name" ]] || continue
        printf '[[t]]\nid = 1\n[b]\nc = 1\n' > "$d/f.toml"
        (
            _rk_meanwhile _trw_scan "$d/f.toml" "$theirs"
            toml_row_append "$d/f.toml" t id 2 > "$d/at" || fail "$name, the append"
            assert_eq "$(cat "$d/at") after $_RK_ROUNDS" "$at after 2" "$name"
        ) || return 1
        assert_eq "$(cat "$d/f.toml"; printf .)" "$(printf '%b' "$want"; printf .)" "$name"
        assert_eq "$(ls "$d")" $'at\nf.toml' "$name, and no draft is left"
    done <<'CASES'
a string above|s = """\none\ntwo\nthree"""\n[[t]]\nid = 1\n|t.1|s = """\none\ntwo\nthree"""\n[[t]]\nid = 1\n\n[[t]]\nid = 2\n
a row of theirs|[[t]]\nid = 1\n\n[[t]]\nid = 8\n[b]\nc = 1\n|t.2|[[t]]\nid = 1\n\n[[t]]\nid = 8\n\n[[t]]\nid = 2\n[b]\nc = 1\n
the row taken away|[b]\nc = 1\n|t.0|[b]\nc = 1\n\n[[t]]\nid = 2\n
CASES
    rm -rf "$d"
}

#[test]
it_sets_a_field_in_what_another_wrote_while_the_row_was_looked_for() {
    local d name array theirs want rc; d="$(mktemp -d)"
    while IFS='|' read -r name array theirs rc want; do
        [[ -n "$name" ]] || continue
        printf "[[$array]]\nid = 1\nn = 1\n" > "$d/f.toml"
        (
            _rk_meanwhile _trw_rows "$d/f.toml" "$theirs"
            toml_row_set "$d/f.toml" "$array" id 1 n 5
            assert_eq "$?" "$rc" "$name"
        ) || return 1
        assert_eq "$(cat "$d/f.toml"; printf .)" "$(printf '%b' "$want"; printf .)" "$name"
    done <<'CASES'
a row above|t|[[t]]\nid = 0\n[[t]]\nid = 1\nn = 2\nk = 3\n|0|[[t]]\nid = 0\n[[t]]\nid = 1\nn = 5\nk = 3\n
the row taken away|t|[[t]]\nid = 0\n|1|[[t]]\nid = 0\n
one named by a path|a.t|[[a.t]]\nid = 0\n[[a.t]]\nid = 1\nn = 2\n|0|[[a.t]]\nid = 0\n[[a.t]]\nid = 1\nn = 5\n
CASES
    rm -rf "$d"
}

#[test]
it_gives_up_on_a_file_that_never_stops_changing_and_leaves_it() {
    local d call; d="$(mktemp -d)"
    for call in 'toml_row_append f.toml t id 2' 'toml_row_set f.toml t id 1 n 5'; do
        printf '[[t]]\nid = 1\n' > "$d/f.toml"
        (
            CDPATH= cd -- "$d" || exit 1
            eval "$(declare -f _trw_scan | sed '1s/.*/_rk_own()/')"
            _trw_scan() { _rk_own "$@" || return $?; printf '# more\n' >> f.toml; }
            $call > said 2>&1
            assert_eq "$? $(cat said)" "1 toml: f.toml: not written, it changed at each of 50 tries" "$call"
        ) || return 1
        assert_eq "$(grep -vc '^# more' "$d/f.toml") $(grep -c '^# more' "$d/f.toml") $(ls "$d" | tr '\n' ' ')" "2 50 f.toml said " "$call"
    done
    rm -rf "$d"
}

#[test]
it_keeps_the_rows_of_calls_made_at_once() {
    local d i; d="$(mktemp -d)"
    { for i in {1..300}; do printf '[[t]]\nid = "r%s"\nnote = "some words"\n\n' "$i"; done; } > "$d/f.toml"
    # Each is held after its walk until the other has walked as well, so the two have
    # read the one file, and the second to write is the one that has to look again.
    (
        eval "$(declare -f _trw_scan | sed '1s/.*/_rk_own()/')"
        _trw_scan() {
            local n; _rk_own "$@" || return $?
            : > "$d/walked.$_RK_ME"
            for (( n = 0; n < 500; n++ )); do
                [[ -e "$d/walked.a" && -e "$d/walked.b" && ( "$_RK_ME" == a || -e "$d/wrote.a" ) ]] && return 0
                sleep 0.02
            done
        }
        ( _RK_ME=a; toml_row_append "$d/f.toml" t id a > "$d/at.a"; : > "$d/wrote.a" ) &
        ( _RK_ME=b; toml_row_append "$d/f.toml" t id b > "$d/at.b" ) &
        wait
    )
    assert_eq "$(cat "$d/at.a" "$d/at.b")" $'t.300\nt.301'
    assert_eq "$(toml_row_get "$d/f.toml" t id a id) $(toml_row_get "$d/f.toml" t id b id) $(grep -c '^\[\[t\]\]$' "$d/f.toml")" "a b 302"
    rm -rf "$d"
}

#[test]
it_checks_no_more_of_a_file_than_it_reads_for_a_row() {
    # As `toml_row_set`: the walk does not parse the other rows, and touches none.
    local d; d="$(mktemp -d)"
    printf '[[t]]\nid = 1\nid = 1\n' > "$d/f.toml"
    assert_eq "$(toml_row_append "$d/f.toml" t id 2)" "t.1"
    assert_eq "$(cat "$d/f.toml")" $'[[t]]\nid = 1\nid = 1\n\n[[t]]\nid = 2'
    assert_fails toml_append_table "$d/f.toml" t 2>/dev/null
    rm -rf "$d"
}
