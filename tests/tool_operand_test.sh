#!/usr/bin/env bash
# Tests for what the text, toml, priv and extern modules hand to the tools
# under them.
#
# A file name, a pattern, a url or a ref a caller gives is an operand, never
# an option: a file named `-n` is a file, `-` is not standard input, `x=y` is
# not an `awk` assignment, a pattern that begins with `-` is a pattern, and a
# url that begins with `--upload-pack=` runs nothing.

use deps text toml toml::write priv extern test

_to_dir() {
    local d; d="$(mktemp -d "${TMPDIR:-/tmp}/nutshell-operand.XXXXXX")" || return 1
    printf '%s' "$d"
}

# Every file name a tool would read as something else.
_TO_NAMES=(-n - x=y)

# The line operations and the simple ones, on a file of the given name in the
# current directory.
_to_lines() {
    local n="$1" at="$2"
    printf 'one\ntwo\n\n# three\nthree\n' > "$n"
    assert_eq "$(text_head "$n" 1 2>&1)" "one" "$at text_head"
    assert_eq "$(text_tail "$n" 1 2>&1)" "three" "$at text_tail"
    assert_eq "$(text_line "$n" 2 2>&1)" "two" "$at text_line"
    assert_eq "$(text_lines "$n" 1 2 2>&1)" $'one\ntwo' "$at text_lines"
    assert_eq "$(text_between "$n" one three 2>&1)" "two" "$at text_between"
    assert_eq "$(text_remove_blank "$n" 2>&1)" $'one\ntwo\n# three\nthree' "$at text_remove_blank"
    assert_eq "$(text_remove_comments "$n" 2>&1)" $'one\ntwo\nthree' "$at text_remove_comments"
    text_prepend zero "$n" </dev/null >/dev/null 2>&1
    assert_eq "$(head -n 1 "./$n")" "zero" "$at text_prepend"
}

# The matching and replacing operations, under whatever was picked. A match
# needs `grep` or `perl`, and counting within matches `grep`; where those are
# hidden only the replacing is asked.
_to_matches() {
    local n="$1" at="$2"
    printf 'one\na-b\nthree\n' > "$n"
    if deps_has grep || deps_has perl; then
        assert_eq "$(text_grep '-b' "$n" 2>&1)" "a-b" "$at text_grep"
        assert_ok text_contains '-b' "$n"
        assert_eq "$(text_count_matches '-b' "$n" 2>&1)" "1" "$at text_count_matches"
        assert_eq "$(text_extract_transform '-b' b c "$n" 2>&1)" "a-c" "$at text_extract_transform"
    fi
    if deps_has grep; then
        assert_eq "$(text_count_in_matches a '-b' "$n" 2>&1)" "1" "$at text_count_in_matches"
    fi
    text_replace one 1 "$n" </dev/null >/dev/null 2>&1
    assert_eq "$(head -n 1 "./$n")" "1" "$at text_replace"
    text_filtered_replace three three 3 "$n" </dev/null >/dev/null 2>&1
    assert_eq "$(tail -n 1 "./$n")" "3" "$at text_filtered_replace"
}

#[test]
it_reads_a_file_by_its_name_in_every_line_operation() {
    local d n here="$PWD" hide
    d="$(_to_dir)"; cd "$d" || return 1
    for hide in "" "sed" "sed perl"; do
        deps_forget; [[ -n "$hide" ]] && deps_hide $hide
        for n in "${_TO_NAMES[@]}"; do _to_lines "$n" "[$n, hidden: ${hide:-none}]"; done
    done
    deps_forget
    cd "$here"; rm -rf "$d"
}

#[test]
it_reads_a_file_and_a_pattern_as_given_under_every_implementation() {
    local d n here="$PWD" hide
    d="$(_to_dir)"; cd "$d" || return 1
    for hide in "" "grep" "grep sed" "grep sed perl"; do
        deps_forget; [[ -n "$hide" ]] && deps_hide $hide
        for n in "${_TO_NAMES[@]}"; do _to_matches "$n" "[$n, hidden: ${hide:-none}]"; done
    done
    deps_forget
    cd "$here"; rm -rf "$d"
}

