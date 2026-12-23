#!/usr/bin/env bash
# Tests for digests and for reading somebody's list of them.
#
# The thing worth pinning is the exit codes. "There is nothing here that can
# hash" and "that file is not readable" are different facts, one about the
# machine and one about the argument, and a caller that collapses them reports
# "I could not check" as "it did not match". Comparing two digests is not here
# and is not this library's job: that is an application, and applications live
# a layer up.

use test
use hash
source "${BASH_SOURCE[0]%/*}/fixtures/hide_tools.sh"


# A machine that cannot hash: `deps` finds a tool on PATH and then in the usual
# places, so an empty PATH alone does not make one, and the tools are hidden.
_h_no_tool() { deps_hide sha256sum shasum openssl; }
_h_setup() { HROOT="$(mktemp -d)"; printf 'hello\n' > "$HROOT/f"; mkdir -p "$HROOT/empty"; }
_h_end()   { rm -rf "$HROOT"; unset HROOT; }

# What this machine says, so the expected value is not a constant this test
# would have to be right about on every platform.
_h_expect() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum < "$1" | cut -d' ' -f1
    else shasum -a 256 < "$1" | cut -d' ' -f1; fi
}

#[test]
it_hashes_a_file_to_what_the_system_tool_says() {
    _h_setup
    assert_eq "$(hash_sha256 "$HROOT/f")" "$(_h_expect "$HROOT/f")"
    _h_end
}

#[test]
it_gives_a_lowercase_hex_digest_of_the_right_length() {
    _h_setup
    local d; d="$(hash_sha256 "$HROOT/f")"
    assert_eq "${#d}" "64"
    assert_eq "$d" "$(printf '%s' "$d" | tr 'A-F' 'a-f')"
    _h_end
}

#[test]
it_separates_an_unreadable_file_from_a_machine_that_cannot_hash() {
    # The whole reason this returns three things. 1 is about the argument, 2 is
    # about the machine, and a caller that cannot tell them apart cannot decide
    # what to do about either.
    _h_setup
    hash_sha256 "$HROOT/nosuch" 2>/dev/null; assert_eq "$?" "1"
    local saved="$PATH"; PATH="$HROOT/empty"
    _h_no_tool
    hash_sha256 "$HROOT/f" 2>/dev/null; assert_eq "$?" "2"
    PATH="$saved"
    deps_forget
    _h_end
}

#[test]
it_names_a_tool_when_there_is_one_and_none_when_there_is_not() {
    _h_setup
    assert_ne "$(hash_impl)" ""
    local saved="$PATH"; PATH="$HROOT/empty"
    _h_no_tool
    assert_eq "$(hash_impl)" ""
    PATH="$saved"
    deps_forget
    _h_end
}

#[test]
it_wants_a_path() {
    assert_fails hash_sha256 ""
}

#[test]
it_reads_a_digest_out_of_a_sums_file() {
    _h_setup
    printf 'aaaa  one.tar.gz\nbbbb  two.zip\n' > "$HROOT/SUMS"
    assert_eq "$(hash_sums_get "$HROOT/SUMS" two.zip)" "bbbb"
    _h_end
}

#[test]
it_reads_the_binary_mode_form_too() {
    # `sha256sum -b` writes a star before the name, both forms are published in
    # the wild, and splitting on a fixed separator gets one of them wrong.
    _h_setup
    printf 'cccc *bin.zip\n' > "$HROOT/SUMS"
    assert_eq "$(hash_sums_get "$HROOT/SUMS" bin.zip)" "cccc"
    _h_end
}

#[test]
it_does_not_match_a_name_that_is_merely_a_suffix() {
    # `kanata.zip` must not answer for `nata.zip`, which is what matching off
    # the end of the line with a glob would have done.
    _h_setup
    printf 'dddd  kanata.zip\n' > "$HROOT/SUMS"
    assert_fails hash_sums_get "$HROOT/SUMS" nata.zip
    assert_fails hash_sums_get "$HROOT/SUMS" anata.zip
    assert_eq    "$(hash_sums_get "$HROOT/SUMS" kanata.zip)" "dddd"
    _h_end
}

#[test]
an_unlisted_name_is_an_absence_rather_than_an_error() {
    # A sums file covering three of four published files is ordinary, and the
    # fourth is unlisted rather than wrong.
    _h_setup
    printf 'eeee  one.zip\n' > "$HROOT/SUMS"
    local out; out="$(hash_sums_get "$HROOT/SUMS" other.zip 2>&1)"
    assert_fails hash_sums_get "$HROOT/SUMS" other.zip
    assert_empty "$out"
    _h_end
}

