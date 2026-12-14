#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/key.sh - A string as the tail of a variable name
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Layer -2: depends on nothing, not even on the resolver, because the resolver
# uses it.
#
# One associative array's worth of behaviour, without the associative array. A
# POSIX shell has no `declare -A`, and every table in this library is a map
# from a string to a string: which file a module loaded from, which path a tool
# resolved to, which answer a gate gave. Each becomes one variable per entry,
# and this is what makes the entry's name.
#
# It was `_deps_key`, private to `deps.sh`, and it is here because it was never
# about tools. `use` needs the same thing for its loaded table and so does the
# gate cache, and three copies of a hex encoder is how they drift.
#
# Usage:
#   nut_key "pkg-config"   # sets _nk to enc_706b672d636f6e666967
#   nut_key "sed"          # sets _nk to sed
# =============================================================================

# A guard of its own rather than `nut_once`, which is defined by something that
# loads after this.
[ -n "${_NUTSHELL_KEY_SH:-}" ] && return 0
_NUTSHELL_KEY_SH=1

# Any string, as the tail of a variable name. One-to-one.
#
# A name that is already `[A-Za-z0-9_]` and does not begin `enc_` is used as
# itself, so `${_TOOL_PATH_jq}` and `${_TOOL_PATH_grep_pcre}` stay plain
# expansions and the sixteen modules reading them literally pay nothing.
#
# Anything else is hex-encoded whole, behind `enc_`. A name that is safe but
# begins `enc_` takes the encoded path too, which is what makes the mapping
# one-to-one: without that, a tool genuinely called `enc_706b67` would collide
# with `pkg` and one of them would read the other's path.
#
# Refusing instead was tried and was wrong. `deps_has` is documented to look up
# anything not in the eager list, and half the binaries worth asking about have
# a hyphen or a digit in them: `pkg-config`, `git-lfs`, `7z`. Refusing made
# `deps_has pkg-config` answer yes with an empty path, which is the one outcome
# that is worse than either alternative.
#[pub]
# Usage: nut_key "pkg-config" -> sets _nk to enc_706b672d636f6e666967
nut_key() {
    case "${1:-}" in
        "" ) _nk=""; return 1 ;;
        enc_* ) : ;;
        [0-9]* ) : ;;
        *[!A-Za-z0-9_]* ) : ;;
        * ) _nk="$1"; return 0 ;;
    esac
    # Bytes, not characters, and that is what `LC_ALL=C` is for.
    #
    # `printf '%d' "'c"` gives a codepoint and `%02x` is a minimum width rather
    # than a fixed one, so a character above U+00FF produces four hex digits
    # and the concatenation stops being prefix-free. `€` is `20ac`; so is a
    # space followed by `¬`. Two names, one variable, and the second reads the
    # first's path. Under `LC_ALL=C` both the character walk and the numeric
    # conversion go byte-wise, every byte is exactly two digits, and the
    # property holds.
    # The last answer for a path and the last for anything else, since `use`
    # keys one file three times while loading it, with a module's name between.
    case "$1" in
        */*) if [ -n "${_NK_LASTP+x}" ] && [ "$1" = "$_NK_LASTP" ]; then _nk="$_NK_LASTPK"; return 0; fi ;;
        *)   if [ -n "${_NK_LAST+x}" ] && [ "$1" = "$_NK_LAST" ]; then _nk="$_NK_LASTK"; return 0; fi ;;
    esac
    _nk_loc="${LC_ALL:-}"
    LC_ALL=C
    # A path is keyed by its directory and its leaf, and the directory's hex is
    # kept: `use` keys every file it loads, most of them sit in one or two
    # directories, and the walk below is quadratic in the length it is handed,
    # since each step copies what is left. The bytes are the same either way,
    # so the key is too.
    case "$1" in
        */*)
            if [ "${1%/*}" != "${_NK_DIR-}" ] || [ -z "${_NK_DIR+x}" ]; then
                _nut_hexs "${1%/*}"
                _NK_DIR="${1%/*}"; _NK_DIRHEX="$_nhs"
            fi
            _nut_hexs "/${1##*/}"
            _nk="enc_${_NK_DIRHEX}${_nhs}"
            _NK_LASTP="$1"; _NK_LASTPK="$_nk" ;;
        *)
            _nut_hexs "$1"
            _nk="enc_${_nhs}"
            _NK_LAST="$1"; _NK_LASTK="$_nk" ;;
    esac
    LC_ALL="$_nk_loc"
    [ -n "$_nk_loc" ] || unset LC_ALL
    return 0
}

