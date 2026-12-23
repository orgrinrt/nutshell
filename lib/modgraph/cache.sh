#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/modgraph/cache.sh - the graph kept between processes
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Loaded by `lib/modgraph.sh`. Names the file a library's graph is kept in,
# writes the graph there and reads it back.

[ -n "${_NUTSHELL_MODGRAPH_CACHE_SH:-}" ] && return 0
_NUTSHELL_MODGRAPH_CACHE_SH=1

use xdg

# _mg_fingerprint <dir>
#
# What the library looks like right now. Names, sizes and modification times
# rather than content: reading every file to hash it would cost as much as the
# analysis the cache exists to avoid, and a file whose size and mtime are both
# unchanged has not been edited by anything this cache needs to notice.
# Bumped whenever the scan changes shape. The fingerprint covers the library's
# files, which is not enough on its own: change how a module is read and every
# cached graph is stale while still looking current, which is how a fixed
# scanner kept reporting a fixed bug.
readonly _MG_SCHEMA=4

_mg_fingerprint() {
    local dir="$1" root="${MODGRAPH_ROOT:-${1%/*}}"
    # Every file under the directory by content, and the manifest by content.
    # The scan reads every level and names each file from lib.nut, so a key made
    # of the top level alone served a stale graph after an edit to anything in
    # a subdirectory or to the manifest. One `cksum` over all of them: asking
    # `fs_size` and `fs_mtime` of each file cost two subshells apiece, three
    # seconds for this library, which is longer than the scan it saves.
    { find "$dir" -name '*.sh' -type f -exec cksum {} + 2>/dev/null | LC_ALL=C sort -k3
      [ -r "${root}/lib.nut" ] && printf 'manifest:%s\n' "$(cksum < "${root}/lib.nut")"
      printf 'schema:%s\n' "$_MG_SCHEMA"
      # Which library, not only what is in it. Without this two libraries whose
      # files happen to share names, sizes and modification times resolve to
      # one cache file and each reads the other's graph.
      printf 'dir:%s\n' "$dir"
    } | cksum | tr -d ' '
}

# Usage: _mg_cache_file <dir> -> prints the file its graph is kept in
#[pub(super)]
_mg_cache_file() {
    local dir="$1" print
    print="$(_mg_fingerprint "$dir")"
    xdg_set_app_name nutshell
    printf '%s/modgraph/%s.graph' "$(xdg_app_cache)" "$print"
}

# One record per fact, never one record per module with several payloads.
#
# The compact shape, `M <mod> <declares> <defines> <calls>`, read back wrong,
# and did so silently. Tab is an IFS whitespace character, so bash collapses a
# run of them into one delimiter: a module that declares nothing writes two
# tabs in a row, `read` sees one, and every later field shifts left. The graph
# reloaded with each module's defines sitting in its declares, which reads as
# "everything is declared" and made the check report a clean library from a
# cache while reporting the truth from a fresh build.
#
# Splitting it means the payload that can be empty is always the last field,
# and a trailing empty field is the one case this does not bite.
# Usage: _mg_serialise -> prints the graph as one record per fact
#[pub(super)]
_mg_serialise() {
    local IFS=$' \t\n'
    local mod fn
    for mod in "${_MG_MODULES[@]}"; do
        printf 'D\t%s\t%s\n' "$mod" "${_MG_DECLARES[$mod]:-}"
        printf 'F\t%s\t%s\n' "$mod" "${_MG_DEFINES[$mod]:-}"
        printf 'C\t%s\t%s\n' "$mod" "${_MG_CALLS[$mod]:-}"
        for fn in ${_MG_DEFINES[$mod]:-}; do
            [[ -n "${_MG_VIS[$fn]:-}" ]] && printf 'V\t%s\t%s\n' "$fn" "${_MG_VIS[$fn]}"
        done
    done
}

# Usage: _mg_load <file> -> reads the records back into an empty graph
#[pub(super)]
_mg_load() {
    local IFS=$' \t\n'
    local file="$1" tag key payload fn
    while IFS=$'\t' read -r tag key payload; do
        case "$tag" in
            D) _MG_MODULES+=("$key"); _MG_DECLARES[$key]="$payload" ;;
            F) _MG_DEFINES[$key]="$payload"
               for fn in $payload; do _MG_OWNER[$fn]="$key"; done ;;
            C) _MG_CALLS[$key]="$payload" ;;
            V) _MG_VIS[$key]="$payload" ;;
        esac
    done < "$file"
}
