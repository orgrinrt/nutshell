#!/usr/bin/env nutshell
# =============================================================================
# nutshell/examples/checks/check_resolver_current.sh - What is generated matches its source
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# `resolver` is generated from `lib.nut` by `bin/nut-gen-resolver`. A
# generated file is a second place the same fact lives, and the second place
# goes stale silently: somebody adds a module to the manifest, the resolver
# does not know about it, and the failure arrives as a module that cannot be
# found rather than as anything pointing at the manifest.
#
# So derived has to mean checkable rather than remembered. This regenerates and
# compares. It reads no state and makes no judgement: either the generator
# produces what is committed, or it does not.
#
# `package.nut` is the same of `nut.toml`, by `bin/nut-gen-package`: `init` takes
# the version and the features from it, and reads the manifest through toml, ten
# times slower, for as long as the two disagree.
#
# Nothing loads `resolver` yet. That is deliberate and it is why this check
# exists now rather than later: a generated file with no consumer is exactly
# the one that rots, and it has to already be correct on the day `use` starts
# reading it.
#
# Usage: ./examples/checks/check_resolver_current.sh
# =============================================================================

use check-runner

# test_current <generator> <generated> <source> -> a pass or a fail for that file
test_current() {
    local GEN="${NUTSHELL_ROOT}/bin/$1" OUT="${NUTSHELL_ROOT}/$2"
    if [ ! -x "$GEN" ]; then
        log_fail "no generator at ${GEN}"
        return
    fi
    if [ ! -r "$OUT" ]; then
        log_fail "no generated $2 at ${OUT}; run $1 > $2"
        return
    fi

    local tmp; tmp="$(mktemp "${TMPDIR:-/tmp}/nut-res.XXXXXX")"
    if ! "$GEN" "$NUTSHELL_ROOT" > "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        log_fail "the generator refused the manifest"
        return
    fi

    if diff -q "$tmp" "$OUT" >/dev/null 2>&1; then
        log_pass "the $2 matches $3"
    else
        # Named rather than counted. A reader wants to know which row moved,
        # and the diff is the shortest way to say it.
        log_fail "$2 is stale against $3"
        diff "$OUT" "$tmp" 2>/dev/null | head -12 | while IFS= read -r l; do
            log_substep "$l"
        done
        log_substep "regenerate: bin/$1 > $2"
    fi
    rm -f "$tmp"
}

main() {
    load_config 2>/dev/null || true
    test_current nut-gen-resolver resolver lib.nut
    test_current nut-gen-package package.nut nut.toml
    print_summary "generated files"
    exit_with_status
}

[[ -n "${NUT_CHECK_LOAD_ONLY:-}" ]] || main "$@"
