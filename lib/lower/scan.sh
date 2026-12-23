#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/lower/scan.sh - where the functions of a shell file begin and end
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# What `bin/nut-lower` reads a lowered file with: the text outside every
# function, for what it calls as it loads, and the file without the functions
# nothing calls. Both ask where a function ends, and one scan answers.
#
# A function ends at the brace that closes its block, and a brace is a block's
# only where the shell reads it as a command word. So the scan follows what the
# shell is inside of from line to line: quotes of each kind, expansions,
# captures, arithmetic, here documents and comments. An awk program quoted over
# forty lines is one word of the function that holds it, whatever its braces.

[ -n "${_NUTSHELL_LOWER_SCAN_SH:-}" ] && return 0
_NUTSHELL_LOWER_SCAN_SH=1

# The scan, as awk. `scan(line)` takes the next line of a file and leaves:
#   BARE    the line without its comment
#   blocks  how many blocks are open, added to
#   opened  set to 1 where the line opened one
# and what is open at its end in the stack of `K`, `sp` deep: `p` a capture or a
# process substitution, `t` one in back quotes, `a` arithmetic, `b` an expansion
# in braces, `d`, `q` and `Q` text in double, single and `$'` quotes.
_NL_SCAN='
    function push(kind) { sp++; K[sp] = kind; P[sp] = 0; C[sp] = 0 }

    # A word of a command ended. The words a command may follow leave the next
    # one a command word too.
    function _endword() {
        if (w == "") return
        if (cmd) {
            if (w == "case") C[sp]++
            else if (w == "esac" && C[sp] > 0) C[sp]--
            if (w !~ /^(if|then|elif|else|fi|while|until|do|done|esac|time)$/) cmd = 0
        }
        w = ""
    }

    # The word after `<<`, from i: what ends the here document, its quotes gone.
    function heredoc(s, i,   c, q, word) {
        HTAB[hn + 1] = (substr(s, i, 1) == "-")
        if (HTAB[hn + 1]) i++
        while (substr(s, i, 1) ~ /[ \t]/) i++
        q = ""; word = ""
        for (; i <= length(s); i++) {
            c = substr(s, i, 1)
            if (q != "") { if (c == q) q = ""; else word = word c; continue }
            if (c == "\"" || c == "\047") { q = c; continue }
            if (c == "\\") { i++; word = word substr(s, i, 1); continue }
            if (c ~ /[ \t;&|<>()]/) break
            word = word c
        }
        hn++; HEND[hn] = word
        return i - 1
    }

    function scan(s,   n, i, c, nx, k, prev, line) {
        BARE = s
        if (hn > 0 && hopen) {
            line = s
            if (HTAB[hi]) sub(/^\t+/, "", line)
            if (line == HEND[hi]) { hi++; if (hi > hn) { hn = 0; hopen = 0 } }
            return
        }
        if (!cont) { cmd = 1; w = "" }
        cont = 0
        # Most lines hold nothing that is more than a word.
        if (sp == 0 && hn == 0 && s !~ /["\047`$\\#{}<(]/) {
            if (s !~ /(^|[^A-Za-z0-9_])(case|esac)([^A-Za-z0-9_]|$)/) return
        }
        n = length(s); prev = " "
        for (i = 1; i <= n; i++) {
            c = substr(s, i, 1); k = (sp > 0) ? K[sp] : ""

            if (k == "q") { if (c == "\047") sp--; prev = c; continue }
            if (c == "\\") {
                if (i == n) { cont = 1; _endword(); return }
                i++; w = w "\\"; prev = "\\"; continue
            }
            if (k == "Q") { if (c == "\047") sp--; prev = c; continue }

            nx = substr(s, i + 1, 1)
            if (c == "$") {
                w = w c
                if (nx == "(" && substr(s, i + 2, 1) == "(") { push("a"); P[sp] = 2; i += 2; prev = "("; continue }
                if (nx == "(") { _endword(); cmd = 0; push("p"); cmd = 1; i++; prev = "("; continue }
                if (nx == "{") { push("b"); i++; prev = "{"; continue }
                if (nx == "\047" && k != "d" && k != "b") { push("Q"); i++; prev = nx; continue }
                # `$#` and `$$` are whole.
                if (nx == "#" || nx == "$") i++
                prev = c; continue
            }
            if (c == "`") {
                if (k == "t") { _endword(); sp--; cmd = 0 } else { w = w c; _endword(); push("t"); cmd = 1 }
                prev = c; continue
            }
            if (k == "d") { if (c == "\"") sp--; prev = c; continue }
            if (c == "\"") { w = w c; push("d"); prev = c; continue }
            if (c == "\047") {
                w = w c; push("q"); prev = c; continue
            }
            if (k == "b") { if (c == "}") sp--; prev = c; continue }
            if (k == "a") {
                if (c == "(") P[sp]++
                else if (c == ")" && --P[sp] == 0) sp--
                prev = c; continue
            }

            # A command, at the top or in a capture.
            if (c == "#" && prev ~ /[ \t;&|()]/) { BARE = substr(s, 1, i - 1); break }
            if (c == " " || c == "\t") { _endword(); prev = c; continue }
            if (c == "<" && nx == "<") {
                _endword()
                if (substr(s, i + 2, 1) == "<") i += 2
                else { i = heredoc(s, i + 2) }
                prev = " "; continue
            }
            if ((c == "<" || c == ">") && nx == "(") { _endword(); push("p"); cmd = 1; i++; prev = "("; continue }
            if (c == "<" || c == ">") { _endword(); prev = c; continue }
            if (c == ";" || c == "&" || c == "|") { _endword(); cmd = 1; prev = c; continue }
            if (c == "(") {
                if (nx == "(" && w == "" && cmd) { push("a"); P[sp] = 2; i++; cmd = 0; prev = c; continue }
                _endword(); P[sp]++; cmd = 1; prev = c; continue
            }
            if (c == ")") {
                _endword(); cmd = 1; prev = c
                if (P[sp] > 0) P[sp]--
                # A pattern of a `case` closes nothing it did not open.
                else if (C[sp] == 0 && k == "p") { sp--; cmd = 0; w = "$" }
                continue
            }
            if ((c == "{" || c == "}") && cmd && w == "" && (nx == "" || nx ~ /[ \t;&|<>()]/)) {
                if (sp == 0) { if (c == "{") { blocks++; opened = 1 } else blocks-- }
                prev = c; continue
            }
            if (c == "!" && cmd && w == "" && nx ~ /[ \t]/) { prev = c; continue }
            w = w c; prev = c
        }
        if (sp == 0 || K[sp] == "p" || K[sp] == "t") _endword()
        if (hn > 0) { hopen = 1; hi = 1 }
    }

    # The name of the function the next line defines, where it defines one: a
    # line of the name alone, with its brace or without.
    function defines(s) {
        if (sp > 0 || hopen || cont) return ""
        if (s !~ /^[ \t]*(function[ \t]+)?[a-zA-Z_][a-zA-Z0-9_-]*[ \t]*\(\)[ \t]*\{?[ \t]*$/) return ""
        sub(/^[ \t]*/, "", s); sub(/^function[ \t]+/, "", s); sub(/[ \t]*\(\).*$/, "", s)
        return s
    }

    # Each line of the file, as `line(text, name)`: the name of the function it
    # is part of, or none. A name whose block does not follow, as with a body in
    # parentheses, is held back until that is known and is no function here.
    {
        if (!infn && held == "" && (fn = defines($0)) != "") { infn = 1; opened = 0; base = blocks }
        scan($0)
        if (infn && !opened) {
            if (held == "" || BARE ~ /^[ \t]*$/) { held = held $0 "\n"; next }
            infn = 0
        }
        if (held != "") { m = split(held, H, "\n"); held = ""; for (j = 1; j < m; j++) line(H[j], H[j], infn ? fn : "") }
        line($0, BARE, infn ? fn : "")
        if (infn && blocks <= base) infn = 0
    }
    END { if (held != "") { m = split(held, H, "\n"); for (j = 1; j < m; j++) line(H[j], H[j], "") } }
'

# The text of a file outside every function, without its comments, which is what
# runs as it loads. A comment here names half the library in prose.
#
# Usage: _nl_outside <file> -> prints it
#[pub(lib)]
_nl_outside() {
    awk "$_NL_SCAN"'
        function line(text, bare, name) { if (name == "" && bare ~ /[^ \t]/) print bare }
    ' "$1"
}

# A file without the functions a list does not name, and everything else where
# it was, since nothing here can tell what the rest was for.
#
# Usage: _nl_shake <file> <list> -> prints it; <list> holds one name a line
#[pub(lib)]
_nl_shake() {
    # Through a file and not `-v`: a variable of awk cannot hold a newline.
    awk -v keepfile="$2" "$_NL_SCAN"'
        BEGIN { while ((getline kept < keepfile) > 0) if (kept != "") KEEP[kept] = 1 }
        function line(text, bare, name) { if (name == "" || (name in KEEP)) print text }
    ' "$1"
}
