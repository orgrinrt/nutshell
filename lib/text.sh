#!/usr/bin/env bash
# =============================================================================
# nutshell/core/text.sh - Text processing primitives
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Layer 0 (Core): Depends on deps.sh for tool detection
#
# This module provides text processing functions. Functions that require
# external tools (sed, grep, awk, perl) use lazy-init stubs that, on first
# call, select and source the appropriate implementation. Subsequent calls
# go directly to the implementation with no overhead.
#
# Implementation selection priority:
#   1. Combo implementations (grep+sed) when both are available
#   2. Single-tool implementations in order: sed > perl > awk
# =============================================================================

# A guard of its own rather than `nut_once`, which reads `BASH_SOURCE` and uses
# `printf -v`. A file on the floor cannot ask a bash-only function whether it
# has been loaded: under a POSIX shell `nut_once` is not found, the `|| return
# 0` returns from the whole file, and the module then defines nothing while
# reporting success.
[ -n "${_NUTSHELL_TEXT_SH:-}" ] && return 0
_NUTSHELL_TEXT_SH=1

# -----------------------------------------------------------------------------
# Dependencies
# -----------------------------------------------------------------------------

# Declared, not sourced by path. A hand-rolled `source` loads the module and
# hides it from the module-contract check, which reads `use` lines, so the
# dependency was real and unrecorded at once.
use deps fs

# The three variables that were here computed a path to the implementation
# directory from `BASH_SOURCE`, and nothing read the one at the end of the
# chain. They are from before the resolver, when an implementation was sourced
# by path; it is loaded by name now, which is what makes the module contract
# checkable at all.

# -----------------------------------------------------------------------------
# Module status
# -----------------------------------------------------------------------------

_TEXT_READY=""
_TEXT_ERROR=""

# _text_check -> `_TEXT_READY`, whether at least one usable tool for text
# operations is here; asked at the first question, and again after a reset
_text_check() {
    [ -z "$_TEXT_READY" ] || return 0
    if deps_has_any "sed" "perl" "awk"; then _TEXT_READY=1
    else _TEXT_READY=0 _TEXT_ERROR="No text processing tool available (need sed, perl, or awk)"; fi
}
# Asked at load, as it always was; after a reset it waits for the question.
_text_check

# Track which impl was loaded (useful for debugging/testing)
_TEXT_REPLACE_IMPL=""
_TEXT_MATCH_IMPL=""

# _text_stubs -> the functions a pick binds, as they are before the pick: each
# makes it at its first call
_text_stubs() {
    _text_grep() {
        _text_grep_pick "$@"
    }
    _text_contains() {
        _text_contains_pick "$@"
    }
    _text_count_matches() {
        _text_count_matches_pick "$@"
    }
    _text_replace() {
        _text_replace_pick "$@"
    }
    _text_filtered_replace() {
        _text_filtered_replace_pick "$@"
    }
    _text_extract_transform() {
        _text_extract_transform_pick "$@"
    }
    _text_count_in_matches() {
        _text_count_in_matches_pick "$@"
    }
}
_text_stubs

# _text_reset -> the picks and the check forgotten. The guard refuses in a file
# that `nut-lower` wrote, where the pick was made for good and nothing makes
# another.
_text_reset() {
    _TEXT_READY=""
    nut_lazy_guard _text_grep 2>/dev/null || return 0
    _TEXT_REPLACE_IMPL="" _TEXT_MATCH_IMPL=""
    _text_stubs
}
deps_on_reset _text_reset

# -----------------------------------------------------------------------------
# Line operations (pure bash + standard tools; no impl switching needed)
# -----------------------------------------------------------------------------

#[pub]
# Count lines in file
# Usage: text_line_count "file" -> "42"
text_line_count() {
    local file="${1:-}"
    [ ! -f "$file" ] && { echo "0"; return 1; }
    local _fso; fs_operand "$file"; file="$_fso"
    wc -l < "$file" | tr -d ' '
}

