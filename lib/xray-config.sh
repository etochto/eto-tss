#!/usr/bin/env bash
# Reality keys + Xray config.json / reality_params.json builder.
# Assumes lib/defaults.sh and lib/common.sh are already sourced.
# shellcheck source=/dev/null

ensure_reality_keys() {
  mkdir -p "$CONFIG_XRAY"

  local priv_file="$CONFIG_XRAY/reality_private.key"
  local pub_file="$CONFIG_XRAY/reality_public.key"
  local priv="" pub=""

  if [ -f "$priv_file" ] && [ -f "$pub_file" ]; then
    priv=$(tr -d '\n\r' < "$priv_file")
    pub=$(tr -d '\n\r' < "$pub_file")
    if reality_keys_valid "$priv" "$pub"; then
      REALITY_PRIVATE_KEY="$priv"
      REALITY_PUBLIC_KEY="$pub"
      export REALITY_PRIVATE_KEY REALITY_PUBLIC_KEY
      return 0
    fi
  fi

  local keys_file
  keys_file=$(mktemp)
  if ! run_xray_x25519_to_file "$keys_file"; then
    rm -f "$keys_file"
    echo "❌ Не удалось сгенерировать ключи Reality (x25519)" >&2
    return 1
  fi

  parse_xray_x25519_file "$keys_file"
  rm -f "$keys_file"

  if ! reality_keys_valid "$PARSED_PRIVATE_KEY" "$PARSED_PUBLIC_KEY"; then
    echo "❌ Сгенерированные ключи Reality невалидны (placeholder запрещён)" >&2
    return 1
  fi

  printf '%s\n' "$PARSED_PRIVATE_KEY" > "$priv_file"
  printf '%s\n' "$PARSED_PUBLIC_KEY" > "$pub_file"
  chmod 600 "$priv_file"
  chmod 644 "$pub_file"

  REALITY_PRIVATE_KEY="$PARSED_PRIVATE_KEY"
  REALITY_PUBLIC_KEY="$PARSED_PUBLIC_KEY"
  export REALITY_PRIVATE_KEY REALITY_PUBLIC_KEY
}

