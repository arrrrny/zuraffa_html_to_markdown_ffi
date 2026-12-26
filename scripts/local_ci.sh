#!/usr/bin/env bash
# Run this repository's GitHub Actions workflows through zuraffa_ci.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATH="${PUB_CACHE:-$HOME/.pub-cache}/bin:$PATH"
export PATH
# This repo standardizes on zuraffa_ci ^1.5.7 (issue #13). The engine guard
# (scripts/zci_engine.sh) defaults to ^1.0.0, so the repo pin is exported here
# and enforced by zci_engine_guard before anything runs.
: "${ZURAFFA_CI_VERSION:=^1.5.7}"
export ZURAFFA_CI_VERSION

. "$ROOT_DIR/scripts/zci_engine.sh"
zci_engine_guard || exit 2
cd "$ROOT_DIR"
exec dart pub global run zuraffa_ci:local_ci --repo "$ROOT_DIR" "$@"
