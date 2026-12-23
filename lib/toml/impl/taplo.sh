#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/toml/impl/taplo.sh - TOML read by taplo
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# The backend `lib/toml.sh` picks first, where `deps` finds a taplo that
# prints TOML as JSON, since it refuses a file that is not TOML 1.0. It turns
# the file's text into JSON, and `lib/toml/impl/from_json.sh` makes
# the tree of that. The path is `_TOML_TOOL`, which `lib/toml.sh` asked
# `deps` for when it picked this backend.

# No guard against a second load: `lib/toml.sh` loads this again to bind the
# functions below once a reset has put its stubs back.

use super::toml::impl::strict

# The types whose text this tool gives other than `lib/toml.sh` names it:
# a float, `1e3` as `1000.0` and `1.50` as `1.5`, and a date-time, `+00:00`
# as `Z` and `.500` as `.5`. `from_json.sh` flags each, and the floor answers it.
_TOML_TOOL_REWRITES="float dt"

# _toml_tool_json <text> -> `_tt_json`, the text as JSON; non-zero where taplo refuses it
#[pub(super)]
_toml_tool_json() {
    _toml_strict taplo "$1" || return 1
    _tt_json="$(printf '%s' "$1" | "$_TOML_TOOL" get -o json 2>/dev/null)"
}

# _toml_tool_compact <text> -> `_tt_json`, the text as compact JSON; non-zero where taplo refuses it
# taplo prints the document indented, one token to a line, two spaces a level,
# and `": ` after a key. Taking that apart in bash costs more than taplo takes to
# read the file, so `sed` and `tr` do it where `toml_to_json` has a large file:
# the indent off every line, the space after a key off, the line ends off. A
# string never holds a raw line end, and the key is read as a whole JSON string
# at the line's start, so no string's text is touched.
#[pub(super)]
_toml_tool_compact() {
    _toml_strict taplo "$1" || return 1
    _tt_json="$(printf '%s' "$1" | "$_TOML_TOOL" get -o json 2>/dev/null \
        | LC_ALL=C sed -E 's/^ +//; s/^("([^"\\]|\\.)*"): /\1:/' | LC_ALL=C tr -d '\n'; \
        exit "${PIPESTATUS[1]}")" || return 1
    [[ "$_tt_json" == \{* ]]
}
