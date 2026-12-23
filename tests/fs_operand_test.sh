#!/usr/bin/env bash
# Tests for the paths the file operations hand to the tools under them.
#
# A path is an operand, never an option: one that begins with `-` names a file
# like any other, where a tool reading it as one of its own options would do
# something else, print its help, or refuse it.

use fs test

_fo_in() {
    local d; d="$(mktemp -d "${TMPDIR:-/tmp}/nutshell-fs.XXXXXX")" || return 1
    printf '%s' "$d"
}

#[test]
it_makes_a_directory_whose_name_begins_with_a_dash() {
    local d out; d="$(_fo_in)"
    out="$(cd "$d" && fs_mkdir --help 2>&1)"
    assert_eq "$?" "0" "$out"
    assert_eq "$out" ""
    [[ -d "$d/--help" ]]; assert_eq "$?" "0" "no directory --help was made"
    rm -rf "$d"
}

#[test]
it_removes_copies_and_moves_a_file_whose_name_begins_with_a_dash() {
    local d out; d="$(_fo_in)"
    printf 'x\n' > "$d/-f"
    out="$(cd "$d" && fs_cp -f -c 2>&1)"; assert_eq "$?" "0" "cp: $out"
    assert_eq "$(cat "$d/-c")" "x"
    out="$(cd "$d" && fs_mv -c -m 2>&1)"; assert_eq "$?" "0" "mv: $out"
    [[ -f "$d/-m" && ! -e "$d/-c" ]]; assert_eq "$?" "0" "-c was not moved to -m"
    out="$(cd "$d" && fs_rm -m 2>&1)"; assert_eq "$?" "0" "rm: $out"
    [[ ! -e "$d/-m" && -f "$d/-f" ]]; assert_eq "$?" "0" "rm took the wrong file"
    rm -rf "$d"
}

#[test]
it_takes_apart_a_path_whose_name_begins_with_a_dash() {
    local out
    out="$(fs_dirname -z/x 2>&1)"; assert_eq "$out" "-z" "fs_dirname"
    out="$(fs_dirname -z 2>&1)"; assert_eq "$out" "." "fs_dirname of a bare name"
    out="$(fs_basename -z 2>&1)"; assert_eq "$out" "-z" "fs_basename"
    out="$(fs_extension -a.txt 2>&1)"; assert_eq "$out" "txt" "fs_extension"
    out="$(fs_basename_no_ext -a.txt 2>&1)"; assert_eq "$out" "-a" "fs_basename_no_ext"
}

#[test]
it_resolves_a_path_whose_name_begins_with_a_dash() {
    local d real out; d="$(_fo_in)"; real="$(cd "$d" && pwd -P)"
    mkdir "$d/-z"; : > "$d/-a.txt"; : > "$d/-z/f"
    out="$(cd "$d" && fs_realpath -z 2>&1)"; assert_eq "$out" "$real/-z" "a directory"
    out="$(cd "$d" && fs_realpath -a.txt 2>&1)"; assert_eq "$out" "$real/-a.txt" "a file"
    out="$(cd "$d" && fs_realpath -z/f 2>&1)"; assert_eq "$out" "$real/-z/f" "a file in a directory"
    out="$(cd "$d" && fs_realpath -z/none 2>&1)"; assert_eq "$out" "$real/-z/none" "a path not there"
    rm -rf "$d"
}

# A `stat` standing in for any of them: it prints the arguments it was given.
_fo_stub() {
    printf '#!/bin/sh\nprintf "%%s|" "$@"\n' > "$1/stat-args"; chmod +x "$1/stat-args"
}

#[test]
it_sizes_and_dates_a_file_whose_name_begins_with_a_dash_with_each_stat() {
    local d out impl; d="$(_fo_in)"
    printf 'abc' > "$d/-a.txt"; _fo_stub "$d"
    for impl in stat_gnu stat_bsd perl_stat; do
        . "$NUTSHELL_ROOT/lib/fs/impl/$impl.sh"
        local tool="stat" fn="$impl"; [[ "$impl" == perl_stat ]] && tool="perl" fn="perl"
        out="$(cd "$d" && eval "_TOOL_PATH_$tool=\"\$d/stat-args\"" && "_fs_size_${fn}_impl" -a.txt)"
        assert_eq "${out#*|--|}" "-a.txt|" "$impl size: [$out]"
        out="$(cd "$d" && eval "_TOOL_PATH_$tool=\"\$d/stat-args\"" && "_fs_mtime_${fn}_impl" -a.txt)"
        assert_eq "${out#*|--|}" "-a.txt|" "$impl mtime: [$out]"
    done
    out="$(cd "$d" && . "$NUTSHELL_ROOT/lib/fs/impl/stat_gnu.sh" && _fs_size_stat_gnu_impl -a.txt 2>&1)"
    assert_eq "$out" "3" "the size, by GNU stat"
    out="$(cd "$d" && . "$NUTSHELL_ROOT/lib/fs/impl/perl_stat.sh" && _fs_size_perl_impl -a.txt 2>&1)"
    assert_eq "$out" "3" "the size, by perl"
    rm -rf "$d"
}

#[test]
it_follows_a_path_to_the_file_its_links_end_at() {
    local d _fsl; d="$(_fo_in)"
    mkdir "$d/a" "$d/b"
    printf x > "$d/a/f"
    ln -s ../a/f "$d/b/one"
    ln -s "$d/b/one" "$d/two"
    ln -s gone "$d/a/dangling"
    ln -s a "$d/dir"
    ln -s $'nl\n' "$d/-nl"
    fs_follow "$d/a/f";        assert_eq "$_fsl" "$d/a/f" "no link"
    fs_follow "$d/two";        assert_eq "$_fsl" "$d/b/../a/f" "a link to a link"
    fs_follow "$d/dir/f";      assert_eq "$_fsl" "$d/dir/f" "a directory that is a link is left to the system"
    fs_follow "$d/a/dangling"; assert_eq "$_fsl" "$d/a/gone" "a file that is not there"
    cd "$d" || return 1
    fs_follow b/one;           assert_eq "$_fsl" "./b/../a/f" "a relative path"
    fs_follow -nl;             assert_eq "$_fsl" $'./nl\n' "a name that ends in a line end"
    fs_follow none;            assert_eq "$_fsl" "./none" "a path with nothing at it"
    ln -s y x; ln -s x y
    assert_fails fs_follow x
    cd / && rm -rf "$d"
}