#[test]
it_skips_blank_lines_and_comments() {
    _h_setup
    printf '# a header\n\nffff  one.zip\n' > "$HROOT/SUMS"
    assert_eq "$(hash_sums_get "$HROOT/SUMS" one.zip)" "ffff"
    _h_end
}

#[test]
it_reads_a_list_off_stdin_as_well_as_off_a_file() {
    # The shape a caller has when the list arrived over the network and was
    # never written down.
    _h_setup
    assert_eq "$(printf 'gggg  a.zip\nhhhh  b.zip\n' | hash_sums_pick b.zip)" "hhhh"
    assert_empty "$(printf 'gggg  a.zip\n' | hash_sums_pick c.zip)"
    _h_end
}

#[test]
it_reads_a_file_with_no_trailing_newline() {
    # A `read` loop drops the last line without the `|| [ -n "$line" ]` guard,
    # and a sums file with no final newline is a real thing.
    _h_setup
    printf 'iiii  last.zip' > "$HROOT/SUMS"
    assert_eq "$(hash_sums_get "$HROOT/SUMS" last.zip)" "iiii"
    _h_end
}

#[test]
it_wants_both_a_file_and_a_name() {
    _h_setup
    assert_fails hash_sums_get "" one.zip
    assert_fails hash_sums_get "$HROOT/SUMS" ""
    assert_fails hash_sums_get "$HROOT/nosuch" one.zip
    _h_end
}

#[test]
the_digest_it_reads_back_is_the_digest_it_wrote() {
    # End to end, so the two halves cannot drift into disagreeing about the
    # shape of a line.
    _h_setup
    local d; d="$(hash_sha256 "$HROOT/f")"
    printf '%s  f\n' "$d" > "$HROOT/SUMS"
    assert_eq "$(hash_sums_get "$HROOT/SUMS" f)" "$d"
    _h_end
}

# The digest of a known input, as a constant.
#
# `it_hashes_a_file_to_what_the_system_tool_says` compares against `_h_expect`,
# which dispatches to the same `sha256sum` or `shasum` and cuts the same field,
# so on any machine carrying one of those it compares a computation to itself.
# It still earns its place, since it catches the argument being passed wrong,
# but it cannot catch the tool being wrong and neither could anything else here.
#
# `5891b5b5...` is sha256 of the five bytes `hello\n`, and it is a fact about
# sha256 rather than about this machine.
#[test]
it_hashes_a_known_input_to_its_known_digest() {
    _h_setup
    assert_eq "$(hash_sha256 "$HROOT/f")" \
        "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
    _h_end
}

# Each arm's own output shape, parsed.
#
# The three tools disagree about where the digest sits on the line, and
# `openssl` is the one that differs: it writes `SHA256(path)= <digest>`, so the
# arm carries its own extra `${out##* }` and nothing was entering it. `_h_expect`
# has no openssl arm either, so on a machine with `sha256sum` the openssl branch
# was dead in every run this suite has ever done.
#
# Shimmed rather than skipped where a tool is absent. A skipped arm is the same
# blind spot with a nicer name, and what is being pinned here is the parse
# rather than the tool: given exactly what each writes, the right field comes
# out.
_h_stub() {
    local name="$1" line="$2"
    mkdir -p "$HROOT/bin"
    printf '#!/bin/sh\nprintf %%s\\\\n "%s"\n' "$line" > "$HROOT/bin/$name"
    chmod +x "$HROOT/bin/$name"
    PATH="$HROOT/bin:$PATH"
    # The name goes into a global rather than being closed over. Written first
    # as `hash_impl() { printf '%s' "$name"; }`, where `name` is this
    # function's own local and is long gone by the time the body runs, so every
    # arm got an empty string and fell to the `*)` case. All three assertions
    # failed at once, which is the only reason it was visible: had one of them
    # been the whole test it would have read as the tool being absent.
    _H_STUB_IMPL="$name"
    hash_impl() { printf '%s' "$_H_STUB_IMPL"; }
}

