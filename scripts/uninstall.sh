#!/usr/bin/env bash
# Tear down containers and host network mutations. Optional config/data wipe.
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

echo "==> Uninstall TSS"

COMPOSE="$(get_docker_compose)"
cd "$TSS_ROOT"

echo "==> Stopping containers (compose down)..."
if $COMPOSE version >/dev/null 2>&1; then
  $COMPOSE down || echo "⚠️  compose down returned non-zero"
else
  echo "⚠️  Docker Compose unavailable — skip compose down"
fi

echo "==> Removing host network mutations..."
if can_run_network_fix; then
  if [ "$EUID" -eq 0 ]; then
    remove_host_network
  else
    sudo bash -c "
      export TSS_ROOT='$TSS_ROOT'
      source '$TSS_ROOT/lib/defaults.sh'
      source '$TSS_ROOT/lib/common.sh'
      source '$TSS_ROOT/lib/host-network.sh'
      remove_host_network
    "
  fi
  echo "✅ host network cleaned"
else
  echo "⚠️  нет root/passwordless sudo — host network не снят полностью."
  echo "   Выполните: sudo bash $SCRIPT_DIR/uninstall.sh"
  # Best-effort without root (sysctl rm may fail silently)
  remove_host_network || true
fi

if [[ "${CONFIRM:-}" == "yes" ]]; then
  echo "==> Wiping config/* and data/* (CONFIRM=yes)..."
  rm -rf "${TSS_ROOT}/config/"* "${TSS_ROOT}/data/"* 2>/dev/null || true
  mkdir -p \
    "$TSS_ROOT/config/xray" \
    "$TSS_ROOT/config/shadowsocks" \
    "$TSS_ROOT/data/xray" \
    "$TSS_ROOT/data/shadowsocks"
  touch \
    "$TSS_ROOT/config/xray/.gitkeep" \
    "$TSS_ROOT/config/shadowsocks/.gitkeep" \
    "$TSS_ROOT/data/xray/.gitkeep" \
    "$TSS_ROOT/data/shadowsocks/.gitkeep"
  echo "✅ config/ and data/ wiped; .gitkeep dirs recreated"
else
  echo ""
  echo "Configs preserved (config/, data/)."
  echo "To wipe them too: CONFIRM=yes $0"
  echo "Or: CONFIRM=yes make uninstall"
fi

echo ""
echo "✅ Uninstall complete."
