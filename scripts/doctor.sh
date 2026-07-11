#!/usr/bin/env bash
# Health check: containers, config, Reality, routing, IP-block heuristics.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TSS_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export TSS_ROOT

# shellcheck source=/dev/null
source "$TSS_ROOT/lib/defaults.sh"
# shellcheck source=/dev/null
source "$TSS_ROOT/lib/common.sh"

CRITICAL=0
WARN=0

crit() { echo "❌ $1"; CRITICAL=$((CRITICAL + 1)); }
warn() { echo "⚠️  $1"; WARN=$((WARN + 1)); }
ok() { echo "✅ $1"; }

CONFIG_JSON="$CONFIG_XRAY/config.json"
ACCESS_LOG="$DATA_XRAY/access.log"

echo "🔎 doctor"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# --- Prerequisites ---
if ! command -v docker >/dev/null; then
  crit "docker missing"
else
  ok "docker available"
fi

if ! command -v jq >/dev/null; then
  crit "jq missing"
else
  ok "jq available"
fi

# --- Containers ---
names="$(docker ps --format '{{.Names}}' 2>/dev/null || true)"
for c in xray shadowsocks; do
  if echo "$names" | grep -qx "$c"; then
    ok "container $c running"
  else
    crit "container $c not running"
  fi
done

# --- config.json + Reality ---
if [[ ! -f "$CONFIG_JSON" ]]; then
  crit "missing $CONFIG_JSON"
elif ! command -v jq >/dev/null; then
  : # already counted
elif ! jq empty "$CONFIG_JSON" 2>/dev/null; then
  crit "config.json invalid JSON"
