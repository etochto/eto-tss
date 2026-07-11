#!/usr/bin/env bash
# Host forwarding, NAT, sysctl, BBR, and UFW port helpers.
# Assumes lib/defaults.sh and lib/common.sh are already sourced.
# shellcheck source=/dev/null

TSS_COMMENT="TSS_SERVER"
SYSCTL_FORWARDING="/etc/sysctl.d/99-tss-forwarding.conf"
SYSCTL_BBR="/etc/sysctl.d/99-tss-bbr.conf"
SYSCTL_XRAY_PORTS="/etc/sysctl.d/99-xray-unprivileged-ports.conf"

if ! declare -F get_default_interface &>/dev/null; then
  get_default_interface() {
    local iface=""
    iface=$(ip -4 route show default 2>/dev/null | awk '{print $5; exit}')
    if [ -z "$iface" ]; then
      iface=$(ip route 2>/dev/null | awk '/default/ {print $5; exit}')
    fi
    echo "$iface"
  }
fi

if ! declare -F check_nat_masquerade &>/dev/null; then
  check_nat_masquerade() {
    local iface="${1:-$(get_default_interface)}"
    [ -n "$iface" ] || return 1
    if iptables -t nat -C POSTROUTING -o "$iface" -j MASQUERADE 2>/dev/null; then
      return 0
    fi
    if iptables -t nat -C POSTROUTING -o "$iface" -m comment --comment "$TSS_COMMENT" -j MASQUERADE 2>/dev/null; then
      return 0
    fi
    iptables -t nat -S POSTROUTING 2>/dev/null | grep -qE -- "-o[ ]+${iface}([ ]|$).*-j MASQUERADE"
  }
fi

if ! declare -F check_forward_policy &>/dev/null; then
  check_forward_policy() {
    local policy
    policy=$(iptables -L FORWARD -n 2>/dev/null | awk '/^Chain FORWARD/{print $4}' | tr -d '()')
    [ "$policy" = "ACCEPT" ]
  }
fi

if ! declare -F check_ufw_forward_policy &>/dev/null; then
  check_ufw_forward_policy() {
    if ! command -v ufw &>/dev/null || [ ! -f /etc/default/ufw ]; then
      return 0
    fi
    if ! ufw status 2>/dev/null | grep -q "Status: active"; then
      return 0
    fi
    local policy
    policy=$(grep "^DEFAULT_FORWARD_POLICY=" /etc/default/ufw 2>/dev/null | cut -d'"' -f2)
    [ -z "$policy" ] && policy=$(grep "^DEFAULT_FORWARD_POLICY=" /etc/default/ufw 2>/dev/null | cut -d"'" -f2)
    [ "$policy" = "ACCEPT" ]
  }
fi

_iptables_supports_comment() {
  iptables -m comment --help &>/dev/null 2>&1
}

_check_nat_masquerade_tss() {
  local iface="${1:-$(get_default_interface)}"
  [ -n "$iface" ] || return 1
  if _iptables_supports_comment; then
    iptables -t nat -C POSTROUTING -o "$iface" -m comment --comment "$TSS_COMMENT" -j MASQUERADE 2>/dev/null && return 0
  fi
  check_nat_masquerade "$iface"
}

_add_nat_masquerade() {
  local iface="$1"
  [ -n "$iface" ] || return 1

  if _check_nat_masquerade_tss "$iface"; then
    return 0
  fi

  if _iptables_supports_comment; then
    iptables -t nat -A POSTROUTING -o "$iface" -m comment --comment "$TSS_COMMENT" -j MASQUERADE
  else
    iptables -t nat -A POSTROUTING -o "$iface" -j MASQUERADE
  fi

  if command -v ip6tables &>/dev/null; then
    if ! ip6tables -t nat -C POSTROUTING -o "$iface" -j MASQUERADE 2>/dev/null; then
      ip6tables -t nat -A POSTROUTING -o "$iface" -j MASQUERADE 2>/dev/null || true
    fi
  fi
}

_remove_nat_masquerade_tss() {
  local iface="${1:-$(get_default_interface)}"
  local removed=0

  if [ -z "$iface" ]; then
    echo "⚠️  Не удалось определить интерфейс — MASQUERADE не тронут" >&2
    return 1
  fi

  if _iptables_supports_comment; then
    while iptables -t nat -C POSTROUTING -o "$iface" -m comment --comment "$TSS_COMMENT" -j MASQUERADE 2>/dev/null; do
      iptables -t nat -D POSTROUTING -o "$iface" -m comment --comment "$TSS_COMMENT" -j MASQUERADE
      removed=1
    done
  fi

  if [ "$removed" -eq 1 ]; then
    echo "✅ Удалён NAT MASQUERADE (comment: $TSS_COMMENT) на $iface"
    return 0
  fi

  if check_nat_masquerade "$iface"; then
    echo "⚠️  На $iface остаётся MASQUERADE без comment $TSS_COMMENT — не удаляем (мог быть добавлен вручную или старым скриптом)" >&2
  fi
}

