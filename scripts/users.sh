#!/usr/bin/env bash
# User management: add|del|list|links
# Env from Make: NAME, SS, PROTOCOL
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TSS_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export TSS_ROOT

# shellcheck source=/dev/null
source "$TSS_ROOT/lib/defaults.sh"
# shellcheck source=/dev/null
source "$TSS_ROOT/lib/common.sh"
# shellcheck source=/dev/null
source "$TSS_ROOT/lib/ss-config.sh"

XRAY_CONFIG="$CONFIG_XRAY/config.json"
REALITY_PARAMS="$CONFIG_XRAY/reality_params.json"

_require_name() {
  [[ -n "${NAME:-}" ]] || { echo "NAME= required" >&2; exit 1; }
}

_require_xray_config() {
  require_cmd jq || exit 1
  [[ -f "$XRAY_CONFIG" ]] || {
    echo "❌ Нет $XRAY_CONFIG — сначала make install" >&2
    exit 1
  }
}

_restart_xray() {
  local compose
  compose=$(get_docker_compose)
  cd "$TSS_ROOT"
  ensure_xray_runtime_permissions
  $compose up -d xray
}

_restart_shadowsocks() {
  local compose
  compose=$(get_docker_compose)
  cd "$TSS_ROOT"
  $compose up -d shadowsocks
}