else
  ok "config.json valid JSON"

  reality_count="$(jq '[.inbounds[]? | select(.streamSettings.security=="reality")] | length' "$CONFIG_JSON" 2>/dev/null || echo 0)"
  if [[ "${reality_count:-0}" -gt 0 ]]; then
    ok "Reality inbounds: $reality_count"
  else
    crit "no Reality inbounds (count=0)"
  fi

  # Keys: files + config privateKey
  priv_file="$CONFIG_XRAY/reality_private.key"
  pub_file="$CONFIG_XRAY/reality_public.key"
  priv="$(tr -d '\n\r' < "$priv_file" 2>/dev/null || true)"
  pub="$(tr -d '\n\r' < "$pub_file" 2>/dev/null || true)"
  cfg_priv="$(jq -r '[.inbounds[]? | select(.streamSettings.security=="reality")][0].streamSettings.realitySettings.privateKey // empty' "$CONFIG_JSON" 2>/dev/null || true)"

  if [[ ! -f "$priv_file" ]] || [[ ! -f "$pub_file" ]]; then
    crit "Reality key files missing"
  elif ! reality_keys_valid "$priv" "$pub"; then
    crit "Reality key files are placeholder/invalid"
  elif is_placeholder_reality_key "$cfg_priv"; then
    crit "Reality privateKey in config.json is placeholder/invalid"
  else
    ok "Reality keys ok (files + config)"
  fi

  # Ports listening: CRITICAL if none; WARN if partial
  reality_ports="$(jq -r '[.inbounds[]? | select(.streamSettings.security=="reality") | .port] | unique | .[]' "$CONFIG_JSON" 2>/dev/null || true)"
  port_total=0
  port_ok=0
  if [[ -z "$reality_ports" ]]; then
    crit "no Reality ports in config"
  else
    while IFS= read -r port; do
      [[ -z "$port" ]] && continue
      port_total=$((port_total + 1))
      if ss -tln "sport = :${port}" 2>/dev/null | grep -q LISTEN; then
        ok "Reality port ${port} listening"
        port_ok=$((port_ok + 1))
      else
        echo "   port ${port} not listening"
      fi
    done <<< "$reality_ports"

    if [[ "$port_ok" -eq 0 ]]; then
      crit "no Reality ports listening ($port_total configured)"
    elif [[ "$port_ok" -lt "$port_total" ]]; then
      warn "partial Reality listen: $port_ok/$port_total ports"
    fi
  fi

  # TCP Reality clients missing Vision flow
  missing_flow="$(jq -r --arg flow "${REALITY_CLIENT_FLOW:-xtls-rprx-vision}" '
    [.inbounds[]?
      | select(.streamSettings.security=="reality")
      | select((.streamSettings.network // "tcp") == "tcp")
      | .settings.clients[]?
      | select((.flow // "") != $flow)
      | (.email // .id // "?")
    ] | length
  ' "$CONFIG_JSON" 2>/dev/null || echo 0)"
  if [[ "${missing_flow:-0}" -gt 0 ]]; then
    warn "TCP Reality clients missing flow=${REALITY_CLIENT_FLOW:-xtls-rprx-vision}: $missing_flow"
  else
    tcp_clients="$(jq '[.inbounds[]?
      | select(.streamSettings.security=="reality")
      | select((.streamSettings.network // "tcp") == "tcp")
      | .settings.clients[]?] | length' "$CONFIG_JSON" 2>/dev/null || echo 0)"
    if [[ "${tcp_clients:-0}" -gt 0 ]]; then
      ok "TCP Reality clients have flow=${REALITY_CLIENT_FLOW:-xtls-rprx-vision}"
    else
      ok "no TCP Reality clients to check for flow"
    fi
  fi
fi

# --- Routing layer ---
if can_run_network_fix; then
  if check_routing_layer; then
    ok "routing layer (forward/NAT/FORWARD/UFW)"
  else
    _fail_part=$(routing_layer_status 2>/dev/null || true)
    crit "routing layer not configured (${_fail_part:-unknown}) → sudo make repair"
  fi
else
  warn "no root/passwordless sudo — routing layer not checked → sudo make repair"
fi

# --- IP-block heuristics (always print; informational) ---
echo ""
echo "📡 IP-block heuristics"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

if [[ -f "$ACCESS_LOG" ]]; then
  if [[ ! -s "$ACCESS_LOG" ]]; then
    echo "   access.log exists but empty (no client traffic yet)"
  else
    echo "   access.log (last 12 lines):"
    tail -12 "$ACCESS_LOG" 2>/dev/null | sed 's/^/   /' || true

    sample="$(tail -200 "$ACCESS_LOG" 2>/dev/null || true)"
    accepted_n="$(printf '%s\n' "$sample" | grep -c 'accepted' 2>/dev/null || true)"
    rejected_n="$(printf '%s\n' "$sample" | grep -ciE 'reject|failed|denied|invalid' 2>/dev/null || true)"
    retry_n="$(printf '%s\n' "$sample" | grep -ciE 'retry|reconnect|too many|rate' 2>/dev/null || true)"
    accepted_n="${accepted_n:-0}"
    rejected_n="${rejected_n:-0}"
    retry_n="${retry_n:-0}"
    echo "   peek (last ~200 lines): accepted=$accepted_n reject-ish=$rejected_n retry-ish=$retry_n"
    if [[ "$retry_n" -gt 5 ]] || [[ "$rejected_n" -gt 10 ]]; then
      echo "   note: elevated reject/retry patterns — possible client retry storm or DPI"
    elif [[ "$accepted_n" -gt 0 ]]; then
      echo "   note: server accepts connections; if client has no internet → path/DPI, not local NAT"
    fi
  fi
else
  echo "   no access.log at $ACCESS_LOG (best-effort skip)"
fi

server_ip="$(get_server_ip 2>/dev/null || true)"
tcp_port="${REALITY_PORT:-443}"
xhttp_port="${REALITY_XHTTP_PORT:-44321}"
if [[ -f "$CONFIG_JSON" ]] && command -v jq >/dev/null && jq empty "$CONFIG_JSON" 2>/dev/null; then
  tcp_from_cfg="$(jq -r '[.inbounds[]?
    | select(.streamSettings.security=="reality")
    | select((.streamSettings.network // "tcp") == "tcp")
    | .port] | first // empty' "$CONFIG_JSON" 2>/dev/null || true)"
  xhttp_from_cfg="$(jq -r '[.inbounds[]?
    | select(.streamSettings.security=="reality")
    | select((.streamSettings.network // "") == "xhttp" or (.streamSettings.xhttpSettings != null))
    | .port] | first // empty' "$CONFIG_JSON" 2>/dev/null || true)"
  [[ -n "$tcp_from_cfg" ]] && tcp_port="$tcp_from_cfg"
  [[ -n "$xhttp_from_cfg" ]] && xhttp_port="$xhttp_from_cfg"
fi
ip_display="${server_ip:-<server-ip>}"

echo ""
echo "   Client checklist (run from a RU network):"
echo "   • TCP to Reality port:  nc -vz $ip_display $tcp_port"
echo "   • TCP to XHTTP port:    nc -vz $ip_display $xhttp_port"
echo "   • Plain HTTPS to IP:    curl -vk --connect-timeout 5 https://$ip_display/"
echo ""
echo "   Recommendation matrix:"
echo "   ┌─────────────────────────────────────────────┬──────────────────────────────────────┐"
echo "   │ Observation                                 │ Suggest                              │"
echo "   ├─────────────────────────────────────────────┼──────────────────────────────────────┤"
echo "   │ Other VPS works, this IP dead from RU       │ Consider changing VPS                │"
echo "   │ IP reachable, Reality dies ~15-20KB         │ DPI → profile/XHTTP/dest/fp          │"
echo "   │ Blacklist only                              │ Reputation; may still work           │"
echo "   └─────────────────────────────────────────────┴──────────────────────────────────────┘"
echo ""
echo "   Honest note: without RU-side measurement, no hard \"IP blocked\" claim."

# --- Summary ---
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
if [[ "$CRITICAL" -eq 0 ]]; then
  echo "✅ doctor: PASS"
  [[ "$WARN" -gt 0 ]] && echo "   (warnings: $WARN)"
  exit 0
else
  echo "❌ doctor: FAIL (critical=$CRITICAL warnings=$WARN)"
  exit 1
fi