#[test]
it_parses_the_digest_out_of_each_tools_own_output_shape() {
    local want="5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
    local saved="$PATH"

    _h_setup
    _h_stub sha256sum "${want}  ${HROOT}/f"
    assert_eq "$(hash_sha256 "$HROOT/f")" "$want"
    PATH="$saved"; unset -f hash_impl; unset _H_STUB_IMPL; _h_end

    _h_setup
    _h_stub shasum "${want}  ${HROOT}/f"
    assert_eq "$(hash_sha256 "$HROOT/f")" "$want"
    PATH="$saved"; unset -f hash_impl; unset _H_STUB_IMPL; _h_end

    # The one with the prefix, and the one that was never entered.
    _h_setup
    _h_stub openssl "SHA256(${HROOT}/f)= ${want}"
    assert_eq "$(hash_sha256 "$HROOT/f")" "$want"
    PATH="$saved"; unset -f hash_impl; unset _H_STUB_IMPL; _h_end
}

# The control for the test above, so it is not three assertions that would pass
# against any implementation. A tool writing a shape no arm knows must not come
# back looking like a digest.
#[test]
it_does_not_invent_a_digest_from_a_shape_no_arm_knows() {
    local saved="$PATH" out
    _h_setup
    _h_stub openssl "no digest on this line at all"
    # The arm has to be entered for this to mean anything. A stub that never
    # ran would also produce no digest, and an earlier draft of this test
    # passed that way while all three arms above were failing.
    assert_eq "$(hash_impl)" "openssl"
    local rc=0
    out="$(hash_sha256 "$HROOT/f" 2>/dev/null)" || rc=$?
    assert_eq "$rc|$out" "2|" "a tool that gives none is no tool"
    PATH="$saved"; unset -f hash_impl; unset _H_STUB_IMPL; _h_end
}

#[test]
it_refuses_blake3_with_status_two_where_b3sum_is_absent() {
    # About the machine, like the sha256 case, and not "the file did not match".
    _h_setup
    _hide_tools b3sum
    local out rc
    out="$(hash_blake3 "$HROOT/f" 2>&1 >/dev/null)"; rc=$?
    assert_eq "$rc" "2"
    assert_contains "$out" "b3sum"
    _h_end
}

#[test]
it_separates_an_unreadable_file_from_a_machine_without_b3sum() {
    _h_setup
    hash_blake3 "$HROOT/nosuch" 2>/dev/null; assert_eq "$?" "1"
    assert_fails hash_blake3 ""
    _h_end
}

#[test]
it_takes_the_digest_off_the_front_of_what_b3sum_prints() {
    # The plumbing only: a stand-in that prints a digest, two spaces and the
    # name, which is the shape b3sum writes. The digest it prints is what the
    # next test checks against the real tool.
    _h_setup
    mkdir -p "$HROOT/bin"
    printf '#!/bin/sh\nfor a; do f="$a"; done\nprintf "%%s  %%s\\n" af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262 "$f"\n' > "$HROOT/bin/b3sum"
    chmod +x "$HROOT/bin/b3sum"
    PATH="$HROOT/bin:$PATH"; deps_forget
    assert_eq "$(hash_blake3 "$HROOT/f")" "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262"
    _h_end
}

#[test]
it_says_b3sum_cannot_serve_when_it_prints_no_digest() {
    # A b3sum that runs and prints nothing, or no digest, gives no BLAKE3 here:
    # rc 2, a fact about the machine, as for no b3sum at all, not rc 1.
    _h_setup
    mkdir -p "$HROOT/bin"
    printf '#!/bin/sh\nexit 0\n' > "$HROOT/bin/b3sum"
    chmod +x "$HROOT/bin/b3sum"
    PATH="$HROOT/bin:$PATH"; deps_forget
    hash_blake3 "$HROOT/f" >/dev/null 2>&1; assert_eq "$?" "2" "printed nothing"
    printf '#!/bin/sh\necho "fetching b3sum"\n' > "$HROOT/bin/b3sum"
    deps_forget
    hash_blake3 "$HROOT/f" >/dev/null 2>&1; assert_eq "$?" "2" "printed no digest"
    _h_end
}

#[test]
it_says_the_input_failed_when_b3sum_refuses_it() {
    # b3sum failing on the input, a directory say, is a fact about the input:
    # rc 1, as `hash_sha256` gives, never 2, which `verify_digest` reads as
    # "this machine cannot hash".
    _h_setup
    mkdir -p "$HROOT/bin"
    printf '#!/bin/sh\necho "b3sum: Is a directory" >&2\nexit 1\n' > "$HROOT/bin/b3sum"
    chmod +x "$HROOT/bin/b3sum"
    PATH="$HROOT/bin:$PATH"; deps_forget
    hash_blake3 "$HROOT/f" >/dev/null 2>&1; assert_eq "$?" "1" "b3sum refused the input"
    _h_end
}

