#!/usr/bin/env bash
# Port management: show|set|firewall
# Env from Make: PROTOCOL, PORT
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TSS_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export TSS_ROOT

# shellcheck source=/dev/null
source "$TSS_ROOT/lib/defaults.sh"
# shellcheck source=/dev/null
source "$TSS_ROOT/lib/common.sh"
# shellcheck source=/dev/null
source "$TSS_ROOT/lib/host-network.sh"

XRAY_CONFIG="$CONFIG_XRAY/config.json"
REALITY_PARAMS="$CONFIG_XRAY/reality_params.json"
SS_CONFIG="$CONFIG_SS/config.json"

_restart_service() {
  local service="$1"
  local compose
  compose=$(get_docker_compose)
  cd "$TSS_ROOT"
  $compose up -d "$service"
}

cmd_show() {
  require_cmd jq || exit 1

  echo "📊 Текущие порты:"
  echo ""

  if [[ -f "$XRAY_CONFIG" ]]; then
    local tcp_port xhttp_port
    tcp_port=$(jq -r '
      [.inbounds[] | select(.streamSettings.security == "reality"
        and ((.streamSettings.network // "tcp") == "tcp"))]
      | .[0].port // empty
    ' "$XRAY_CONFIG" 2>/dev/null || true)
    xhttp_port=$(jq -r '
      [.inbounds[] | select(.streamSettings.security == "reality"
        and .streamSettings.network == "xhttp")]
      | .[0].port // empty
    ' "$XRAY_CONFIG" 2>/dev/null || true)

    if [[ -n "$tcp_port" && "$tcp_port" != "null" ]]; then
      echo "🔷 Reality TCP:  $tcp_port/tcp"
    else
      echo "🔷 Reality TCP:  не настроен"
    fi

    if [[ -n "$xhttp_port" && "$xhttp_port" != "null" ]]; then
      echo "🔷 Reality XHTTP: $xhttp_port/tcp"
    else
      echo "🔷 Reality XHTTP: не настроен"
    fi
  else
    echo "🔷 Reality TCP:  не настроен"
    echo "🔷 Reality XHTTP: не настроен"
  fi

  if [[ -f "$SS_CONFIG" ]]; then
    local ss_port
    ss_port=$(jq -r '.servers[0].server_port // empty' "$SS_CONFIG" 2>/dev/null || true)
    if [[ -n "$ss_port" && "$ss_port" != "null" ]]; then
      echo "🔶 Shadowsocks:  $ss_port/tcp+udp"
    else
      echo "🔶 Shadowsocks:  не настроен"
    fi
  else
    echo "🔶 Shadowsocks:  не настроен"
  fi
}

cmd_set() {
  require_cmd jq || exit 1

  local protocol="${PROTOCOL:-}"
  local port="${PORT:-}"

  [[ -n "$protocol" ]] || { echo "PROTOCOL=xray|shadowsocks required" >&2; exit 1; }
  [[ -n "$port" ]] || { echo "PORT= required" >&2; exit 1; }
  [[ "$port" =~ ^[0-9]+$ ]] || { echo "PORT must be a number" >&2; exit 1; }

  local tmp

  case "$protocol" in
    xray)
      [[ -f "$XRAY_CONFIG" ]] || {
        echo "❌ Нет $XRAY_CONFIG — сначала make install" >&2
        exit 1
      }

      local old_port idx
      idx=$(jq '
        [.inbounds | to_entries[]
         | select(.value.streamSettings.security == "reality"
                  and ((.value.streamSettings.network // "tcp") == "tcp"))]
        | .[0].key // empty
      ' "$XRAY_CONFIG")

      if [[ -z "$idx" || "$idx" == "null" ]]; then
        echo "❌ Reality TCP inbound не найден" >&2
        exit 1
      fi

      old_port=$(jq -r ".inbounds[$idx].port" "$XRAY_CONFIG")
      tmp=$(mktemp)
      jq --argjson port "$port" --argjson idx "$idx" \
        '.inbounds[$idx].port = $port' \
        "$XRAY_CONFIG" > "$tmp"
      mv "$tmp" "$XRAY_CONFIG"
      chmod 644 "$XRAY_CONFIG"

      if [[ -f "$REALITY_PARAMS" ]]; then
        tmp=$(mktemp)
        jq --argjson port "$port" '.port = $port' "$REALITY_PARAMS" > "$tmp"
        mv "$tmp" "$REALITY_PARAMS"
        chmod 644 "$REALITY_PARAMS"
      fi

      echo "✅ Reality TCP: $old_port → $port"
      ensure_xray_runtime_permissions
      _restart_service xray
      ;;

    shadowsocks)
      [[ -f "$SS_CONFIG" ]] || {
        echo "❌ Нет $SS_CONFIG — сначала make install" >&2
        exit 1
      }

      local old_ss
      old_ss=$(jq -r '.servers[0].server_port // empty' "$SS_CONFIG")
      tmp=$(mktemp)
      jq --argjson port "$port" '.servers[0].server_port = $port' "$SS_CONFIG" > "$tmp"
      mv "$tmp" "$SS_CONFIG"
      chmod 644 "$SS_CONFIG"

      if [[ -f "$CONFIG_SS/active.json" ]]; then
        tmp=$(mktemp)
        jq --argjson port "$port" '.port = $port' "$CONFIG_SS/active.json" > "$tmp"
        mv "$tmp" "$CONFIG_SS/active.json"
        chmod 644 "$CONFIG_SS/active.json"
      fi

      echo "✅ Shadowsocks: ${old_ss:-?} → $port"
      _restart_service shadowsocks
      ;;

    *)
      echo "PROTOCOL must be xray or shadowsocks" >&2
      exit 1
      ;;
  esac

  echo "💡 Обновите firewall: make ports ACTION=firewall"
}

cmd_firewall() {
  # Prefer resolved TCP port from live config when available
  if [[ -f "$XRAY_CONFIG" ]] && command -v jq &>/dev/null; then
    local live_tcp
    live_tcp=$(jq -r '
      [.inbounds[] | select(.streamSettings.security == "reality"
        and ((.streamSettings.network // "tcp") == "tcp"))]
      | .[0].port // empty
    ' "$XRAY_CONFIG" 2>/dev/null || true)
    if [[ -n "$live_tcp" && "$live_tcp" != "null" ]]; then
      # shellcheck disable=SC2034 # consumed by apply_firewall_ports
      RESOLVED_REALITY_TCP_PORT="$live_tcp"
    fi

    local live_xhttp
    live_xhttp=$(jq -r '
      [.inbounds[] | select(.streamSettings.security == "reality"
        and .streamSettings.network == "xhttp")]
      | .[0].port // empty
    ' "$XRAY_CONFIG" 2>/dev/null || true)
    if [[ -n "$live_xhttp" && "$live_xhttp" != "null" ]]; then
      # shellcheck disable=SC2034 # consumed by apply_firewall_ports
      REALITY_XHTTP_PORT="$live_xhttp"
      # shellcheck disable=SC2034 # consumed by apply_firewall_ports
      ENABLE_XHTTP=1
    fi
  fi

  if [[ -f "$SS_CONFIG" ]] && command -v jq &>/dev/null; then
    local live_ss
    live_ss=$(jq -r '.servers[0].server_port // empty' "$SS_CONFIG" 2>/dev/null || true)
    if [[ -n "$live_ss" && "$live_ss" != "null" ]]; then
      # shellcheck disable=SC2034 # consumed by apply_firewall_ports
      SHADOWSOCKS_PORT="$live_ss"
    fi
  fi

  apply_firewall_ports
}

usage() {
  echo "Usage: ports.sh show|set|firewall" >&2
  echo "  set: PROTOCOL=xray|shadowsocks PORT=<port>" >&2
  exit 1
}

main() {
  local cmd="${1:-}"
  case "$cmd" in
    show)     cmd_show ;;
    set)      cmd_set ;;
    firewall) cmd_firewall ;;
    *)        usage ;;
  esac
}

main "$@"