#[pub]
# Count words in file
# Usage: text_word_count "file" -> "123"
text_word_count() {
    local file="${1:-}"
    [ ! -f "$file" ] && { echo "0"; return 1; }
    local _fso; fs_operand "$file"; file="$_fso"
    wc -w < "$file" | tr -d ' '
}

#[pub]
# Get first N lines of file
# Usage: text_head "file" [n=10] -> prints the first n lines; returns 1 if the file is not there
text_head() {
    local file="${1:-}"
    local n="${2:-10}"
    [ ! -f "$file" ] && return 1
    local _fso; fs_operand "$file"; file="$_fso"
    head -n "$n" "$file"
}

#[pub]
# Get last N lines of file
# Usage: text_tail "file" [n=10] -> prints the last n lines; returns 1 if the file is not there
text_tail() {
    local file="${1:-}"
    local n="${2:-10}"
    [ ! -f "$file" ] && return 1
    local _fso; fs_operand "$file"; file="$_fso"
    tail -n "$n" "$file"
}

#[pub]
# Get specific line from file
# Usage: text_line "file" 5 -> prints line 5
text_line() {
    local file="${1:-}"
    local num="${2:-1}"
    [ ! -f "$file" ] && return 1
    local _fso; fs_operand "$file"; file="$_fso"
    
    # Use sed if available, otherwise awk
    if deps_has "sed"; then
        deps_run sed -n "${num}p" "$file"
    elif deps_has "awk"; then
        deps_run awk "NR==${num}" "$file"
    else
        # Pure bash fallback (slow for large files)
        local i=0
        while IFS= read -r line; do
            i=$(( i + 1 ))
            if [ "$i" -eq "$num" ]; then
                echo "$line"
                return 0
            fi
        done < "$file"
        return 1
    fi
}

#[pub]
# Get range of lines from file
# Usage: text_lines "file" 5 10 -> prints lines 5-10
text_lines() {
    local file="${1:-}"
    local start="${2:-1}"
    local end="${3:-}"
    [ ! -f "$file" ] && return 1
    local _fso; fs_operand "$file"; file="$_fso"
    
    if deps_has "sed"; then
        if [ -n "$end" ]; then
            deps_run sed -n "${start},${end}p" "$file"
        else
            deps_run sed -n "${start}p" "$file"
        fi
    elif deps_has "awk"; then
        if [ -n "$end" ]; then
            deps_run awk "NR>=${start} && NR<=${end}" "$file"
        else
            deps_run awk "NR==${start}" "$file"
        fi
    else
        return 1
    fi
}

# -----------------------------------------------------------------------------
# Pattern matching - LAZY INIT STUBS
# These stubs select and source the best implementation on first call
# -----------------------------------------------------------------------------

#[pub]
# Find lines matching pattern
# Usage: text_grep "pattern" "file" -> prints matching lines
text_grep() {
    _deps_follow
    _text_grep "$@"
}

# _text_grep_pick -> picks what `_text_grep` is, binds it, and calls it
_text_grep_pick() {
    nut_lazy_guard _text_grep || return 1
    local _NUT_LAZY__text_grep=1
    # First call: decide which implementation to use
    if deps_has "grep"; then
        nut_reload super::text::impl::grep_match
        _TEXT_MATCH_IMPL="grep"
    elif deps_has "perl"; then
        nut_reload super::text::impl::perl_match
        _TEXT_MATCH_IMPL="perl"
    else
        # No tool available; define a failing function
        _text_grep() {
            echo "[ERROR] text_grep: no matching tool available (need grep or perl)" >&2
            return 1
        }
        _TEXT_MATCH_IMPL="none"
    fi
    
    # Call the now-replaced function
    _text_grep "$@"
}

#[pub]
# Check if file contains pattern
# Usage: text_contains "pattern" "file" -> returns 0 (true) or 1 (false)
text_contains() {
    _deps_follow
    _text_contains "$@"
}

