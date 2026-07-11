#!/usr/bin/env bash
# Shadowsocks single-credential config helpers (ssserver-rust).
# One shared password per server; rotating invalidates previous ss:// links.
# Assumes lib/defaults.sh and lib/common.sh are already sourced (CONFIG_SS, SHADOWSOCKS_PORT, SHADOWSOCKS_METHOD).
# shellcheck source=/dev/null

_ss_random_password() {
  openssl rand -base64 24 | tr -d "=+/" | cut -c1-22
}

_write_ss_config_file() {
  local password="$1"
  mkdir -p "$CONFIG_SS"
  cat > "$CONFIG_SS/config.json" <<EOF
{
  "servers": [
    {
      "server": "0.0.0.0",
      "server_port": ${SHADOWSOCKS_PORT},
      "password": "${password}",
      "method": "${SHADOWSOCKS_METHOD}",
      "timeout": 300,
      "fast_open": false,
      "mode": "tcp_and_udp"
    }
  ]
}
EOF
  chmod 644 "$CONFIG_SS/config.json"
}

ensure_ss_config() {
  require_cmd openssl || return 1
  mkdir -p "$CONFIG_SS"

  if [[ "${ROTATE_SS:-}" != "1" ]] && [[ -f "$CONFIG_SS/config.json" ]]; then
    local existing_password=""
    if command -v jq &>/dev/null; then
      existing_password=$(jq -r '.servers[0].password // empty' "$CONFIG_SS/config.json" 2>/dev/null)
    else
      existing_password=$(grep -o '"password"[[:space:]]*:[[:space:]]*"[^"]*"' "$CONFIG_SS/config.json" 2>/dev/null \
        | head -1 | sed 's/.*"\([^"]*\)"$/\1/')
    fi
    if [[ -n "$existing_password" ]]; then
      return 0
    fi
  fi

  local password
  password=$(_ss_random_password)
  _write_ss_config_file "$password"
}

rotate_ss_password() {
  require_cmd openssl || return 1
  require_cmd jq || return 1

  local password name tmp
  password=$(_ss_random_password)
  _write_ss_config_file "$password"

  name="${NAME:-default}"
  mkdir -p "$CONFIG_SS"
  tmp=$(mktemp)
  jq -n \
    --arg name "$name" \
    --argjson port "${SHADOWSOCKS_PORT}" \
    --arg method "${SHADOWSOCKS_METHOD}" \
    '{name: $name, port: $port, method: $method}' > "$tmp"
  mv "$tmp" "$CONFIG_SS/active.json"
  chmod 644 "$CONFIG_SS/active.json"
}

print_ss_link() {
  require_cmd jq || return 1

  if [[ ! -f "$CONFIG_SS/config.json" ]]; then
    echo "❌ Нет config.json Shadowsocks" >&2
    return 1
  fi

  local password method port name server_ip host encoded link
  password=$(jq -r '.servers[0].password // empty' "$CONFIG_SS/config.json")
  method=$(jq -r '.servers[0].method // empty' "$CONFIG_SS/config.json")
  port=$(jq -r '.servers[0].server_port // empty' "$CONFIG_SS/config.json")

  if [[ -z "$password" ]]; then
    echo "❌ Нет пароля в config.json" >&2
    return 1
  fi

  method="${method:-$SHADOWSOCKS_METHOD}"
  port="${port:-$SHADOWSOCKS_PORT}"
  name="${NAME:-default}"
  if [[ -f "$CONFIG_SS/active.json" ]]; then
    local active_name
    active_name=$(jq -r '.name // empty' "$CONFIG_SS/active.json" 2>/dev/null)
    [[ -n "$active_name" ]] && name="$active_name"
  fi

  server_ip="YOUR_SERVER_IP"
  if declare -f get_server_ip &>/dev/null; then
    server_ip=$(get_server_ip 2>/dev/null || echo "YOUR_SERVER_IP")
  fi

  host="$server_ip"
  if declare -f format_ip_for_url &>/dev/null; then
    host=$(format_ip_for_url "$server_ip")
  fi

  encoded=$(echo -n "${method}:${password}" | base64 -w 0 2>/dev/null \
    || echo -n "${method}:${password}" | base64 | tr -d '\n')
  link="ss://${encoded}@${host}:${port}#${name}"
  echo "$link"
}
