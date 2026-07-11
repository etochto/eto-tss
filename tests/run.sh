#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
for test in "$ROOT"/test-*.sh; do
  bash "$test"
done