#[test]
it_matches_the_published_blake3_digest_of_nothing() {
    # The BLAKE3 digest of empty input, from the reference test vectors, written
    # here rather than taken from the tool under test. Where no b3sum gives a
    # digest, rc 2, there is nothing to check.
    _h_setup
    # A fresh name: `_h_setup` already holds a directory called `empty`.
    : > "$HROOT/nothing"
    local out rc=0
    out="$(hash_blake3 "$HROOT/nothing" 2>/dev/null)" || rc=$?
    if [ "$rc" -eq 2 ]; then
        _h_end
        skip "no b3sum that gives a digest on this machine"
        return 0
    fi
    assert_eq "${rc}/${out}" "0/af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262"
    _h_end
}

# --- names a tool escapes, and many files at once -----------------------------

# _h_each <function> -> the function run with each hashing tool this machine has
# as the one it finds, `sha256 <tool>` or `blake3 b3sum`
_h_each() {
    local tool ran=0
    for tool in sha256sum shasum openssl; do
        deps_has "$tool" || continue
        ran=1
        ( case "$tool" in shasum) _hide_tools sha256sum ;; openssl) _hide_tools sha256sum shasum ;; esac
          assert_eq "$(hash_impl)" "$tool"
          "$1" sha256 "$tool" )
    done
    if [ -n "$(_h_setup; hash_blake3 "$HROOT/f" 2>/dev/null; _h_end)" ]; then
        ran=1
        ( "$1" blake3 b3sum )
    fi
    [ "$ran" = 1 ] || skip "nothing on this machine hashes"
}

_h_odd_names() {
    local name plain
    _h_setup
    plain="$("hash_$1" "$HROOT/f")"
    assert_eq "${#plain}" "64"
    [ "$1" != sha256 ] || assert_eq "$plain" "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
    for name in 'a\b' 'a\\nb' $'a\nb' $'a\rb' ' lead' '*star' 'two  gaps' '\' 'a)= b' '-dash'; do
        printf 'hello\n' > "$HROOT/$name"
        assert_eq "$("hash_$1" "$HROOT/$name" 2>&1)" "$plain" "$2, [$name]"
    done
    _h_end
}

#[test]
it_hashes_a_file_whatever_is_in_its_name() { _h_each _h_odd_names; }

_h_many() {
    local call="hash_$1_files" out rc=0 name want="" a b
    _h_setup
    printf 'other\n' > "$HROOT/g"
    a="$("hash_$1" "$HROOT/f")" b="$("hash_$1" "$HROOT/g")"
    # In the order given, one given twice included.
    assert_eq "$("$call" "$HROOT/g" "$HROOT/f" "$HROOT/g")" "$b $HROOT/g"$'\n'"$a $HROOT/f"$'\n'"$b $HROOT/g" "$2"
    # Names of every kind but one with a line end.
    local -a odd=()
    for name in 'a\b' 'a\\nb' $'a\rb' ' lead' '*star' 'two  gaps' '\' 'a)= b' '-dash'; do
        printf 'hello\n' > "$HROOT/$name"; odd+=("$HROOT/$name")
        want+="$a $HROOT/$name"$'\n'
    done
    assert_eq "$("$call" "${odd[@]}" 2>&1)"$'\n' "$want" "$2, odd names"
    # What cannot be read is left out, wherever it stands, and the rest is there.
    out="$("$call" "$HROOT/no1" "$HROOT/f" "$HROOT/empty" $'x\ny' "$HROOT/g" - "$HROOT/no2" 2>"$HROOT/err")" || rc=$?
    assert_eq "$rc" "1" "$2, some left out"
    assert_eq "$out" "$a $HROOT/f"$'\n'"$b $HROOT/g" "$2, the rest"
    for name in no1 empty $'x\ny' no2; do assert_contains "$(cat "$HROOT/err")" "$name"; done
    assert_eq "$(grep -c '^\[ERROR\]' "$HROOT/err")" "5" "$2, each named once"
    rc=0; out="$("$call" "$HROOT/no1" "$HROOT/no2" 2>/dev/null)" || rc=$?
    assert_eq "$rc|$out" "1|" "$2, none can be read"
    rc=0; out="$("$call" 2>&1)" || rc=$?
    assert_eq "$rc|$out" "0|" "$2, no files"
    _h_end
}

