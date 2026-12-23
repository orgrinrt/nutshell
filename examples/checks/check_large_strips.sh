#!/usr/bin/env nutshell
# =============================================================================
# nutshell/examples/checks/check_large_strips.sh - No strip of a value as long as a file
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# `${v#pattern}` and `${v%pattern}` that do not match cost the square of the
# length of `v` in bash, whatever the pattern: 0.04 s on 100 KB, 0.7 s on 400 KB
# and four minutes on 4 MB. One with a `*` before its text, `${v#*x}`, takes 2.5 s
# on 100 KB with no `x` in it. On a name or a line none of that shows, and on the
# text of a file it is most of what a script does.
#
# So this follows the values that may be as long as a file and names each strip of
# one. A value is one where
#
#   - it is read whole: `read -d ''`, `$(cat ...)`, `$(<...)`
#   - it is given a whole one: `x="$text"`, or text with a part taken off or put in
#   - it is an argument a function is called with such a value for, in any file
#   - it is an argument a function says may be one, `#[large(1)]` above it
#
# What to write in its place: a compare first, `[[ "$v" == x* ]] && v="${v:1}"`; an
# offset for what has a known length; `read` or `mapfile` for one line after another.
# A strip that is known to match, or behind such a compare, is marked where it
# stands: `#[allow(large_strip)]` on the line above it, or above the function.
#
# `fail_on_error` of `[tests.large_strips]` makes one a failure. Without it each is a
# warning, since a project that has them was no worse for it the day before.
#
# Usage: ./examples/checks/check_large_strips.sh
# Exit: 0 where there is none, 2 where there is and it is a warning, 1 where it is a failure
# =============================================================================

set -uo pipefail

use check-runner

# The files of the library, those that pick between tools among them, and the
# entry points beside it.
_ls_files() {
    local f
    find "${LIB_DIR:-${REPO_ROOT}/lib}" -name '*.sh' | LC_ALL=C sort
    for f in init bin/nutshell nutshell.sh; do
        [[ ! -f "${REPO_ROOT}/$f" ]] || printf '%s\n' "${REPO_ROOT}/$f"
    done
}

