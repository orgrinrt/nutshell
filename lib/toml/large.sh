#!/usr/bin/env bash
# nutshell/toml/large.sh - TOML as JSON for a file too large to read the slow way
# https://github.com/orgrinrt/nutshell
#
# Reading 1 MB of TOML in bash takes seconds and writing its tree as JSON a
# second more, so a large file has three ways to its JSON, and each prints the
# same text:
#
#   kept     the JSON an earlier process wrote for this very text, which is
#            only read back, `lib/toml/cache.sh`;
#   awk      `lib/toml/impl/awk_json.sh`, which writes it as it reads, a
#            megabyte in a seventh of a second;
#   floor    the reader in bash and `lib/toml/emit.sh`, for what awk leaves and
#            where there is none.
#
# No tool that reads TOML serves here. taplo reads a line in a time that grows
# with the square of it, 0.2 s for an inline table of 40 KB and half a minute for
# one of 900, and respells a float and a date; mikefarah yq is slower than the
# floor.

[ -n "${_NUTSHELL_TOML_LARGE_SH:-}" ] && return 0
_NUTSHELL_TOML_LARGE_SH=1

use super::toml super::toml::impl::bash super::toml::impl::bash_path super::toml::cache super::toml::emit super::toml::impl::awk_json

# The size in bytes from which a file takes this path, measured rather than
# guessed: `benches/toml-json` prices the ways from 1 KB up, and there awk and the
# floor are within some 10 ms of each other, where finding a tool and reading its
# JSON into a tree cost twice either. Below this the tree route stands, with the
# process keeping the tree it built.
_TOML_JSON_LARGE=1024

# Usage: _tj_large <file> -> the file's JSON printed, rc 0; rc 3 where the file is not
# for this path and the usual one goes on; rc 2 and the reason where it is not TOML
# The floor parses the text read here and never the path again, so a file replaced
# between the two reads cannot leave another text's JSON kept under this one's key.
#[pub(super)]
_tj_large() {
    local f="$1" c="" body _ta_json=""
    local LC_ALL=C
    [[ -f "$f" && -r "$f" ]] || return 3
    ! IFS= read -r -d '' c < "$f" || return 3
    (( ${#c} >= _TOML_JSON_LARGE )) || return 3
    if ! _toml_jcache_load "$f" "$c"; then
        body="$c"
        _toml_bom_cut body
        if [[ -z "${_TOML_FLOOR_ONLY:-}" ]] && _toml_awk_json "$body"; then
            _tj_json="$_ta_json"
        else
            _TOML_ID=""
            _toml_parse_text "$f" "$c" || { printf '%s\n' "$_TOML_ERR" >&2; return 2; }
            _toml_emit_json || { printf 'toml: %s: %s\n' "$f" "$_tj_err" >&2; return 2; }
        fi
        _toml_jcache_store "$f" "$c" "$_tj_json"
    fi
    printf '%s\n' "$_tj_json"
}
