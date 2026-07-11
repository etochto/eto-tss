#!/usr/bin/env bash
# Fresh TSS install: keys, configs, compose up, host network, doctor.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TSS_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export TSS_ROOT

# shellcheck source=/dev/null
source "$TSS_ROOT/lib/defaults.sh"
# shellcheck source=/dev/null
source "$TSS_ROOT/lib/common.sh"
# shellcheck source=/dev/null
source "$TSS_ROOT/lib/xray-config.sh"
# shellcheck source=/dev/null
source "$TSS_ROOT/lib/ss-config.sh"
# shellcheck source=/dev/null
source "$TSS_ROOT/lib/host-network.sh"

echo "==> Checking / installing prerequisites..."
ensure_host_dependencies || exit 1

for cmd in docker jq openssl curl; do
  require_cmd "$cmd" || exit 1
done

COMPOSE="$(get_docker_compose)"
if ! $COMPOSE version >/dev/null 2>&1; then
  echo "❌ Docker Compose недоступен ($COMPOSE)" >&2
  exit 1
fi

echo "==> Creating directories..."
mkdir -p \
  "$TSS_ROOT/config/xray" \
  "$TSS_ROOT/config/shadowsocks" \
  "$TSS_ROOT/data/xray" \
  "$TSS_ROOT/data/shadowsocks"

echo "==> Ensuring Reality keys..."
ensure_reality_keys || {
  echo "❌ Не удалось получить валидные Reality-ключи — установка прервана" >&2
  exit 1
}

echo "==> Writing Xray config..."
write_xray_config

echo "==> Ensuring Shadowsocks config..."
ensure_ss_config

echo "==> Setting Xray runtime permissions..."
ensure_xray_runtime_permissions

echo "==> Starting containers..."
cd "$TSS_ROOT"
$COMPOSE up -d

echo "==> Waiting for containers..."
for _ in $(seq 1 30); do
  if docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^xray$' \
    && docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^shadowsocks$'; then
    break
  fi
  sleep 1
done
sleep 2

echo "==> Host network..."
if can_run_network_fix; then
  if [ "$EUID" -eq 0 ]; then
    apply_host_network
  else
    sudo bash -c "
      export TSS_ROOT='$TSS_ROOT'
      source '$TSS_ROOT/lib/defaults.sh'
      source '$TSS_ROOT/lib/common.sh'
      source '$TSS_ROOT/lib/host-network.sh'
      apply_host_network
    "
  fi
else
  echo "WARN: нет root/passwordless sudo — host network не применён."
  echo "      Выполните: sudo make repair"
fi

echo "==> Firewall ports..."
apply_firewall_ports

if [[ -x "$SCRIPT_DIR/doctor.sh" ]] || [[ -f "$SCRIPT_DIR/doctor.sh" ]]; then
  bash "$SCRIPT_DIR/doctor.sh" || exit 1
else
  echo "WARN: doctor.sh not yet installed; skip verify"
fi

echo ""
echo "✅ Install complete."
echo "Next: make user-add NAME=etochto"