#[test]
it_hashes_many_files_by_one_run_of_the_tool() { _h_each _h_many; }

#[test]
it_starts_the_tool_once_for_many_files() {
    deps_has sha256sum || { skip "no sha256sum on this machine"; return 0; }
    _h_setup
    mkdir -p "$HROOT/bin" "$HROOT/many"
    printf '#!/bin/sh\necho run >> "%s/runs"\nexec "%s" "$@"\n' "$HROOT" "$(deps_path sha256sum)" > "$HROOT/bin/sha256sum"
    chmod +x "$HROOT/bin/sha256sum"
    local i; for i in {1..300}; do printf '%s\n' "$i" > "$HROOT/many/$i"; done
    assert_eq "$( PATH="$HROOT/bin:$PATH"; deps_forget; hash_sha256_files "$HROOT"/many/* | wc -l | tr -d ' ' )" "300"
    assert_eq "$(grep -c run "$HROOT/runs")" "1"
    _h_end
}

#[test]
it_says_it_cannot_hash_many_files_where_no_tool_can() {
    _h_setup
    local rc=0
    ( _hide_tools sha256sum shasum openssl b3sum
      hash_sha256_files "$HROOT/f" 2>/dev/null; assert_eq "$?" "2" "sha256"
      hash_blake3_files "$HROOT/f" 2>/dev/null; assert_eq "$?" "2" "blake3" )
    # One that runs and gives no digest cannot either.
    mkdir -p "$HROOT/bin"
    printf '#!/bin/sh\necho "fetching b3sum"\n' > "$HROOT/bin/b3sum"; chmod +x "$HROOT/bin/b3sum"
    ( PATH="$HROOT/bin:$PATH"; deps_forget; hash_blake3_files "$HROOT/f" >/dev/null 2>&1; assert_eq "$?" "2" "no digest" )
    _h_end
}

#[test]
it_finds_a_name_a_sums_file_has_escaped() {
    _h_setup
    printf '%s  plain\n\\%s  a\\\\b\n\\%s  c\\nd\n%s *star\n%s  *text\n' 11 22 33 44 55 > "$HROOT/sums"
    assert_eq "$(hash_sums_get "$HROOT/sums" 'a\b')" "22"
    assert_eq "$(hash_sums_get "$HROOT/sums" $'c\nd')" "33"
    assert_eq "$(hash_sums_get "$HROOT/sums" star)" "44"
    assert_eq "$(hash_sums_get "$HROOT/sums" '*text')" "55"
    assert_eq "$(hash_sums_pick 'a\b' < "$HROOT/sums")" "22"
    _h_end
}

_h_no_utf8() {
    # b3sum writes such a name with U+FFFD for the byte, which is the name of
    # another file here: a line belongs to the file at its place.
    local call="hash_$1_files" one two
    _h_setup
    printf 'one\n' > "$HROOT/a"$'\xff'; printf 'two\n' > "$HROOT/a"$'\xef\xbf\xbd'
    one="$("hash_$1" "$HROOT/a"$'\xff')" two="$("hash_$1" "$HROOT/a"$'\xef\xbf\xbd')"
    assert_ne "$one" "$two"
    assert_eq "$("$call" "$HROOT/a"$'\xff' "$HROOT/a"$'\xef\xbf\xbd' "$HROOT/f" 2>&1)" \
        "$one $HROOT/a"$'\xff\n'"$two $HROOT/a"$'\xef\xbf\xbd\n'"$("hash_$1" "$HROOT/f") $HROOT/f" "$2"
    _h_end
}

#[test]
it_puts_a_digest_beside_its_own_file_where_a_name_is_not_utf8() { _h_each _h_no_utf8; }

_h_dash_name() {
    local want
    _h_setup
    want="$("hash_$1" "$HROOT/f")"
    cp "$HROOT/f" "$HROOT/-"
    assert_eq "$(cd "$HROOT" && printf 'standard input\n' | "hash_$1" -)" "$want" "$2, one"
    assert_eq "$(cd "$HROOT" && printf 'standard input\n' | "hash_$1_files" f - f)" \
        "$want f"$'\n'"$want -"$'\n'"$want f" "$2, among others"
    _h_end
}