_apply_ufw_forward_policy() {
  local iface="$1"
  if ! command -v ufw &>/dev/null || [ ! -f /etc/default/ufw ]; then
    return 0
  fi

  local ufw_forward
  ufw_forward=$(grep "^DEFAULT_FORWARD_POLICY=" /etc/default/ufw 2>/dev/null | cut -d'"' -f2)
  if [ "$ufw_forward" != "ACCEPT" ]; then
    sed -i 's/^DEFAULT_FORWARD_POLICY=".*"/DEFAULT_FORWARD_POLICY="ACCEPT"/' /etc/default/ufw
    echo "✅ UFW DEFAULT_FORWARD_POLICY → ACCEPT"
    ufw reload >/dev/null 2>&1 || true
  fi

  if ufw status 2>/dev/null | grep -q "Status: active"; then
    ufw route allow in on "$iface" out on "$iface" 2>/dev/null || true
  fi
}

_apply_forward_accept() {
  if ! check_forward_policy; then
    iptables -P FORWARD ACCEPT
    echo "✅ iptables FORWARD → ACCEPT"
  fi
  if command -v ip6tables &>/dev/null; then
    ip6tables -P FORWARD ACCEPT 2>/dev/null || true
  fi
}

_apply_bbr() {
  cat > "$SYSCTL_BBR" <<'EOF'
# TSS: TCP BBR (managed by eto-tss lib/host-network.sh)
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF
  sysctl -p "$SYSCTL_BBR" 2>/dev/null || true
  modprobe tcp_bbr 2>/dev/null || true
  echo "✅ BBR: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo 'n/a')"
}

apply_host_network() {
  if [ "$EUID" -ne 0 ]; then
    echo "❌ apply_host_network: нужен root (sudo)" >&2
    return 1
  fi

  cat > "$SYSCTL_FORWARDING" <<'EOF'
# TSS: enable forwarding (managed by eto-tss lib/host-network.sh)
net.ipv4.ip_forward=1
net.ipv6.conf.all.forwarding=1
net.ipv4.ip_unprivileged_port_start=0
EOF
  sysctl -p "$SYSCTL_FORWARDING" >/dev/null 2>&1 || sysctl -p "$SYSCTL_FORWARDING" 2>/dev/null || true
  echo "✅ $SYSCTL_FORWARDING"

  local main_iface
  main_iface=$(get_default_interface)
  if [ -z "$main_iface" ]; then
    echo "❌ Не удалось определить интерфейс по умолчанию" >&2
    return 1
  fi
  echo "   Интерфейс: $main_iface"

  _add_nat_masquerade "$main_iface"
  echo "✅ NAT MASQUERADE на $main_iface"

  _apply_ufw_forward_policy "$main_iface"
  _apply_forward_accept

  _apply_bbr
  return 0
}

_ufw_is_active() {
  command -v ufw &>/dev/null && ufw status 2>/dev/null | grep -q "Status: active"
}

apply_firewall_ports() {
  local reality_tcp_port="${RESOLVED_REALITY_TCP_PORT:-$REALITY_PORT}"
  local cmds=()

  cmds+=("ufw allow ${reality_tcp_port}/tcp")

  if [ "${ENABLE_XHTTP:-0}" = "1" ]; then
    cmds+=("ufw allow ${REALITY_XHTTP_PORT}/tcp")
  fi

  cmds+=("ufw allow ${SHADOWSOCKS_PORT}/tcp")
  cmds+=("ufw allow ${SHADOWSOCKS_PORT}/udp")

  if _ufw_is_active; then
    local cmd
    for cmd in "${cmds[@]}"; do
      echo "🔧 $cmd"
      $cmd >/dev/null 2>&1
    done
    echo "✅ Порты открыты в UFW"
    return 0
  fi

  echo "⚠️  UFW не активен — выполните вручную:"
  local cmd
  for cmd in "${cmds[@]}"; do
    echo "  sudo $cmd"
  done
}

remove_host_network() {
  rm -f "$SYSCTL_FORWARDING" "$SYSCTL_BBR" "$SYSCTL_XRAY_PORTS"

  if [ "$EUID" -ne 0 ]; then
    echo "⚠️  remove_host_network: sysctl удалены; для NAT нужен root" >&2
    return 0
  fi

  _remove_nat_masquerade_tss "$(get_default_interface)"
  return 0
}