# _text_contains_pick -> picks what `_text_contains` is, binds it, and calls it
_text_contains_pick() {
    nut_lazy_guard _text_contains || return 1
    local _NUT_LAZY__text_contains=1
    # First call: decide which implementation to use
    if deps_has "grep"; then
        nut_reload super::text::impl::grep_match
        _TEXT_MATCH_IMPL="grep"
    elif deps_has "perl"; then
        nut_reload super::text::impl::perl_match
        _TEXT_MATCH_IMPL="perl"
    else
        _text_contains() {
            echo "[ERROR] text_contains: no matching tool available" >&2
            return 1
        }
        _TEXT_MATCH_IMPL="none"
    fi
    
    _text_contains "$@"
}

#[pub]
# Count occurrences of pattern in file
# Usage: text_count_matches "pattern" "file" -> "5"
text_count_matches() {
    _deps_follow
    _text_count_matches "$@"
}

# _text_count_matches_pick -> picks what `_text_count_matches` is, binds it, and calls it
_text_count_matches_pick() {
    nut_lazy_guard _text_count_matches || return 1
    local _NUT_LAZY__text_count_matches=1
    # First call: decide which implementation to use
    if deps_has "grep"; then
        nut_reload super::text::impl::grep_match
        _TEXT_MATCH_IMPL="grep"
    elif deps_has "perl"; then
        nut_reload super::text::impl::perl_match
        _TEXT_MATCH_IMPL="perl"
    else
        _text_count_matches() {
            echo "0"
            return 1
        }
        _TEXT_MATCH_IMPL="none"
    fi
    
    _text_count_matches "$@"
}

# -----------------------------------------------------------------------------
# Text manipulation - LAZY INIT STUBS
# -----------------------------------------------------------------------------

#[pub]
# Replace pattern in file (in-place)
# Usage: text_replace "pattern" "replacement" "file" -> prints nothing; rewrites the file in place
# 
# Implementation selection:
#   1. grep+sed combo (optimized: skips sed if pattern not found)
#   2. sed alone
#   3. perl
#   4. awk (slowest, uses temp file)
text_replace() {
    _deps_follow
    _text_replace "$@"
}

# _text_replace_pick -> picks what `_text_replace` is, binds it, and calls it
_text_replace_pick() {
    nut_lazy_guard _text_replace || return 1
    local _NUT_LAZY__text_replace=1
    # First call: decide which implementation to use based on available tools
    local impl=""
    
    # Prefer combo when both grep and sed are available
    # The combo checks if pattern exists before invoking sed (optimization)
    if deps_has_all "grep" "sed"; then
        nut_reload super::text::impl::combo::grep_sed
        _TEXT_REPLACE_IMPL="grep_sed"
    elif deps_has "sed"; then
        nut_reload super::text::impl::sed_replace
        _TEXT_REPLACE_IMPL="sed"
    elif deps_has "perl"; then
        nut_reload super::text::impl::perl_replace
        _TEXT_REPLACE_IMPL="perl"
    elif deps_has "awk"; then
        nut_reload super::text::impl::awk_replace
        _TEXT_REPLACE_IMPL="awk"
    else
        # No tool available
        _text_replace() {
            echo "[ERROR] text_replace: no tool available (need sed, perl, or awk)" >&2
            return 1
        }
        _TEXT_REPLACE_IMPL="none"
    fi
    
    # Call the now-replaced function
    _text_replace "$@"
}

# -----------------------------------------------------------------------------
# Combo operations - LAZY INIT STUBS
# These provide additional functionality when multiple tools are available
# -----------------------------------------------------------------------------

#[pub]
# Replace pattern only in lines matching a filter
# Usage: text_filtered_replace "filter_regex" "search" "replace" "file" -> prints nothing; rewrites in place, touching only lines the filter matches
# 
# More efficient than sed alone when only a subset of lines need changes.
# Falls back to sed-only if grep is not available.
text_filtered_replace() {
    _deps_follow
    _text_filtered_replace "$@"
}

