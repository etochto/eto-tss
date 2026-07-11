#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

export TSS_ROOT="$TMP"
mkdir -p "$TSS_ROOT"

# shellcheck source=/dev/null
source "$ROOT/lib/defaults.sh"
# shellcheck source=/dev/null
source "$ROOT/lib/common.sh"
# Re-bind paths to temp root (common/defaults may have used ROOT at source time)
TSS_ROOT="$TMP"
CONFIG_XRAY="$TSS_ROOT/config/xray"
DATA_XRAY="$TSS_ROOT/data/xray"
# shellcheck source=/dev/null
source "$ROOT/lib/xray-config.sh"

ensure_reality_keys || { echo "SKIP keygen unavailable"; exit 0; }
write_xray_config

jq empty "$CONFIG_XRAY/config.json"

reality_count=$(jq '[.inbounds[] | select(.streamSettings.security == "reality")] | length' "$CONFIG_XRAY/config.json")
[[ "$reality_count" -ge 1 ]]

if [[ "${ENABLE_XHTTP}" == "1" ]]; then
  [[ "$reality_count" -eq 2 ]]
  jq -e '.inbounds[] | select(.tag == "reality-xhttp-in")' "$CONFIG_XRAY/config.json" >/dev/null
fi

jq -e '.inbounds[] | select(.tag == "reality-tcp-in")' "$CONFIG_XRAY/config.json" >/dev/null
jq empty "$CONFIG_XRAY/reality_params.json"

echo "OK test-xray-config-dry"
