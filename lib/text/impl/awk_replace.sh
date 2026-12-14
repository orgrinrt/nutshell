#!/usr/bin/env bash
# =============================================================================
# nutshell/core/text/impl/awk_replace.sh - awk implementation for text_replace
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# This file provides the awk-based implementation of text_replace.
# When sourced, it REPLACES the stub in text.sh with the real function.
# Can also be executed directly for standalone use/testing.
#
# Note: awk is a fallback when sed and perl aren't available.
# It requires writing to a temp file and moving it back.
# =============================================================================

# Declared: the file operand is spelt by `fs_operand`.
use fs

# Implementation function (internal)
_text_replace_awk_impl() {
    local pattern="${1:-}"
    local replacement="${2:-}"
    local file="${3:-}"
    
    [ -z "$pattern" ] && return 1
    [ ! -f "$file" ] && return 1
    local _fso; fs_operand "$file"; file="$_fso"
    
    local awk_path="${_TOOL_PATH_awk:-awk}"
    local mktemp_path="${_TOOL_PATH_mktemp:-mktemp}"
    
    # awk doesn't have in-place editing; use temp file
    local temp
    temp="$("$mktemp_path" 2>/dev/null)" || temp="/tmp/awk_replace.$$"
    
    # gsub performs global substitution in awk
    # We need to escape special characters in the replacement for awk
    "$awk_path" -v pat="$pattern" -v rep="$replacement" '
    {
        gsub(pat, rep)
        print
    }' "$file" > "$temp"
    
    if [ $? -eq 0 ] && { [ -s "$temp" ] || [ ! -s "$file" ]; }; then
        mv "$temp" "$file"
    else
        rm -f "$temp"
        return 1
    fi
}

# Sourced, always: the resolver is the only thing that opens this file, and it
# sources it. The `if [[ "${BASH_SOURCE[0]}" != "${0}" ]]` this replaces asked
# whether that was so, which is a question with one answer and a bad
# substitution under a POSIX shell, where there is no `BASH_SOURCE` to
# subscript.
text_replace() {
    _text_replace_awk_impl "$@"
}
