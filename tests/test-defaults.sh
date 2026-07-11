#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export TSS_ROOT="$ROOT"
# shellcheck source=/dev/null
source "$ROOT/lib/defaults.sh"
[[ "$PROFILE" == "russia" ]]
[[ "$REALITY_FINGERPRINT" == "firefox" ]]
[[ "$REALITY_DEST" == "github.com:443" ]]
[[ "$SHADOWSOCKS_PORT" == "8443" ]]
[[ "$ENABLE_XHTTP" == "1" ]]
env -i TSS_ROOT="$ROOT" PROFILE=generic bash -c 'source "'"$ROOT"'/lib/defaults.sh"; [[ "$REALITY_FINGERPRINT" == "chrome" ]]'
echo "OK test-defaults"