# _text_filtered_replace_pick -> picks what `_text_filtered_replace` is, binds it, and calls it
_text_filtered_replace_pick() {
    nut_lazy_guard _text_filtered_replace || return 1
    local _NUT_LAZY__text_filtered_replace=1
    if deps_has_all "grep" "sed"; then
        nut_reload super::text::impl::combo::grep_sed
    else
        # Fallback: just do a regular replace (filter is ignored)
        # This is less efficient but still works
        _text_filtered_replace() {
            local filter="${1:-}"
            local search="${2:-}"
            local replace="${3:-}"
            local file="${4:-}"
            # Ignore filter, just do global replace
            text_replace "$search" "$replace" "$file"
        }
    fi
    
    _text_filtered_replace "$@"
}

#[pub]
# Extract matching lines and transform them (non-destructive)
# Usage: text_extract_transform "pattern" "search" "replace" "file" -> prints transformed lines
# 
# Useful for extracting and reformatting specific lines without modifying the file.
text_extract_transform() {
    _deps_follow
    _text_extract_transform "$@"
}

# _text_extract_transform_pick -> picks what `_text_extract_transform` is, binds it, and calls it
_text_extract_transform_pick() {
    nut_lazy_guard _text_extract_transform || return 1
    local _NUT_LAZY__text_extract_transform=1
    if deps_has_all "grep" "sed"; then
        nut_reload super::text::impl::combo::grep_sed
    else
        # Fallback using separate grep and sed calls
        _text_extract_transform() {
            local pattern="${1:-}"
            local search="${2:-}"
            local replace="${3:-}"
            local file="${4:-}"
            
            [ ! -f "$file" ] && return 1
            local _fso; fs_operand "$file"; file="$_fso"
            
            if deps_has "grep" && deps_has "sed"; then
                deps_run grep -E -e "$pattern" "$file" 2>/dev/null | \
                    deps_run sed "s/${search}/${replace}/g"
            elif deps_has "perl"; then
                deps_run perl -ne "print if /${pattern}/" "$file" | \
                    deps_run perl -pe "s/${search}/${replace}/g"
            else
                return 1
            fi
        }
    fi
    
    _text_extract_transform "$@"
}

#[pub]
# Count occurrences of secondary pattern within lines matching primary pattern
# Usage: text_count_in_matches "filter" "count_pattern" "file" -> "5"
# 
# Useful for scoped counting, e.g., count TODOs only in comment lines.
text_count_in_matches() {
    _deps_follow
    _text_count_in_matches "$@"
}

# _text_count_in_matches_pick -> picks what `_text_count_in_matches` is, binds it, and calls it
_text_count_in_matches_pick() {
    nut_lazy_guard _text_count_in_matches || return 1
    local _NUT_LAZY__text_count_in_matches=1
    if deps_has_all "grep" "sed"; then
        nut_reload super::text::impl::combo::grep_sed
    else
        # Fallback
        _text_count_in_matches() {
            local filter="${1:-}"
            local count_pattern="${2:-}"
            local file="${3:-}"
            
            [ ! -f "$file" ] && { echo "0"; return 1; }
            local _fso; fs_operand "$file"; file="$_fso"
            
            if deps_has "grep"; then
                deps_run grep -E -e "$filter" "$file" 2>/dev/null | \
                    deps_run grep -c -e "$count_pattern" 2>/dev/null || echo "0"
            else
                echo "0"
                return 1
            fi
        }
    fi
    
    _text_count_in_matches "$@"
}

# -----------------------------------------------------------------------------
# Simple operations (don't need impl switching)
# -----------------------------------------------------------------------------

#[pub]
# Append line to file
# Usage: text_append "line" "file" -> prints nothing; returns 1 without a file argument
text_append() {
    local line="${1:-}"
    local file="${2:-}"
    [ -z "$file" ] && return 1
    echo "$line" >> "$file"
}

