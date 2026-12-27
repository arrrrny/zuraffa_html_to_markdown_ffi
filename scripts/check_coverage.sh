#!/usr/bin/env bash
# check_coverage.sh — the line-coverage gate, through `zuraffa_ci`.
#
# The gate itself lives in `zuraffa_ci` (`zci coverage`): one published
# implementation, a one-line adapter per repository. This file is that adapter —
# it measures nothing itself, it hands off. Implements the fleet rule
# (arrrrny/zuraffa#2510): `bash scripts/check_coverage.sh --min "$(cat
# coverage-floor.txt)"`.
#
# What the engine does, i.e. what used to be ~120 lines in `zuraffa_core`:
#
#   * it runs the suite with coverage collection and formats the report to lcov;
#   * it measures ONLY this package's own `lib/` — the lcov also carries every
#     transitive dependency (pub-cache) and the test files themselves, and
#     summing those measures nothing;
#   * it closes the completeness hole: `dart test --coverage` records only the
#     files that were COMPILED, so a lib source no test imports is absent from
#     the report and would pass vacuously. A throwaway bootstrap test importing
#     every non-generated, non-`part of` lib source joins the same run. It lives
#     in a temp directory, never in this checkout — and the tree is
#     byte-identical afterwards;
#   * it names every uncovered line, and treats a red suite as no verdict at all.
#
# Usage:
#   bash scripts/check_coverage.sh [--min <percent>] [--lcov <path>]
#
# `--min` defaults to 100. The committed floor is `coverage-floor.txt`; CI and
# the fleet read it — `bash scripts/check_coverage.sh --min "$(cat coverage-floor.txt)"`.
#
# Floor normalization: this repository's `coverage-floor.txt` (shipped by PR #15,
# issue #17) carries a comment header plus `FLOOR_PCT=62.20` — the format its
# Dart tool `tool/check_coverage_floor.dart` reads — not a bare number. The fleet
# rule feeds the whole file to `--min`, so when `--min` is not a bare number the
# adapter extracts the floor (FLOOR_PCT= line, else a bare-number line) and
# passes that to the engine. A bare-number floor (every other repo) passes
# through untouched.
#
# Exit codes: 0 pass (or nothing to cover yet), 1 below --min, 2 usage, 3 the
# suite itself failed red.
#
# Where the engine comes from, in order:
#   1. $ZURAFFA_CI_PACKAGE        — an explicit checkout
#   2. a sibling ../zuraffa_ci    — the usual development layout
#   3. the published package      — `dart pub global activate` once, then run
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Pinned to this repo's zuraffa_ci ^1.5.7 (matches scripts/local_ci.sh and
# ci.yml); override via ZURAFFA_CI_VERSION. A caret lets the engine drift
# between CI runs, and a stale global activation of any older version may
# predate `coverage --lcov`.
CI_VERSION="${ZURAFFA_CI_VERSION:-^1.5.7}"

MIN=100
LCOV="coverage/lcov.info"
while [ $# -gt 0 ]; do
    case "$1" in
        --min)
            [ $# -ge 2 ] || { echo "check_coverage: --min needs a value" >&2; exit 2; }
            MIN="$2"; shift 2 ;;
        --lcov)
            [ $# -ge 2 ] || { echo "check_coverage: --lcov needs a value" >&2; exit 2; }
            LCOV="$2"; shift 2 ;;
        -h|--help) sed -n '2,44p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "check_coverage: unknown argument: $1" >&2; exit 2 ;;
    esac
done

# The fleet rule passes the whole coverage-floor.txt to --min. When that is not
# a bare number (this repo's FLOOR_PCT= form), extract the floor. Other repos'
# bare-number files fall through unchanged.
normalize_floor() {
    local raw="$1" v
    # Already a bare number?
    if printf '%s' "$raw" | grep -qE '^[0-9]+(\.[0-9]+)?[[:space:]]*$'; then
        printf '%s' "$raw"; return 0
    fi
    # FLOOR_PCT=<number> line (this repo's coverage-floor.txt).
    v="$(printf '%s' "$raw" |
        sed -n 's/^[[:space:]]*FLOOR_PCT[[:space:]]*=[[:space:]]*\([0-9]*\(\.[0-9]*\)\?[[:space:]]*\)$/\1/p' |
        head -1)"
    if [ -n "$v" ]; then printf '%s' "$v"; return 0; fi
    # Last resort: a line that is just a number.
    v="$(printf '%s' "$raw" | grep -E '^[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*$' |
        head -1 | tr -d '[:space:]')"
    if [ -n "$v" ]; then printf '%s' "$v"; return 0; fi
    return 1
}

MIN_RAW="$MIN"
MIN="$(normalize_floor "$MIN_RAW")" || {
    echo "check_coverage: could not read a coverage floor from --min value: $MIN_RAW" >&2
    exit 2
}

command -v dart >/dev/null 2>&1 || { echo "check_coverage: dart is required" >&2; exit 2; }

args=(coverage --min "$MIN" --lcov "$LCOV")

PACKAGE_DIR=""
if [ -n "${ZURAFFA_CI_PACKAGE:-}" ]; then
    PACKAGE_DIR="$ZURAFFA_CI_PACKAGE"
elif [ -f "$ROOT_DIR/../zuraffa_ci/pubspec.yaml" ]; then
    PACKAGE_DIR="$ROOT_DIR/../zuraffa_ci"
fi

if [ -n "$PACKAGE_DIR" ]; then
    if [ ! -f "$PACKAGE_DIR/pubspec.yaml" ]; then
        echo "check_coverage: no zuraffa_ci at $PACKAGE_DIR" >&2
        echo "check_coverage: unset ZURAFFA_CI_PACKAGE or point it at a checkout" >&2
        exit 2
    fi
    cd "$PACKAGE_DIR"
    # Pin the absolute path: the caller's relative PACKAGE_DIR means something
    # else once we return to ROOT_DIR below.
    PACKAGE_DIR="$PWD"
    # Name the revision being run. The ceiling keeps `git rev-parse` inside the
    # package: without it a package that is not its own checkout reports the
    # consumer's HEAD.
    echo "check_coverage: zuraffa_ci $(GIT_CEILING_DIRECTORIES="$PWD/.." git rev-parse --short HEAD 2>/dev/null || echo unknown)" >&2
    # `zci coverage` measures the package it is STARTED in, so run from the
    # consumer root. The sibling's entrypoint is addressed by path: its own
    # package config resolves there, while `dart run zuraffa_ci:zci` would
    # resolve from this package, which does not depend on zuraffa_ci.
    cd "$ROOT_DIR"
    exec dart run "$PACKAGE_DIR/bin/zci.dart" "${args[@]}"
fi

# Activate only when the installed engine does not satisfy the pin. Compare by
# semver, not string: the activated "1.5.10" satisfies "^1.5.7" but is not
# string-equal, and re-activating needlessly can hit a pub credential error.
if dart pub global run zuraffa_ci:zci version --satisfies "$CI_VERSION" >/dev/null 2>&1; then
    : # a satisfying engine is already active
else
    echo "check_coverage: activating zuraffa_ci $CI_VERSION (installed does not satisfy)" >&2
    dart pub global activate zuraffa_ci "$CI_VERSION" >&2
fi

cd "$ROOT_DIR"
exec dart pub global run zuraffa_ci:zci "${args[@]}"