#[test]
it_hashes_a_file_called_as_standard_input_is() { _h_each _h_dash_name; }

_h_fields() {
    local want
    _h_setup
    want="$("hash_$1" "$HROOT/f")"
    assert_eq "$(IFS=0123456789abcdef; "hash_$1_files" "$HROOT/f" "$HROOT/no" "$HROOT/f" 2>/dev/null)" \
        "$want $HROOT/f"$'\n'"$want $HROOT/f" "$2"
    _h_end
}

#[test]
it_hashes_many_whatever_the_caller_splits_on() { _h_each _h_fields; }

#[test]
it_hashes_each_by_itself_where_the_tool_refuses_one() {
    # Readable, so it is asked for, and refused all the same.
    deps_has sha256sum || { skip "no sha256sum on this machine"; return 0; }
    _h_setup
    mkdir -p "$HROOT/bin"
    printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */bad) "%s" "%s/f"; exit 1 ;; esac; done\nexec "%s" "$@"\n' \
        "$(deps_path sha256sum)" "$HROOT" "$(deps_path sha256sum)" > "$HROOT/bin/sha256sum"
    chmod +x "$HROOT/bin/sha256sum"
    printf 'x\n' > "$HROOT/bad"; printf 'other\n' > "$HROOT/g"
    local out rc=0 f g
    f="$(hash_sha256 "$HROOT/f")" g="$(hash_sha256 "$HROOT/g")"
    out="$( PATH="$HROOT/bin:$PATH"; deps_forget; hash_sha256_files "$HROOT/g" "$HROOT/bad" "$HROOT/f" 2>/dev/null )" || rc=$?
    assert_eq "$rc" "1"
    assert_eq "$out" "$g $HROOT/g"$'\n'"$f $HROOT/f"
    _h_end
}

#[test]
it_hashes_under_a_shell_that_is_not_bash() {
    command -v dash >/dev/null 2>&1 || { skip "no dash on this machine"; return 0; }
    _h_setup
    local want; want="$(hash_sha256 "$HROOT/f")"
    printf 'hello\n' > "$HROOT/a\\b"
    printf 'cd "$1"; hash_sha256 "a\\\\b"; echo; hash_sha256_files f "a\\\\b" no f 2>/dev/null; echo "rc$?"\n' > "$HROOT/body.sh"
    { printf 'use hash\n'; cat "$HROOT/body.sh"; } > "$HROOT/s.sh"
    "$NUTSHELL_ROOT/bin/nut-lower" "$HROOT/s.sh" --no-default-features -o "$HROOT/low.sh" >/dev/null 2>&1
    assert_eq "$(dash -c 'set -eu; . "$1/low.sh"; set +e; . "$1/body.sh"' _ "$HROOT" 2>&1)" \
        "$want"$'\n'"$want f"$'\n'"$want a\\b"$'\n'"$want f"$'\n'"rc1"
    _h_end
}

_h_pipes() {
    # A pipe gives what it holds once, and a tool started by another process has
    # another standard input.
    local want
    _h_setup
    want="$("hash_$1" "$HROOT/f")"
    assert_eq "$(printf 'hello\n' | "hash_$1_files" "$HROOT/f" /dev/stdin "$HROOT/no" 2>/dev/null)" \
        "$want $HROOT/f"$'\n'"$want /dev/stdin" "$2, standard input"
    assert_eq "$("hash_$1_files" /dev/stdin < "$HROOT/f")" "$want /dev/stdin" "$2, standard input from a file"
    mkfifo "$HROOT/pipe"
    printf 'hello\n' > "$HROOT/pipe" &
    assert_eq "$("hash_$1_files" "$HROOT/pipe" "$HROOT/f")" "$want $HROOT/pipe"$'\n'"$want $HROOT/f" "$2, a pipe"
    wait "$!"
    _h_end
}

#[test]
it_hashes_what_can_be_read_once_among_many() { _h_each _h_pipes; }

# _h_tree <dir> -> a small tree: files, one of them under a name with a space, a
# directory of its own and one with nothing in it
_h_tree() {
    mkdir -p "$1/sub dir" "$1/none"
    printf 'one\n' > "$1/B"; printf 'two\n' > "$1/a"; printf 'three\n' > "$1/sub dir/-c d"
}