write_xray_config() {
  require_cmd jq || return 1
  require_cmd openssl || return 1

  mkdir -p "$CONFIG_XRAY" "$DATA_XRAY"

  if ! reality_keys_valid "${REALITY_PRIVATE_KEY:-}" "${REALITY_PUBLIC_KEY:-}"; then
    if [ -f "$CONFIG_XRAY/reality_private.key" ] && [ -f "$CONFIG_XRAY/reality_public.key" ]; then
      REALITY_PRIVATE_KEY=$(tr -d '\n\r' < "$CONFIG_XRAY/reality_private.key")
      REALITY_PUBLIC_KEY=$(tr -d '\n\r' < "$CONFIG_XRAY/reality_public.key")
    fi
  fi
  if ! reality_keys_valid "${REALITY_PRIVATE_KEY:-}" "${REALITY_PUBLIC_KEY:-}"; then
    echo "❌ Нет валидных Reality-ключей — сначала ensure_reality_keys" >&2
    return 1
  fi

  resolve_reality_tcp_port
  local tcp_port="${RESOLVED_REALITY_TCP_PORT}"

  local existing_clients="[]"
  local short_ids="[]"
  if [ -f "$CONFIG_XRAY/config.json" ]; then
    existing_clients=$(jq -c '
      [.inbounds[]?
       | select(.streamSettings.security == "reality")
       | .settings.clients[]?]
      | unique_by(.email // .id)
    ' "$CONFIG_XRAY/config.json" 2>/dev/null || echo "[]")

    short_ids=$(jq -c '
      [.inbounds[]?
       | select(.streamSettings.security == "reality")
       | .streamSettings.realitySettings.shortIds[]?]
      | unique
    ' "$CONFIG_XRAY/config.json" 2>/dev/null || echo "[]")
  fi

  if [ "$(echo "$short_ids" | jq 'length')" -lt 1 ]; then
    short_ids=$(jq -nc --arg a "$(openssl rand -hex 4)" --arg b "$(openssl rand -hex 4)" '[$a, $b]')
  fi

  local flow="${REALITY_CLIENT_FLOW}"
  local tcp_clients xhttp_clients
  tcp_clients=$(echo "$existing_clients" | jq -c --arg flow "$flow" '
    map(if (.flow == null or .flow == "") then . + {flow: $flow} else . end)
  ')
  xhttp_clients=$(echo "$existing_clients" | jq -c 'map(del(.flow))')

  local enable_xhttp="${ENABLE_XHTTP:-0}"
  local tmp
  tmp=$(mktemp)

  if [ "$enable_xhttp" = "1" ]; then
    jq -n \
      --argjson tcp_port "$tcp_port" \
      --argjson xhttp_port "$REALITY_XHTTP_PORT" \
      --arg dest "$REALITY_DEST" \
      --arg sni "$REALITY_SERVER_NAMES" \
      --arg spider "${REALITY_SPIDER_X:-/}" \
      --arg pk "$REALITY_PRIVATE_KEY" \
      --argjson sids "$short_ids" \
      --arg xhttp_path "$REALITY_XHTTP_PATH" \
      --arg xhttp_mode "$REALITY_XHTTP_SERVER_MODE" \
      --argjson tcp_clients "$tcp_clients" \
      --argjson xhttp_clients "$xhttp_clients" \
      '{
        log: {
          loglevel: "warning",
          access: "/var/log/xray/access.log",
          error: "/var/log/xray/error.log"
        },
        dns: {
          queryStrategy: "UseIPv4",
          disableFallback: true,
          servers: [
            "1.1.1.1",
            "8.8.8.8",
            {
              address: "https://1.1.1.1/dns-query",
              skipFallback: true,
              queryStrategy: "UseIPv4"
            }
          ]
        },
        inbounds: [
          {
            tag: "reality-tcp-in",
            listen: "0.0.0.0",
            port: $tcp_port,
            protocol: "vless",
            settings: {
              clients: $tcp_clients,
              decryption: "none"
            },
            streamSettings: {
              network: "tcp",
              security: "reality",
              realitySettings: {
                show: false,
                dest: $dest,
                xver: 0,
                serverNames: [$sni],
                privateKey: $pk,
                shortIds: $sids,
                spiderX: $spider
              },
              sockopt: {
                tcpKeepAliveInterval: 30,
                tcpNoDelay: true
              }
            },
            sniffing: {
              enabled: true,
              destOverride: ["http", "tls", "quic", "fakedns"],
              metadataOnly: false
            }
          },
          {
            tag: "reality-xhttp-in",
            listen: "0.0.0.0",
            port: $xhttp_port,
            protocol: "vless",
            settings: {
              clients: $xhttp_clients,
              decryption: "none"
            },
            streamSettings: {
              network: "xhttp",
              xhttpSettings: {
                path: $xhttp_path,
                mode: $xhttp_mode,
                extra: {xPaddingBytes: "100-1000"}
              },
              security: "reality",
              realitySettings: {
                show: false,
                dest: $dest,
                xver: 0,
                serverNames: [$sni],
                privateKey: $pk,
                shortIds: $sids,
                spiderX: $spider
              },
              sockopt: {
                tcpKeepAliveInterval: 30,
                tcpNoDelay: true
              }
            },
            sniffing: {
              enabled: true,
              destOverride: ["http", "tls", "quic", "fakedns"],
              metadataOnly: false
            }
          }
        ],
        outbounds: [
          {
            tag: "direct",
            protocol: "freedom",
            settings: {domainStrategy: "UseIPv4"},
            streamSettings: {
              sockopt: {
                tcpKeepAliveInterval: 30,
                tcpNoDelay: true
              }
            }
          },
          {
            tag: "block",
            protocol: "blackhole",
            settings: {}
          }
        ],
        routing: {
          domainStrategy: "IPIfNonMatch",
          rules: [
            {
              type: "field",
              network: "tcp,udp",
              outboundTag: "direct"
            }
          ]
        }
      }' > "$tmp"
  else
    jq -n \
      --argjson tcp_port "$tcp_port" \
      --arg dest "$REALITY_DEST" \
      --arg sni "$REALITY_SERVER_NAMES" \
      --arg spider "${REALITY_SPIDER_X:-/}" \
      --arg pk "$REALITY_PRIVATE_KEY" \
      --argjson sids "$short_ids" \
      --argjson tcp_clients "$tcp_clients" \
      '{
        log: {
          loglevel: "warning",
          access: "/var/log/xray/access.log",
          error: "/var/log/xray/error.log"
        },
        dns: {
          queryStrategy: "UseIPv4",
          disableFallback: true,
          servers: [
            "1.1.1.1",
            "8.8.8.8",
            {
              address: "https://1.1.1.1/dns-query",
              skipFallback: true,
              queryStrategy: "UseIPv4"
            }
          ]
        },
        inbounds: [
          {
            tag: "reality-tcp-in",
            listen: "0.0.0.0",
            port: $tcp_port,
            protocol: "vless",
            settings: {
              clients: $tcp_clients,
              decryption: "none"
            },
            streamSettings: {
              network: "tcp",
              security: "reality",
              realitySettings: {
                show: false,
                dest: $dest,
                xver: 0,
                serverNames: [$sni],
                privateKey: $pk,
                shortIds: $sids,
                spiderX: $spider
              },
              sockopt: {
                tcpKeepAliveInterval: 30,
                tcpNoDelay: true
              }
            },
            sniffing: {
              enabled: true,
              destOverride: ["http", "tls", "quic", "fakedns"],
              metadataOnly: false
            }
          }
        ],
        outbounds: [
          {
            tag: "direct",
            protocol: "freedom",
            settings: {domainStrategy: "UseIPv4"},
            streamSettings: {
              sockopt: {
                tcpKeepAliveInterval: 30,
                tcpNoDelay: true
              }
            }
          },
          {
            tag: "block",
            protocol: "blackhole",
            settings: {}
          }
        ],
        routing: {
          domainStrategy: "IPIfNonMatch",
          rules: [
            {
              type: "field",
              network: "tcp,udp",
              outboundTag: "direct"
            }
          ]
        }
      }' > "$tmp"
  fi

  mv "$tmp" "$CONFIG_XRAY/config.json"
  chmod 644 "$CONFIG_XRAY/config.json"

  tmp=$(mktemp)
  jq -n \
    --arg pub "$REALITY_PUBLIC_KEY" \
    --arg priv "$REALITY_PRIVATE_KEY" \
    --argjson sids "$short_ids" \
    --arg dest "$REALITY_DEST" \
    --arg sni "$REALITY_SERVER_NAMES" \
    --argjson port "$tcp_port" \
    --argjson xhttp_port "${REALITY_XHTTP_PORT:-44321}" \
    --arg xhttp_path "${REALITY_XHTTP_PATH:-/vx}" \
    --arg flow "$flow" \
    --arg fp "$REALITY_FINGERPRINT" \
    '{
      publicKey: $pub,
      privateKey: $priv,
      shortIds: $sids,
      dest: $dest,
      serverNames: [$sni],
      port: $port,
      flow: $flow,
      fingerprint: $fp,
      xhttpPort: $xhttp_port,
      xhttpPath: $xhttp_path
    }' > "$tmp"
  mv "$tmp" "$CONFIG_XRAY/reality_params.json"
  chmod 644 "$CONFIG_XRAY/reality_params.json"

  ensure_xray_runtime_permissions
}