#[pub]
# Prepend line to file
# Usage: text_prepend "line" "file" -> prints nothing; returns 1 if the file is not there
text_prepend() {
    local line="${1:-}"
    local file="${2:-}"
    [ ! -f "$file" ] && return 1
    local _fso; fs_operand "$file"; file="$_fso"
    
    local temp
    if deps_has "mktemp"; then
        temp="$(deps_run mktemp)"
    else
        temp="/tmp/text_prepend.$$"
    fi
    
    echo "$line" > "$temp"
    cat "$file" >> "$temp"
    mv "$temp" "$file"
}

#[pub]
# Extract text between two markers
# Usage: text_between "file" "START" "END" -> prints text between markers
text_between() {
    local file="${1:-}"
    local start="${2:-}"
    local end="${3:-}"
    { [ ! -f "$file" ] || [ -z "$start" ] || [ -z "$end" ]; } && return 1
    local _fso; fs_operand "$file"; file="$_fso"
    
    if deps_has "sed"; then
        deps_run sed -n "/${start}/,/${end}/p" "$file" | deps_run sed '1d;$d'
    elif deps_has "awk"; then
        deps_run awk "/${start}/,/${end}/" "$file" | deps_run awk 'NR>2 { print prev } { prev=$0 }'
    elif deps_has "perl"; then
        deps_run perl -ne "print if /${start}/../${end}/" "$file" | deps_run perl -ne 'print unless $. == 1 || eof'
    else
        return 1
    fi
}

#[pub]
# Remove blank lines from file content
# Usage: text_remove_blank "file" -> prints non-blank lines
text_remove_blank() {
    local file="${1:-}"
    [ ! -f "$file" ] && return 1
    local _fso; fs_operand "$file"; file="$_fso"
    
    if deps_has "grep"; then
        deps_run grep -v '^[[:space:]]*$' "$file" || true
    elif deps_has "sed"; then
        deps_run sed '/^[[:space:]]*$/d' "$file"
    elif deps_has "awk"; then
        deps_run awk 'NF' "$file"
    else
        # Pure bash fallback
        while IFS= read -r line; do
            # `${line// /}` stripped spaces and not tabs, and where a blank
            # line is dropped depends on that, so the `case` keeps it.
            case "$line" in *[!" "]*) echo "$line" ;; esac
        done < "$file"
    fi
}

#[pub]
# Remove comment lines (starting with #)
# Usage: text_remove_comments "file" -> prints non-comment lines
text_remove_comments() {
    local file="${1:-}"
    [ ! -f "$file" ] && return 1
    local _fso; fs_operand "$file"; file="$_fso"
    
    if deps_has "grep"; then
        deps_run grep -v '^[[:space:]]*#' "$file" | deps_run grep -v '^[[:space:]]*$' || true
    elif deps_has "sed"; then
        deps_run sed -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' "$file"
    elif deps_has "awk"; then
        deps_run awk '!/^[[:space:]]*#/ && NF' "$file"
    else
        return 1
    fi
}

# -----------------------------------------------------------------------------
# Module readiness and introspection
# -----------------------------------------------------------------------------

#[pub]
# Check if text module is ready to use
# Usage: text_ready -> returns 0 if ready, 1 if not
text_ready() { _deps_follow; _text_check; [ "$_TEXT_READY" = "1" ]; }

#[pub]
# Get text module error message (if not ready)
# Usage: text_error -> prints error message
text_error() { _deps_follow; _text_check; echo "$_TEXT_ERROR"; }

# Get which implementation was selected for text_replace
# Usage: text_replace_impl -> "grep_sed" | "sed" | "perl" | "awk" | "none" | ""
# Returns empty string if text_replace hasn't been called yet (stub not resolved)
#[pub]
text_replace_impl() {
    echo "$_TEXT_REPLACE_IMPL"
}

# Get which implementation was selected for matching functions
# Usage: text_match_impl -> "grep" | "perl" | "none" | ""
# Returns empty string if matching functions haven't been called yet
#[pub]
text_match_impl() {
    echo "$_TEXT_MATCH_IMPL"
}
