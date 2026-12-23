#!/usr/bin/env bash
# =============================================================================
# nutshell/core/text/impl/perl_replace.sh - perl implementation for text_replace
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# This file provides the perl-based implementation of text_replace.
# When sourced, it REPLACES the stub in text.sh with the real function.
#
# Perl is often preferred for complex regex patterns since it has
# consistent behavior across platforms (unlike BSD vs GNU sed).
# =============================================================================

# Declared: `fs_follow` spells the file and goes where a link leads.
use deps fs

# Implementation function (internal)
_text_replace_perl_impl() {
    local pattern="${1:-}"
    local replacement="${2:-}"
    local file="${3:-}"
    
    [ -z "$pattern" ] && return 1
    [ ! -f "$file" ] && return 1
    local _fsl; fs_follow "$file" || return 1; file="$_fsl"
    
    # -p reads input line by line and prints after each line. Into a draft and not
    # with -i, which answers 0 where it could not write.
    local _fsd _fsw
    fs_draft "$file" || return 1
    if deps_run perl -pe "s/${pattern}/${replacement}/g" "$file" >| "$_fsd"; then
        fs_draft_put
    else
        rm -f "$_fsd"
        return 1
    fi
}

# Sourced, always: the resolver is the only thing that opens this file, and it
# sources it. The `if [[ "${BASH_SOURCE[0]}" != "${0}" ]]` this replaces asked
# whether that was so, which is a question with one answer and a bad
# substitution under a POSIX shell, where there is no `BASH_SOURCE` to
# subscript.
#[pub(super)]
_text_replace() {
    _text_replace_perl_impl "$@"
}
