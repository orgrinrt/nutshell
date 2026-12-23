#!/usr/bin/env bash
# =============================================================================
# nutshell/toml/refs.sh - What `toml_find` and `toml_row_find` ask, asked of a commit
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# A tracker that lives on a branch is asked about where the branch is not checked
# out, or where the worktree has moved on from it. The files of the commit are
# written to a directory of their own by `git_export`, asked there by the same
# functions, and named in the answer by their path in the repository. Nothing is
# read of the worktree and nothing in it is touched.
#
#   toml_find_at       the files of a commit in which a key holds a value
#   toml_row_find_at   the rows of a commit's files whose key holds one

[ -n "${_NUTSHELL_TOML_REFS_SH:-}" ] && return 0
_NUTSHELL_TOML_REFS_SH=1

use git super::toml super::toml::find super::toml::rows

# _toml_at <ref> <how many words> <function> <those words> <path...> -> what the
# function prints of the TOML files at those paths in the commit, each named as the
# repository has it, and its status
_toml_at() (
    local ref="$1" n="$2" fn="$3" dir rc=0; shift 3
    local -a ask=("${@:1:n}") files=()
    shift "$n"
    dir="$(mktemp -d "${TMPDIR:-/tmp}/nut-toml-at.XXXXXX")" || exit 1
    # It is left for another directory below.
    case "$dir" in /*) ;; *) dir="$PWD/$dir" ;; esac
    trap 'rm -rf "$dir"' EXIT
    git_export "$ref" "$dir/f" "$@" || exit "$?"
    CDPATH= cd -- "$dir/f" || exit 1
    while IFS= read -r -d '' f; do files+=("${f#./}"); done < <(find . -name '*.toml' -type f -print0 | LC_ALL=C sort -z)
    # No tree of a file that is gone in a moment is worth keeping, and these two are
    # what says where one would be.
    unset XDG_CACHE_HOME HOME
    (( ${#files[@]} )) || exit 1
    "$fn" "${ask[@]}" "${files[@]}"
)

#[pub]
# Print the files of a commit in which a key holds a value, by their paths in the
# repository, in the order of those.
#
# The key and the value are as for `toml_find`. The paths are files or directories
# from the top of the repository, of which every `*.toml` that is a file is asked, and
# no link and no file of another name; none is the whole commit. A file is looked at as
# the commit has it, whatever the worktree holds.
# Usage: toml_find_at dev id T-4 tickets -> prints the matching files; returns 1 when none match or the ref or a path is not there, 2 when a candidate is not TOML or this is no repository
toml_find_at() {
    [[ -n "${1:-}" && -n "${2:-}" && $# -ge 3 ]] || return 1
    _toml_at "$1" 2 toml_find "${@:2}"
}

#[pub]
# Print where the rows of a commit's arrays of tables are whose key holds a value, as
# `toml_row_find` prints them, for the paths `toml_find_at` takes.
# Usage: toml_row_find_at dev task id T-4 lanes -> prints lanes/b.toml, a tab and task.17; returns 1 when no row matches or the ref or a path is not there, 2 when a candidate is not TOML or this is no repository
toml_row_find_at() {
    [[ -n "${1:-}" && -n "${2:-}" && -n "${3:-}" && $# -ge 4 ]] || return 1
    _toml_at "$1" 3 toml_row_find "${@:2}"
}