#[test]
it_writes_a_toml_file_whose_name_begins_with_a_dash() {
    local d here="$PWD" out
    d="$(_to_dir)"; cd "$d" || return 1
    printf 'a = 1\n' > -x.toml
    out="$(toml_set -x.toml a 2 2>&1)"; assert_eq "$?" "0" "$out"
    assert_eq "$(cat ./-x.toml)" "a = 2"
    assert_eq "$(ls -A)" "-x.toml" "something was left beside it"
    cd "$here"; rm -rf "$d"
}

#[test]
it_hands_back_a_file_whose_name_begins_with_a_dash() {
    [[ "$(id -u)" == 0 ]] || { skip "handing a file back needs root"; return 0; }
    local d here="$PWD" owner
    owner="$(id -un nobody 2>/dev/null)" || { skip "no user nobody here"; return 0; }
    d="$(_to_dir)"; cd "$d" || return 1
    : > -R
    priv_user() { printf "%s" "$owner"; }
    priv_return -R
    unset -f priv_user
    assert_eq "$(ls -ln ./-R | awk '{print $3}')" "$(id -u nobody)"
    cd "$here"; rm -rf "$d"
}

#[test]
it_runs_no_command_a_url_names_as_an_option() {
    local d here="$PWD"
    d="$(_to_dir)"; cd "$d" || return 1
    NUTSHELL_STORE="$d/store"; export NUTSHELL_STORE
    extern_resolve_ref "--upload-pack=touch $d/by-ls-remote;:" main >/dev/null 2>&1
    assert_fails test -e "$d/by-ls-remote"
    _extern_fetch x "--upload-pack=touch $d/by-clone;:" main "$d/out" >/dev/null 2>&1
    assert_fails test -e "$d/by-clone"
    cd "$here"; rm -rf "$d"
}

#[test]
it_takes_a_commit_or_ref_that_begins_with_a_dash_as_no_option() {
    local d here="$PWD" m
    d="$(_to_dir)"; cd "$d" || return 1
    git init --quiet r && git -C r -c user.email=t@example.com -c user.name=t commit --quiet --allow-empty -m x
    git clone --quiet r m; m="$d/m"
    _extern_lay_out x "$m" "$d/r" "--upload-pack=touch $d/by-fetch;:" "$d/w" >/dev/null 2>&1
    assert_fails test -e "$d/by-fetch"
    _extern_lay_out x "$m" "$d/r" "--orphan=y" "$d/w2" >/dev/null 2>&1
    assert_fails test -e "$d/w2"
    assert_eq "$(_extern_ref_commit "$m" "--all" 2>&1 | wc -l | tr -d ' ')" "1" "a ref read as an option"
    cd "$here"; rm -rf "$d"
}

#[test]
# A ref no shallow clone can take by name, a commit, is checked out after a
# whole clone, and one that begins with `-` is refused with the clone taken away.
it_fetches_at_a_commit_and_refuses_a_ref_that_begins_with_a_dash() {
    local d here="$PWD" sha
    d="$(_to_dir)"; cd "$d" || return 1
    git init --quiet r
    git -C r -c user.email=t@example.com -c user.name=t commit --quiet --allow-empty -m one
    sha="$(git -C r rev-parse HEAD)"
    git -C r -c user.email=t@example.com -c user.name=t commit --quiet --allow-empty -m two
    _extern_fetch x "file://$d/r" "$sha" "$d/at" >/dev/null 2>&1
    assert_eq "$(git -C "$d/at" rev-parse HEAD 2>&1)" "$sha"
    assert_fails _extern_fetch x "file://$d/r" "--orphan=y" "$d/dash"
    assert_fails test -e "$d/dash"
    cd "$here"; rm -rf "$d"
}

#[test]
# The readers of a whole file read a name that begins with `-`, and `-` itself,
# as that file.
it_reads_a_json_or_script_file_whose_name_begins_with_a_dash() {
    use json check-runner
    local d here="$PWD" n
    d="$(_to_dir)"; cd "$d" || return 1
    for n in -n -; do
        printf '{"a":1}\n' > "$n"
        assert_eq "$(json_read "$n" </dev/null 2>&1)" '{"a":1}' "[$n] json_read"
        printf '#[pub]\nf() {\n    :\n}\n\n# c\n' > "$n"
        assert_eq "$(extract_functions "$n" </dev/null 2>&1)" "f" "[$n] extract_functions"
        assert_eq "$(count_code_lines "$n" </dev/null 2>&1)" "3" "[$n] count_code_lines"
        assert_ok has_annotation "$n" f '#[pub]' </dev/null
    done
    cd "$here"; rm -rf "$d"
}
