#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/modgraph/scan.sh - reading one module for the graph
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# Loaded by `lib/modgraph.sh`. Reads a file for what it declares, defines and
# calls, in one awk pass.

[ -n "${_NUTSHELL_MODGRAPH_SCAN_SH:-}" ] && return 0
_NUTSHELL_MODGRAPH_SCAN_SH=1

use deps

# One awk pass per file. The shape this replaced asked the file a question at a
# time: a sed, then three grep pipelines, then `attr_has` and `attr_arg` for
# every function found, each of which read the whole file again in bash. Around
# seven hundred full reads for a library this size, and the analysis is a
# single linear scan of the text.
#
# Attributes are tracked as pending state as the scan walks, which is the same
# thing `attr_on` does, done once for every definition rather than once per
# definition per query.
# Usage: _mg_scan <file> -> prints declares, defines, calls and vis, one a line
#[pub(super)]
_mg_scan() {
    awk '
        # An attribute line: remember it, do not clear anything.
        /^[[:space:]]*#\[[a-z_][a-z0-9_]*(\(.*\))?\][[:space:]]*$/ {
            line = $0
            sub(/^[[:space:]]*#\[/, "", line)
            sub(/\][[:space:]]*$/, "", line)
            name = line; arg = ""
            if (match(line, /\(.*\)$/)) {
                arg  = substr(line, RSTART + 1, RLENGTH - 2)
                name = substr(line, 1, RSTART - 1)
            }
            if (name == "pub") pending_pub = (arg == "" ? "pub" : arg)
            next
        }

        # A declaration of intent.
        # A `use` where it is a command word, which is at the start of the
        # line or after `&&`, `||`, `;` or `{`. `json.sh` writes
        # `deps_has jq && use super::json::impl::jq`, and anchoring to the line
        # start missed all three of those, which is why the graph reported the
        # whole `json::impl` tree as reachable from nothing.
        #
        # The comment is cut first. Matching `use` anywhere in the raw line
        # reads every sentence with the word "use" in it as a declaration, and
        # the prose in these very files produced forty-odd of them.
        #
        # Each name is then checked for the shape of a module name, which is
        # what tells a real declaration from `use strict;` inside the perl
        # program that `json::impl::perl` passes to `perl -e`: a trailing semicolon
        # is not part of a module name.
        {
            uline = $0
            sub(/#.*$/, "", uline)
            if (uline ~ /(^|&&|\|\||;|\{)[[:space:]]*use[[:space:]]+/) {
                sub(/^.*(&&|\|\||;|\{)[[:space:]]*use[[:space:]]+/, "", uline)
                sub(/^[[:space:]]*use[[:space:]]+/, "", uline)
                n = split(uline, parts, /[[:space:]]+/)
                for (i = 1; i <= n; i++) {
                    cand = parts[i]
                    if (cand == "") continue
                    # `super::` is relative to the module declaring it and
                    # resolves to the same name without it.
                    sub(/^super::/, "", cand)
                    if (cand ~ /^[A-Za-z_][A-Za-z0-9_-]*(::[A-Za-z_][A-Za-z0-9_-]*)*$/)
                        declares[cand] = 1
                }
                next
            }
        }

        # `nut_reload <module>` is a declaration too. It is how a module picks
        # an implementation at first call and swaps itself for it, and it names
        # the module literally for exactly this reason: a name built from a
        # variable would be invisible here, which the note above the call sites
        # in `fs.sh` says in as many words.
        #
        # Without this the three `fs::impl::stat_*` modules were reachable from
        # nothing and `fs` was calling into a module it never declared, six
        # findings that were the graph not looking rather than the code being
        # wrong. `super::` is relative and is resolved against the caller.
        /nut_reload[[:space:]]+[a-zA-Z_:]/ {
            line = $0
            sub(/^.*nut_reload[[:space:]]+/, "", line)
            sub(/[[:space:]].*$/, "", line)
            sub(/#.*$/, "", line)
            gsub(/["\047]/, "", line)
            if (line != "") {
                sub(/^super::/, "", line)
                declares[line] = 1
            }
        }

        # A definition. Consumes whatever attributes were pending.
        /^[[:space:]]*[a-zA-Z_][a-zA-Z0-9_]*\(\)/ {
            fn = $0
            sub(/^[[:space:]]*/, "", fn)
            sub(/\(\).*$/, "", fn)
            defines[fn] = 1
            if (pending_pub != "") vis[fn] = pending_pub
            pending_pub = ""
        }

        # Prose and blank lines do not break a run of attributes; anything else
        # does, so a stray marker cannot drift onto an unrelated definition.
        {
            stripped = $0
            gsub(/[[:space:]]/, "", stripped)
            if (stripped != "" && $0 !~ /^[[:space:]]*#/) pending_pub = ""
        }

        # Calls, and only calls. Every module-prefixed token used to count,
        # which meant a local named `in_section` read as a call to a function
        # of that name in whichever module happened to define one. Now a token
        # counts only in command position: first word of the line, or first
        # after a separator that starts a new command.
        {
            code = $0
            sub(/#.*$/, "", code)
            # Turn command separators into line breaks, so "first word of a
            # command" becomes "first word of a segment".
            gsub(/\$\(/, "\n", code)
            # Process substitution too. Without it `done < <(attr_find ...)`
            # was not a call, so `test` recorded no calls into `attr` at all
            # and a module reaching into another only that way passed the
            # contract check untouched.
            gsub(/[<>]\(/, "\n", code)
            gsub(/[;|&`]/, "\n", code)
            gsub(/\(\)/, "", code)
            n = split(code, segs, "\n")
            for (si = 1; si <= n; si++) {
                seg = segs[si]
                sub(/^[[:space:]]+/, "", seg)
                # Shell keywords introduce a command rather than being one.
                while (match(seg, /^(if|then|else|elif|while|until|do|done|fi|!|\{|\}|\[\[)[[:space:]]+/)) {
                    seg = substr(seg, RSTART + RLENGTH)
                    sub(/^[[:space:]]+/, "", seg)
                }
                if (match(seg, /^_?[a-z][a-z0-9]*_[a-z0-9_]+/)) {
                    word = substr(seg, RSTART, RLENGTH)
                    rest = substr(seg, RSTART + RLENGTH, 1)
                    # An assignment is not a call.
                    if (rest != "=") calls[word] = 1
                }
            }
        }

        END {
            d = ""; for (k in declares) d = d k " "
            f = ""; for (k in defines)  f = f k " "
            c = ""; for (k in calls)    c = c k " "
            v = ""; for (k in vis)      v = v k "=" vis[k] " "
            printf "declares\t%s\n", d
            printf "defines\t%s\n",  f
            printf "calls\t%s\n",    c
            printf "vis\t%s\n",      v
        }
    ' "$1" 2>/dev/null
}
