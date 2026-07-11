#!/usr/bin/env bash
# Single source of truth for profiles and defaults.
# shellcheck source=/dev/null

TSS_ROOT="${TSS_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

if [[ -f "$TSS_ROOT/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$TSS_ROOT/.env"
  set +a
fi

PROFILE="${PROFILE:-russia}"

_apply_profile_russia() {
  : "${REALITY_FINGERPRINT:=firefox}"
  : "${REALITY_DEST:=github.com:443}"
  : "${REALITY_SERVER_NAMES:=github.com}"
  : "${REALITY_PORT:=443}"
  : "${REALITY_CLIENT_FLOW:=xtls-rprx-vision}"
  : "${ENABLE_XHTTP:=1}"
  : "${REALITY_XHTTP_PORT:=44321}"
  : "${REALITY_XHTTP_PATH:=/vx}"
  : "${REALITY_XHTTP_SERVER_MODE:=auto}"
  : "${REALITY_XHTTP_CLIENT_MODE:=packet-up}"
  : "${REALITY_SPIDER_X:=/}"
  : "${REALITY_FALLBACK_TCP_PORT:=44301}"
  : "${SHADOWSOCKS_PORT:=8443}"
  : "${SHADOWSOCKS_METHOD:=chacha20-ietf-poly1305}"
}

_apply_profile_generic() {
  : "${REALITY_FINGERPRINT:=chrome}"
  : "${REALITY_DEST:=www.microsoft.com:443}"
  : "${REALITY_SERVER_NAMES:=www.microsoft.com}"
  : "${REALITY_PORT:=443}"
  : "${REALITY_CLIENT_FLOW:=xtls-rprx-vision}"
  : "${ENABLE_XHTTP:=1}"
  : "${REALITY_XHTTP_PORT:=44321}"
  : "${REALITY_XHTTP_PATH:=/vx}"
  : "${REALITY_XHTTP_SERVER_MODE:=auto}"
  : "${REALITY_XHTTP_CLIENT_MODE:=packet-up}"
  : "${REALITY_SPIDER_X:=/}"
  : "${REALITY_FALLBACK_TCP_PORT:=44301}"
  : "${SHADOWSOCKS_PORT:=8443}"
  : "${SHADOWSOCKS_METHOD:=chacha20-ietf-poly1305}"
}

# shellcheck disable=SC2317 # exit runs when file is executed, not sourced
case "$PROFILE" in
  russia)  _apply_profile_russia ;;
  generic) _apply_profile_generic ;;
  *) echo "Unknown PROFILE=$PROFILE (russia|generic)" >&2; return 1 2>/dev/null || exit 1 ;;
esac

: "${XRAY_IMAGE:=ghcr.io/xtls/xray-core:latest}"
: "${XRAY_DOCKER_IMAGE:=$XRAY_IMAGE}"
export PROFILE REALITY_FINGERPRINT REALITY_DEST REALITY_SERVER_NAMES REALITY_PORT \
  REALITY_CLIENT_FLOW ENABLE_XHTTP REALITY_XHTTP_PORT REALITY_XHTTP_PATH \
  REALITY_XHTTP_SERVER_MODE REALITY_XHTTP_CLIENT_MODE REALITY_SPIDER_X \
  REALITY_FALLBACK_TCP_PORT SHADOWSOCKS_PORT SHADOWSOCKS_METHOD \
  XRAY_IMAGE XRAY_DOCKER_IMAGE TSS_ROOT