# One pass over every line for what holds what, then what that leads to, until
# nothing is added: a value is `function` and a name with a space between, a
# parameter its number, and `from` the values each is given.
_LS_AWK='
# A name a function does not declare its own is everybody that reads it.
function key(fn, name) { return ((name !~ /^[0-9]/ && !((fn, name) in OWN)) ? "*" : fn) " " name }
# The value an expansion gives whole or nearly, or none: `$v`, `${v}`, `${v:-x}`,
# `${v//a/b}`, `${v#a}`, `${v:3}`.
function whole(word,   n, rest) {
    gsub(/^"|"$/, "", word)
    if (word ~ /^\$([A-Za-z_][A-Za-z0-9_]*|[0-9])$/) return substr(word, 2)
    if (!match(word, /^\$\{([A-Za-z_][A-Za-z0-9_]*|[0-9])/)) return ""
    n = substr(word, 3, RLENGTH - 2); rest = substr(word, RLENGTH + 1)
    if (rest == "}" || rest ~ /^(:-|\/|#[^#]|%[^%])/) return n
    if (rest ~ /^:[^:]*\}$/) return n
    return ""
}
# What a line of `local` or `declare` makes the function its own.
function own(s,   n, i, D) {
    if (!match(s, /(^|[ \t;{(])(local|declare|typeset)[ \t]/)) return
    s = substr(s, RSTART + RLENGTH); sub(/[;&|].*/, "", s)
    gsub(/"[^"]*"|\047[^\047]*\047|\$\([^)]*\)/, "", s)
    n = split(s, D, /[ \t]+/)
    for (i = 1; i <= n; i++) { sub(/=.*/, "", D[i]); if (D[i] ~ /^[A-Za-z_]/) OWN[fn, D[i]] = 1 }
}
function give(to, name) { if (name != "" && name != to) gives[key(fn, name)] = gives[key(fn, name)] key(fn, to) "\n" }
function large(k) { if (!(k in LARGE)) { LARGE[k] = 1; todo[++todos] = k } }

# The words of the line as the shell has them, near enough: quotes keep a blank.
function words(s,   c, i, q, d) {
    nw = 0; W[1] = ""; q = ""; d = 0
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q == "\047") { W[nw] = W[nw] c; if (c == q) q = ""; continue }
        if (c == "\\") { if (!nw) W[nw = 1] = ""; W[nw] = W[nw] c substr(s, ++i, 1); continue }
        if (c == "\047" && q == "") q = c
        else if (c == "\"") q = (q == "\"") ? "" : "\""
        else if (q == "" && c ~ /[ \t]/) { if (W[nw] != "" || !nw) W[++nw] = ""; continue }
        else if (q == "" && c ~ /[;|&]/) { W[++nw] = c; W[++nw] = ""; continue }
        if (!nw) W[nw = 1] = ""
        W[nw] = W[nw] c
    }
}

FNR == 1 { fn = FILENAME; allow = 0; mark = "" }
{
    line = $0
    if (line ~ /^[ \t]*#\[allow\(large_strip\)\]/) { allow = 1; next }
    if (match(line, /^[ \t]*#\[large\([0-9, ]+\)\]/)) { mark = substr(line, RSTART, RLENGTH); gsub(/[^0-9]+/, " ", mark); next }
    if (line ~ /^[ \t]*#/) next
    if (match(line, /^(function[ \t]+)?[A-Za-z_][A-Za-z0-9_]*[ \t]*\(\)/)) {
        fn = line; sub(/^function[ \t]+/, "", fn); sub(/[ \t]*\(\).*/, "", fn)
        FN[fn] = 1; whole_fn = allow; allow = 0
        n = split(mark, M, " "); for (i = 1; i <= n; i++) large(key(fn, M[i]))
        mark = ""
        sub(/^[^{]*\{?/, "", line)
    }
    else if (line ~ /^\}/) { fn = FILENAME; whole_fn = 0; next }
    own(line)

    # The strips on it.
    rest = line
    while (match(rest, /\$\{([A-Za-z_][A-Za-z0-9_]*|[0-9])[#%]/)) {
        name = substr(rest, RSTART + 2, RLENGTH - 3)
        after = substr(rest, RSTART + RLENGTH)
        # Characters whatever they are, which always match.
        if (after !~ /^\?+\}/ && !allow && !whole_fn) {
            shown = $0; sub(/^[ \t]+/, "", shown)
            at[++strips] = key(fn, name); where[strips] = FILENAME ":" FNR; what[strips] = shown
        }
        rest = after
    }
    allow = 0

    # What is read whole. A loop of reads takes one item of many at a time.
    if (line !~ /(^|[ \t;])(while|until)[ \t]+([A-Za-z_]+=[^ \t]*[ \t]+)*read[ \t]/ && match(line, /read[ \t][^<|;]*-[A-Za-z]*d (\047\047|"")[^<|;)]*/)) {
        n = split(substr(line, RSTART, RLENGTH), R, /[ \t]+/)
        for (i = 2; i <= n; i++) if (R[i] ~ /^[A-Za-z_][A-Za-z0-9_]*$/) large(key(fn, R[i]))
    }
    rest = line
    while (match(rest, /[A-Za-z_][A-Za-z0-9_]*="?\$\([ \t]*(cat[ \t]|<)/)) {
        name = substr(rest, RSTART, RLENGTH); sub(/=.*/, "", name); large(key(fn, name))
        rest = substr(rest, RSTART + RLENGTH)
    }

    # What is given to what: assignments, and the arguments of each call.
    words(line)
    call = ""
    for (i = 1; i <= nw; i++) {
        w = W[i]
        if (w ~ /^[;|&]$/) { call = ""; continue }
        if (match(w, /^[A-Za-z_][A-Za-z0-9_]*\+?=/)) {
            name = substr(w, 1, RLENGTH); sub(/\+?=$/, "", name)
            give(name, whole(substr(w, RLENGTH + 1)))
        }
        sub(/^("?\$\(|<\(|!|\{)/, "", w)
        if (call == "" && w ~ /^(if|then|elif|else|while|until|do|time)$/) continue
        if (call == "" && w ~ /^"?[A-Za-z_][A-Za-z0-9_${}]*"?$/) { call = w; gsub(/"/, "", call); arg = 0; continue }
        if (call == "" || w == "") continue
        arg++
        # All it was given, from here on.
        if (w == "\"$@\"") { for (name = 1; name < 9; name++) { calls[++ncalls] = call; cfrom[ncalls] = key(fn, name); carg[ncalls] = arg + name - 1 }; continue }
        name = whole(w)
        if (name != "") { calls[++ncalls] = call; cfrom[ncalls] = key(fn, name); carg[ncalls] = arg }
    }
}

END {
    # A name made at run time, `_json_${op}_${tool}`, is every one it may be.
    for (i = 1; i <= ncalls; i++) {
        if (calls[i] in FN) { gives[cfrom[i]] = gives[cfrom[i]] key(calls[i], carg[i]) "\n"; continue }
        if (calls[i] !~ /\$/) continue
        re = calls[i]; gsub(/\$\{[^}]*\}|\$[A-Za-z_]+/, ".*", re)
        for (f in FN) if (f ~ ("^" re "$")) gives[cfrom[i]] = gives[cfrom[i]] key(f, carg[i]) "\n"
    }
    for (t = 1; t <= todos; t++) {
        n = split(gives[todo[t]], G, "\n")
        for (i = 1; i < n; i++) large(G[i])
    }
    for (i = 1; i <= strips; i++)
        if ((at[i] in LARGE) && !(where[i] in SAID)) { SAID[where[i]] = 1; printf "%s\t%s\n", where[i], what[i] }
}
'

test_large_strips() {
    local -a files=()
    local where what found=0 say=log_test_warn
    ! cfg_is_true "tests.large_strips.fail_on_error" || say=log_fail
    mapfile -t files < <(_ls_files)
    if [[ "${#files[@]}" -eq 0 ]]; then
        log_fail "no file to look at under ${REPO_ROOT}"
        return
    fi
    while IFS=$'\t' read -r where what; do
        found=1
        "$say" "${where#"$REPO_ROOT"/} strips a value that may be as long as a file: ${what}"
    done < <(LC_ALL=C awk "$_LS_AWK" "${files[@]}")
    [[ "$found" -eq 1 ]] || log_pass "${#files[@]} files strip no value that may be as long as one"
}

main() {
    log_header "Strips of large values"
    refuse_other_root "large strips"
    test_large_strips
    print_summary "large strips"
    exit_with_status
}

# `NUT_CHECK_LOAD_ONLY` is the door a test uses to reach the pass over the text.
[[ -n "${NUT_CHECK_LOAD_ONLY:-}" ]] || main "$@"