_add_reality_client() {
  local uuid="$1"
  local flow="${REALITY_CLIENT_FLOW}"
  local indices idx network existing tmp

  indices=$(jq -r '
    [.inbounds | to_entries[]
     | select(.value.streamSettings.security == "reality")
     | .key]
    | join(" ")
  ' "$XRAY_CONFIG")

  if [[ -z "$indices" ]]; then
    echo "❌ Reality inbound не найден" >&2
    exit 1
  fi

  for idx in $indices; do
    network=$(jq -r ".inbounds[$idx].streamSettings.network // \"tcp\"" "$XRAY_CONFIG")
    existing=$(jq --arg email "$NAME" \
      ".inbounds[$idx].settings.clients[]? | select(.email == \$email) | .email" \
      "$XRAY_CONFIG" 2>/dev/null || true)
    tmp=$(mktemp)
    if [[ "$network" == "xhttp" ]]; then
      if [[ -n "$existing" ]]; then
        jq --arg email "$NAME" --arg id "$uuid" \
          "(.inbounds[$idx].settings.clients[] | select(.email == \$email) | .id) = \$id |
           (.inbounds[$idx].settings.clients[] | select(.email == \$email)) |= del(.flow)" \
          "$XRAY_CONFIG" > "$tmp"
      else
        jq --arg email "$NAME" --arg id "$uuid" \
          ".inbounds[$idx].settings.clients += [{\"id\": \$id, \"email\": \$email}]" \
          "$XRAY_CONFIG" > "$tmp"
      fi
    else
      if [[ -n "$existing" ]]; then
        jq --arg email "$NAME" --arg id "$uuid" --arg flow "$flow" \
          "(.inbounds[$idx].settings.clients[] | select(.email == \$email) | .id) = \$id |
           (.inbounds[$idx].settings.clients[] | select(.email == \$email) | .flow) = \$flow" \
          "$XRAY_CONFIG" > "$tmp"
      else
        jq --arg email "$NAME" --arg id "$uuid" --arg flow "$flow" \
          ".inbounds[$idx].settings.clients += [{\"id\": \$id, \"email\": \$email, \"flow\": \$flow}]" \
          "$XRAY_CONFIG" > "$tmp"
      fi
    fi
    mv "$tmp" "$XRAY_CONFIG"
  done
  chmod 644 "$XRAY_CONFIG"
}

_remove_reality_client() {
  local tmp
  tmp=$(mktemp)
  jq --arg email "$NAME" '
    .inbounds |= map(
      if .streamSettings.security == "reality" then
        .settings.clients = ((.settings.clients // []) | map(select(.email != $email)))
      else . end
    )
  ' "$XRAY_CONFIG" > "$tmp"
  mv "$tmp" "$XRAY_CONFIG"
  chmod 644 "$XRAY_CONFIG"
}

cmd_add() {
  _require_name

  if [[ "${PROTOCOL:-}" == "shadowsocks" ]]; then
    rotate_ss_password
    print_ss_link
    _restart_shadowsocks
    return
  fi

  _require_xray_config

  local uuid
  uuid=$(generate_user_uuid) || {
    echo "❌ Не удалось сгенерировать UUID" >&2
    exit 1
  }

  _add_reality_client "$uuid"
  _restart_xray

  if [[ "${SS:-}" == "1" ]]; then
    rotate_ss_password
    _restart_shadowsocks
  fi

  cmd_links
}

cmd_del() {
  _require_name
  _require_xray_config
  _remove_reality_client
  _restart_xray
  echo "✅ Пользователь $NAME удалён из Reality"
}

cmd_list() {
  _require_xray_config

  echo "🔷 Xray Reality (TCP):"
  local emails
  emails=$(jq -r '
    [.inbounds[]
     | select(.streamSettings.security == "reality"
              and ((.streamSettings.network // "tcp") == "tcp"))
     | .settings.clients[]?
     | .email // empty]
    | unique
    | .[]
  ' "$XRAY_CONFIG" 2>/dev/null || true)

  if [[ -z "$emails" ]]; then
    echo "  (нет пользователей)"
  else
    while IFS= read -r email; do
      [[ -n "$email" ]] && echo "  - $email"
    done <<< "$emails"
  fi

  if [[ -f "$CONFIG_SS/active.json" ]]; then
    local ss_name
    ss_name=$(jq -r '.name // empty' "$CONFIG_SS/active.json" 2>/dev/null || true)
    if [[ -n "$ss_name" ]]; then
      echo ""
      echo "🔶 Shadowsocks active: $ss_name"
    fi
  fi
}

cmd_links() {
  _require_name
  _require_xray_config

  local uuid
  uuid=$(jq -r --arg email "$NAME" '
    [.inbounds[].settings.clients[]? | select(.email == $email) | .id]
    | map(select(. != null and . != ""))
    | .[0] // empty
  ' "$XRAY_CONFIG")

  if ! is_valid_uuid "$uuid"; then
    echo "❌ UUID для $NAME не найден в config.json" >&2
    exit 1
  fi

  local port pbk sid sni fp flow
  if [[ -f "$REALITY_PARAMS" ]]; then
    port=$(jq -r '.port' "$REALITY_PARAMS")
    pbk=$(jq -r '.publicKey' "$REALITY_PARAMS" | tr -d '\n\r')
    sid=$(jq -r '.shortIds[0]' "$REALITY_PARAMS")
    sni=$(jq -r '.serverNames[0]' "$REALITY_PARAMS")
    fp=$(jq -r '.fingerprint // empty' "$REALITY_PARAMS")
    flow=$(jq -r '.flow // empty' "$REALITY_PARAMS")
  else
    port=$(jq -r '
      [.inbounds[] | select(.streamSettings.security == "reality"
        and ((.streamSettings.network // "tcp") == "tcp"))]
      | .[0].port // 443
    ' "$XRAY_CONFIG")
    pbk=$(tr -d '\n\r' < "$CONFIG_XRAY/reality_public.key" 2>/dev/null || true)
    sid=$(jq -r '
      [.inbounds[] | select(.streamSettings.security == "reality")]
      | .[0].streamSettings.realitySettings.shortIds[0] // empty
    ' "$XRAY_CONFIG")
    sni=$(jq -r '
      [.inbounds[] | select(.streamSettings.security == "reality")]
      | .[0].streamSettings.realitySettings.serverNames[0] // empty
    ' "$XRAY_CONFIG")
    fp=""
    flow=""
  fi

  fp="${fp:-$REALITY_FINGERPRINT}"
  flow="${flow:-$REALITY_CLIENT_FLOW}"

  if is_placeholder_reality_key "$pbk"; then
    echo "❌ Public Key Reality — placeholder. Запустите: make repair" >&2
    exit 1
  fi

  local server_ip host
  server_ip=$(get_server_ip 2>/dev/null || echo "YOUR_SERVER_IP")
  [[ -z "$server_ip" ]] && server_ip="YOUR_SERVER_IP"
  host=$(format_ip_for_url "$server_ip")

  echo ""
  echo "📋 Пользователь: $NAME"
  echo "  UUID: $uuid"
  echo "  Public Key: $pbk"
  echo "  Short ID: $sid"
  echo "  SNI: $sni"
  echo ""
  echo "🔗 TCP+Reality+Vision:"
  echo "vless://${uuid}@${host}:${port}?encryption=none&security=reality&sni=${sni}&fp=${fp}&pbk=${pbk}&sid=${sid}&type=tcp&flow=${flow}&packetEncoding=xudp#${NAME}-tcp"

  local xhttp_present xhttp_port xhttp_path xhttp_mode
  xhttp_present=$(jq -r '
    [.inbounds[] | select(.streamSettings.security == "reality"
      and .streamSettings.network == "xhttp")]
    | length
  ' "$XRAY_CONFIG")

  if [[ "$xhttp_present" -gt 0 ]]; then
    xhttp_port=$(jq -r --argjson default "${REALITY_XHTTP_PORT:-44321}" '
      [.inbounds[] | select(.tag == "reality-xhttp-in" or .streamSettings.network == "xhttp")]
      | .[0].port // $default
    ' "$XRAY_CONFIG")
    xhttp_path=$(jq -r --arg default "${REALITY_XHTTP_PATH:-/vx}" '
      [.inbounds[] | select(.streamSettings.network == "xhttp")]
      | .[0].streamSettings.xhttpSettings.path // $default
    ' "$XRAY_CONFIG")
    if [[ -f "$REALITY_PARAMS" ]]; then
      local params_path
      params_path=$(jq -r '.xhttpPath // empty' "$REALITY_PARAMS")
      [[ -n "$params_path" ]] && xhttp_path="$params_path"
    fi
    xhttp_mode="${REALITY_XHTTP_CLIENT_MODE:-packet-up}"

    echo ""
    echo "🔗 XHTTP+Reality:"
    echo "vless://${uuid}@${host}:${xhttp_port}?encryption=none&security=reality&sni=${sni}&fp=${fp}&pbk=${pbk}&sid=${sid}&type=xhttp&path=${xhttp_path}&mode=${xhttp_mode}#${NAME}-xhttp"
  fi

  # SS link: after add with SS=1 always print; for links only if active.json name matches
  local print_ss=0
  if [[ "${SS:-}" == "1" ]] || [[ "${PROTOCOL:-}" == "shadowsocks" ]]; then
    print_ss=1
  elif [[ -f "$CONFIG_SS/active.json" ]]; then
    local active_name
    active_name=$(jq -r '.name // empty' "$CONFIG_SS/active.json" 2>/dev/null || true)
    [[ "$active_name" == "$NAME" ]] && print_ss=1
  fi

  if [[ "$print_ss" -eq 1 ]] && [[ -f "$CONFIG_SS/config.json" ]]; then
    local ss_pass
    ss_pass=$(jq -r '.servers[0].password // empty' "$CONFIG_SS/config.json" 2>/dev/null || true)
    if [[ -n "$ss_pass" ]]; then
      echo ""
      echo "🔗 Shadowsocks:"
      print_ss_link
    fi
  fi
}

usage() {
  echo "Usage: users.sh add|del|list|links" >&2
  echo "  Env: NAME=… [SS=1] [PROTOCOL=shadowsocks]" >&2
  exit 1
}

main() {
  local cmd="${1:-}"
  case "$cmd" in
    add)   cmd_add ;;
    del)   cmd_del ;;
    list)  cmd_list ;;
    links) cmd_links ;;
    *)     usage ;;
  esac
}

main "$@"
