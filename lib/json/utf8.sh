#!/bin/sh
# =============================================================================
# nutshell/lib/json/utf8.sh - Whether a text can stand in a JSON document
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# JSON is UTF-8, so a text that is not has no place in one. `json.sh` asks this of
# what a write is given and `json/impl/jq.sh` of a document jq may have repaired
# in silence. `validate` has the answer; most texts are ASCII and do not need it.
# =============================================================================

[ -n "${_NUTSHELL_JSON_UTF8_SH:-}" ] && return 0
_NUTSHELL_JSON_UTF8_SH=1

use super::validate::utf8

# Usage: _json_utf8 <text> -> 0 where the text is UTF-8 throughout, 1 where not
#[pub(super)]
_json_utf8() {
    _ju_lc_set="${LC_ALL+x}" _ju_lc="${LC_ALL-}" _ju_rc=0
    LC_ALL=C
    case "$1" in *[!\ -~]*) _ju_rc=1 ;; esac
    if [ -n "$_ju_lc_set" ]; then LC_ALL="$_ju_lc"; else unset LC_ALL; fi
    unset _ju_lc_set _ju_lc
    [ "$_ju_rc" = 0 ] || is_utf8 "$1"
}