#[test]
it_gives_a_directory_the_digest_the_tools_give_its_files() {
    _h_setup; _h_tree "$HROOT/t"
    local sums
    sums="$(cd "$HROOT/t" && for f in ./B ./a "./sub dir/-c d"; do printf '%s  %s\n' "$(_h_expect "$f")" "$f"; done)"
    printf '%s\n' "$sums" > "$HROOT/list"
    assert_eq "$(hash_tree "$HROOT/t")" "$(_h_expect "$HROOT/list")"
    assert_eq "$(cd "$HROOT/t" && hash_tree .)" "$(_h_expect "$HROOT/list")" "whatever the directory is called"
    ln -s t "$HROOT/to-t"
    assert_eq "$(hash_tree "$HROOT/to-t")" "$(_h_expect "$HROOT/list")" "through a link to it"
    : > "$HROOT/nothing"
    assert_eq "$(hash_tree "$HROOT/t/none")" "$(_h_expect "$HROOT/nothing")" "one with nothing in it"
    _h_end
}

#[test]
it_gives_a_directory_another_digest_for_each_change_in_it() {
    _h_setup
    local change was
    for change in 'printf x >> a' 'mv a b' 'rm a' ': > new' 'mv B "sub dir/B"' 'ln -s a l' \
        'rm B; ln -s a B' 'printf "\n" > .hidden'; do
        rm -rf "$HROOT/t"; _h_tree "$HROOT/t"; was="$(hash_tree "$HROOT/t")"
        ( cd "$HROOT/t" && eval "$change" )
        assert_ne "$(hash_tree "$HROOT/t")" "$was" "after ${change}"
    done
    was="$(hash_tree "$HROOT/t")"; ln -s nowhere "$HROOT/t/l"
    local first; first="$(hash_tree "$HROOT/t")"
    assert_ne "$first" "$was" "a link that leads nowhere is in it"
    rm "$HROOT/t/l"; ln -s elsewhere "$HROOT/t/l"
    assert_ne "$(hash_tree "$HROOT/t")" "$first" "and so is where it leads"
    _h_end
}

#[test]
it_gives_no_digest_for_a_directory_with_something_it_cannot_list() {
    _h_setup; _h_tree "$HROOT/t"
    local rc out bad="$HROOT/t/two
lines"
    : > "$bad"
    rc=0; out="$(hash_tree "$HROOT/t" 2>"$HROOT/err")" || rc=$?
    assert_eq "$rc:$out" "1:"; assert_contains "$(cat "$HROOT/err")" "two"
    rm "$bad"; ln -s "to
two" "$HROOT/t/l"
    rc=0; out="$(hash_tree "$HROOT/t" 2>"$HROOT/err")" || rc=$?
    assert_eq "$rc:$out" "1:"; assert_contains "$(cat "$HROOT/err")" "./l"
    rm "$HROOT/t/l"; mkfifo "$HROOT/t/pipe"
    rc=0; out="$(hash_tree "$HROOT/t" 2>"$HROOT/err")" || rc=$?
    assert_eq "$rc:$out" "1:"; assert_contains "$(cat "$HROOT/err")" "./pipe"
    rc=0; out="$(hash_tree "$HROOT/f" 2>/dev/null)" || rc=$?
    assert_eq "$rc:$out" "1:" "a file is no directory"
    rc=0; out="$(hash_tree "$HROOT/gone" 2>/dev/null)" || rc=$?
    assert_eq "$rc:$out" "1:" "nor is what is not there"
    rm "$HROOT/t/pipe"; _h_no_tool
    rc=0; out="$(hash_tree "$HROOT/t" 2>/dev/null)" || rc=$?
    assert_eq "$rc:$out" "2:" "and with no tool there is none to give"
    _h_end
}

#[test]
it_hashes_a_directory_called_as_the_one_before_is() {
    _h_setup; mkdir "$HROOT/-" "$HROOT/other"; printf 'one\n' > "$HROOT/-/a"; printf 'two\n' > "$HROOT/other/b"
    assert_eq "$(cd "$HROOT/other" && cd "$HROOT" && hash_tree -)" "$(hash_tree "$HROOT/-")"
    _h_end
}

#[test]
it_hashes_a_tree_the_same_under_a_callers_splitting_and_set_e() {
    _h_setup; _h_tree "$HROOT/t"
    local want got; want="$(hash_tree "$HROOT/t")"
    got="$(set -euf; IFS=/; hash_tree "$HROOT/t"; printf ' %s %s' "$PWD" "$IFS")"
    assert_eq "$got" "$want $PWD /"
    _h_end
}
