#!/usr/bin/env bash
# Tests for relative names under `CDPATH`.
#
# `cd` looks a relative name up in `CDPATH` before the current directory, when
# the name does not begin with `/`, `.` or `..`, and prints the directory it
# went to when it found it there. With `CDPATH` set in the environment, a `cd`
# into a relative name goes somewhere else and a `$(cd x && pwd)` reads two
# lines, so every `cd` the library and its entry points make is spelt so that
# `CDPATH` is not read.

use fs test

_CP_ROOT="$(CDPATH= cd "${BASH_SOURCE[0]%/*}/.." && pwd)"

_cp_in() {
    local d; d="$(mktemp -d "${TMPDIR:-/tmp}/nutshell-cdpath.XXXXXX")" || return 1
    printf '%s' "$d"
}

#[test]
it_resolves_a_relative_name_from_here_whatever_cdpath_holds() {
    local d out
    d="$(_cp_in)"
    mkdir -p "$d/here/x" "$d/decoy/x"
    : > "$d/here/x/f"; : > "$d/decoy/x/f"
    out="$(cd "$d/here" && CDPATH="$d/decoy" fs_realpath x)"
    assert_eq "$out" "$(cd "$d/here/x" && pwd -P)" "a directory"
    out="$(cd "$d/here" && CDPATH="$d/decoy" fs_realpath x/f)"
    assert_eq "$out" "$(cd "$d/here/x" && pwd -P)/f" "a file"
    rm -rf "$d"
}

#[test]
# The interpreter started by a relative path finds its own checkout, not a
# directory of the same name in `CDPATH`.
it_finds_its_own_checkout_when_started_by_a_relative_path_under_cdpath() {
    local d s out
    d="$(_cp_in)"
    mkdir -p "$d/decoy/bin" "$d/decoy/lib"
    s="$d/s"
    printf '#!/usr/bin/env nutshell\nprintf "%%s\\n" "$NUTSHELL_ROOT"\n' > "$s"
    out="$(cd "$_CP_ROOT" && CDPATH="$d/decoy" "$BASH" bin/nutshell "$s" 2>&1)"
    assert_eq "$out" "$_CP_ROOT"
    rm -rf "$d"
}

#[test]
# Every `cd` the library and its entry points make reads no `CDPATH`. Each site
# is a line of its own here, so the one that is not is named.
it_spells_every_cd_so_that_cdpath_is_not_read() {
    local f line n=0
    while IFS= read -r line; do
        n=$((n + 1))
        case "$line" in
            *"CDPATH= cd "*) ;;
            *) fail "reads CDPATH: $line" ;;
        esac
    done < <(cd "$_CP_ROOT" && grep -nE '(^|[;&|({ ]|\$\()cd ' \
        $(find lib bin -type f) init install release test check bench resolver find-nutshell nutshell.sh \
        | grep -vE '^[^:]*:[0-9]+:[[:space:]]*#')
    assert_ne "$n" "0" "no cd found at all"
}