# A string as hex, into `_nhs`, a byte at a time. The caller sets `LC_ALL=C`.
_nut_hexs() {
    _nhs=""
    _nk_in="$1"
    while [ -n "$_nk_in" ]; do
        _nk_c="${_nk_in%"${_nk_in#?}"}"
        _nk_in="${_nk_in#?}"
        _nut_hex "$_nk_c"
        _nhs="${_nhs}${_nh}"
    done
}

# The same bytes under bash, from a table by index rather than a function call
# and a copy of the rest per byte: about 3us a byte against 20, and `use` keys
# every file it loads by a path of sixty or more. Defined through `eval` so a
# POSIX shell never parses it and keeps the walk above, which gives the same
# hex, so a key is the same whichever shell made it. A byte the table lacks
# goes through `_nut_hex`, as above.
#
# Taken by a bash that has `declare -g` and associative arrays, 4.2 or newer,
# and not by any bash: a bash 3 sets `BASH_VERSION` too, refuses `declare -g`,
# and then files every byte under one index of an indexed array, so each key it
# made was wrong. An older bash keeps the walk above, as a POSIX shell does.
case "${BASH_VERSION:-}" in
    ""|[0-3].*|4.[01]|4.[01].*) ;;
    *) eval '
    declare -gA _NUT_HEXT=()
    _nut_hexs() {
        local i n="${#1}" c
        _nhs=""
        if (( ${#_NUT_HEXT[@]} == 0 )); then
            for c in {a..z} {A..Z} {0..9} - . + "~" _ / " " :; do
                printf -v "_NUT_HEXT[$c]" "%02x" "'"'"'$c"
            done
        fi
        for (( i = 0; i < n; i++ )); do
            c="${1:i:1}"
            if [[ "$c" != [@*] && -n "${_NUT_HEXT[$c]+x}" ]]; then
                _nhs+="${_NUT_HEXT[$c]}"
            else
                _nut_hex "$c"; _nhs+="$_nh"
            fi
        done
    }' ;;
esac

# One byte as two hex digits, without a fork.
#
# It ran two command substitutions per byte, which is the pattern taken out of
# `lib/map.sh` in the same branch. The table covers what a tool name actually
# holds; anything else falls back to the fork and is rare enough not to matter.
_nut_hex() {
    case "$1" in
        -) _nh=2d ;;  .) _nh=2e ;;  +) _nh=2b ;;  '~') _nh=7e ;;
        0) _nh=30 ;;  1) _nh=31 ;;  2) _nh=32 ;;  3) _nh=33 ;;  4) _nh=34 ;;
        5) _nh=35 ;;  6) _nh=36 ;;  7) _nh=37 ;;  8) _nh=38 ;;  9) _nh=39 ;;
        a) _nh=61 ;;  b) _nh=62 ;;  c) _nh=63 ;;  d) _nh=64 ;;  e) _nh=65 ;;  f) _nh=66 ;;
        g) _nh=67 ;;  h) _nh=68 ;;  i) _nh=69 ;;  j) _nh=6a ;;  k) _nh=6b ;;  l) _nh=6c ;;
        m) _nh=6d ;;  n) _nh=6e ;;  o) _nh=6f ;;  p) _nh=70 ;;  q) _nh=71 ;;  r) _nh=72 ;;
        s) _nh=73 ;;  t) _nh=74 ;;  u) _nh=75 ;;  v) _nh=76 ;;  w) _nh=77 ;;  x) _nh=78 ;;
        y) _nh=79 ;;  z) _nh=7a ;;
        A) _nh=41 ;;  B) _nh=42 ;;  C) _nh=43 ;;  D) _nh=44 ;;  E) _nh=45 ;;  F) _nh=46 ;;
        G) _nh=47 ;;  H) _nh=48 ;;  I) _nh=49 ;;  J) _nh=4a ;;  K) _nh=4b ;;  L) _nh=4c ;;
        M) _nh=4d ;;  N) _nh=4e ;;  O) _nh=4f ;;  P) _nh=50 ;;  Q) _nh=51 ;;  R) _nh=52 ;;
        S) _nh=53 ;;  T) _nh=54 ;;  U) _nh=55 ;;  V) _nh=56 ;;  W) _nh=57 ;;  X) _nh=58 ;;
        Y) _nh=59 ;;  Z) _nh=5a ;;
        _) _nh=5f ;;  /) _nh=2f ;;  " ") _nh=20 ;;  :) _nh=3a ;;  @) _nh=40 ;;
        # Anything left: a byte this table does not name. Two nested command
        # substitutions, which is two subshells per character, and the reason
        # everything above is written out.
        #
        # It used to be the only arm for a letter, so `pkg-config` cost
        # eighteen subshells to key once, on a path `deps_has` takes for every
        # tool whose name is not already a variable name. `printf` is a builtin
        # and costs nothing; the substitution around it is the fork.
        *) _nh="$(printf '%02x' "$(printf '%d' "'$1")")" ;;
    esac
}
