#!/usr/bin/env bash
# Shared helpers for TSS install and management scripts.
# shellcheck source=/dev/null

TSS_ROOT="${TSS_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CONFIG_XRAY="$TSS_ROOT/config/xray"
# shellcheck disable=SC2034 # used by consumers after sourcing
CONFIG_SS="$TSS_ROOT/config/shadowsocks"
DATA_XRAY="$TSS_ROOT/data/xray"
# shellcheck disable=SC2034 # used by consumers after sourcing
DATA_SS="$TSS_ROOT/data/shadowsocks"

: "${XRAY_DOCKER_IMAGE:=ghcr.io/xtls/xray-core:latest}"

require_cmd() { command -v "$1" >/dev/null || { echo "Missing: $1" >&2; return 1; }; }

# Install missing apt packages + Docker when possible (Ubuntu/Debian).
# Safe to call repeatedly. Requires root or passwordless sudo if anything is missing.
ensure_host_dependencies() {
    local missing_pkgs=()
    command -v curl >/dev/null || missing_pkgs+=(curl)
    command -v jq >/dev/null || missing_pkgs+=(jq)
    command -v openssl >/dev/null || missing_pkgs+=(openssl)
    command -v unzip >/dev/null || missing_pkgs+=(unzip)

    local need_docker=0
    command -v docker >/dev/null || need_docker=1

    local need_compose=0
    if ! docker compose version >/dev/null 2>&1 && ! command -v docker-compose >/dev/null 2>&1; then
        need_compose=1
    fi

    if [ ${#missing_pkgs[@]} -eq 0 ] && [ "$need_docker" -eq 0 ] && [ "$need_compose" -eq 0 ]; then
        echo "✅ Host dependencies OK"
        return 0
    fi

    if [ "$EUID" -ne 0 ] && ! sudo -n true 2>/dev/null; then
        echo "❌ Не хватает зависимостей. Установите вручную или запустите: sudo make install" >&2
        [ ${#missing_pkgs[@]} -gt 0 ] && echo "   apt packages: ${missing_pkgs[*]} ca-certificates" >&2
        [ "$need_docker" -eq 1 ] && echo "   Docker: curl -fsSL https://get.docker.com | sudo sh" >&2
        [ "$need_compose" -eq 1 ] && echo "   Compose: sudo apt-get install -y docker-compose-plugin" >&2
        return 1
    fi

    _root() {
        if [ "$EUID" -eq 0 ]; then
            "$@"
        else
            sudo "$@"
        fi
    }

    if ! command -v apt-get >/dev/null; then
        echo "❌ Автоустановка поддерживает только apt (Ubuntu/Debian)" >&2
        return 1
    fi

    echo "==> Installing host packages via apt..."
    _root apt-get update -y
    local apt_pkgs=(ca-certificates)
    apt_pkgs+=("${missing_pkgs[@]}")
    [ "$need_compose" -eq 1 ] && apt_pkgs+=(docker-compose-plugin)
    _root apt-get install -y "${apt_pkgs[@]}"

    if [ "$need_docker" -eq 1 ]; then
        echo "==> Installing Docker (get.docker.com)..."
        if [ "$EUID" -eq 0 ]; then
            curl -fsSL https://get.docker.com | sh
        else
            curl -fsSL https://get.docker.com | sudo sh
        fi
    fi

    # Compose plugin may still be missing after docker convenience script
    if ! docker compose version >/dev/null 2>&1 && ! command -v docker-compose >/dev/null 2>&1; then
        _root apt-get install -y docker-compose-plugin
    fi

    if ! command -v docker >/dev/null; then
        echo "❌ Docker не установлен" >&2
        return 1
    fi
    if ! docker compose version >/dev/null 2>&1 && ! command -v docker-compose >/dev/null 2>&1; then
        echo "❌ Docker Compose недоступен" >&2
        return 1
    fi

    echo "✅ Host dependencies installed"
    return 0
}


get_docker_compose() {
    if command -v docker-compose &>/dev/null; then
        echo "docker-compose"
    else
        echo "docker compose"
    fi
}

get_default_interface() {
    local iface=""
    iface=$(ip -4 route show default 2>/dev/null | awk '{print $5; exit}')
    if [ -z "$iface" ]; then
        iface=$(ip route 2>/dev/null | awk '/default/ {print $5; exit}')
    fi
    echo "$iface"
}

check_ip_forward() {
    [ "$(sysctl -n net.ipv4.ip_forward 2>/dev/null || echo 0)" = "1" ]
}

check_nat_masquerade() {
    local iface="${1:-$(get_default_interface)}"
    [ -n "$iface" ] || return 1
    # Plain rule (legacy / no comment support)
    if iptables -t nat -C POSTROUTING -o "$iface" -j MASQUERADE 2>/dev/null; then
        return 0
    fi
    # Rule written by lib/host-network.sh (exact match requires the comment module)
    if iptables -t nat -C POSTROUTING -o "$iface" -m comment --comment "TSS_SERVER" -j MASQUERADE 2>/dev/null; then
        return 0
    fi
    # Fallback: any MASQUERADE on this egress interface
    iptables -t nat -S POSTROUTING 2>/dev/null | grep -qE -- "-o[ ]+${iface}([ ]|$).*-j MASQUERADE"
}

check_forward_policy() {
    local policy
    policy=$(iptables -L FORWARD -n 2>/dev/null | awk '/^Chain FORWARD/{print $4}' | tr -d '()')
    [ "$policy" = "ACCEPT" ]
}

check_ufw_forward_policy() {
    if ! command -v ufw &>/dev/null; then
        return 0
    fi
    if [ ! -f /etc/default/ufw ]; then
        return 0
    fi
    # Inactive UFW does not enforce DEFAULT_FORWARD_POLICY at runtime
    if ! ufw status 2>/dev/null | grep -q "Status: active"; then
        return 0
    fi
    local policy
    policy=$(grep "^DEFAULT_FORWARD_POLICY=" /etc/default/ufw 2>/dev/null | cut -d'"' -f2)
    [ -z "$policy" ] && policy=$(grep "^DEFAULT_FORWARD_POLICY=" /etc/default/ufw 2>/dev/null | cut -d"'" -f2)
    [ "$policy" = "ACCEPT" ]
}

check_routing_layer() {
    local iface
    iface=$(get_default_interface)
    check_ip_forward && check_forward_policy && check_nat_masquerade "$iface" && check_ufw_forward_policy
}

# Diagnostic helper for doctor: print which routing sub-check failed
routing_layer_status() {
    local iface
    iface=$(get_default_interface)
    check_ip_forward || { echo "ip_forward"; return 1; }
    check_forward_policy || { echo "FORWARD policy"; return 1; }
    check_nat_masquerade "$iface" || { echo "NAT MASQUERADE on ${iface:-?}"; return 1; }
    check_ufw_forward_policy || { echo "UFW DEFAULT_FORWARD_POLICY"; return 1; }
    return 0
}

can_run_network_fix() {
    [ "$EUID" -eq 0 ] || sudo -n true 2>/dev/null
}

is_placeholder_reality_key() {
    local key="$1"
    [[ -z "$key" ]] && return 0
    [[ "$key" == *"PLACEHOLDER"* ]] && return 0
    [[ "$key" == *"(PublicKey)"* ]] && return 0
    [[ "$key" == *"publickey"* ]] && return 0
    [[ "$key" =~ [\(\)] ]] && return 0
    [ ${#key} -lt 20 ] && return 0
    return 1
}

is_valid_uuid() {
    local uuid="$1"
    [[ "$uuid" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]
}

generate_user_uuid() {
    local uuid=""

    if command -v uuidgen &>/dev/null; then
        uuid=$(uuidgen 2>/dev/null | tr '[:upper:]' '[:lower:]' | tr -d '\r\n ')
    fi
    if ! is_valid_uuid "$uuid" && [ -r /proc/sys/kernel/random/uuid ]; then
        uuid=$(tr '[:upper:]' '[:lower:]' < /proc/sys/kernel/random/uuid | tr -d '\r\n ')
    fi
    if ! is_valid_uuid "$uuid"; then
        local xray_bin
        if xray_bin=$(ensure_xray_host_binary 2>/dev/null); then
            uuid=$("$xray_bin" uuid 2>/dev/null | tr -d '\r\n ')
        fi
    fi
    if ! is_valid_uuid "$uuid" && docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^xray$'; then
        uuid=$(docker exec xray uuid 2>/dev/null | tr -d '\r\n ')
    fi
    if ! is_valid_uuid "$uuid" && command -v openssl &>/dev/null; then
        uuid=$(openssl rand -hex 16 | sed 's/\(........\)\(....\)\(....\)\(....\)\(............\)/\1-\2-\3-\4-\5/')
    fi
    if is_valid_uuid "$uuid"; then
        echo "$uuid"
        return 0
    fi
    return 1
}

parse_xray_x25519_file() {
    local f="$1"
    # shellcheck disable=SC2034 # set for callers (xray-config.sh)
    PARSED_PRIVATE_KEY=$(sed -n 's/^PrivateKey:[[:space:]]*//p' "$f" | head -1 | tr -d '\n\r')
    PARSED_PUBLIC_KEY=$(sed -n 's/^Password (PublicKey):[[:space:]]*//p' "$f" | head -1 | tr -d '\n\r')
    if [ -z "$PARSED_PUBLIC_KEY" ]; then
        PARSED_PUBLIC_KEY=$(sed -n 's/^Password:[[:space:]]*//p' "$f" | head -1 | tr -d '\n\r')
    fi
    if [ -z "$PARSED_PUBLIC_KEY" ]; then
        PARSED_PUBLIC_KEY=$(grep -iE '^public[[:space:]]*key:' "$f" | sed 's/^[^:]*:[[:space:]]*//' | head -1 | tr -d '\n\r')
    fi
}

reality_keys_valid() {
    local priv="$1" pub="$2"
    ! is_placeholder_reality_key "$priv" && ! is_placeholder_reality_key "$pub"
}

ensure_xray_host_binary() {
    local cache_dir="$TSS_ROOT/.cache/xray"
    local bin="$cache_dir/xray"
    [ -x "$bin" ] && echo "$bin" && return 0

    local zip_name url
    case "$(uname -m)" in
        x86_64|amd64) zip_name="Xray-linux-64.zip" ;;
        aarch64|arm64) zip_name="Xray-linux-arm64-v8a.zip" ;;
        armv7l|armv6l) zip_name="Xray-linux-32.zip" ;;
        *) echo "❌ Неподдерживаемая архитектура: $(uname -m)" >&2; return 1 ;;
    esac

    mkdir -p "$cache_dir"
    url="https://github.com/XTLS/Xray-core/releases/latest/download/${zip_name}"
    local zip="$cache_dir/xray.zip"
    echo "📥 Загрузка Xray (${zip_name})..." >&2
    if ! curl -fsSL "$url" -o "$zip"; then
        echo "❌ Не удалось скачать $url" >&2
        return 1
    fi
    if ! command -v unzip &>/dev/null; then
        echo "❌ Нужен unzip. Установите: apt-get install -y unzip (или аналог для вашего дистрибутива)" >&2
        return 1
    fi
    unzip -oq "$zip" -d "$cache_dir" xray 2>/dev/null || unzip -oq "$zip" -d "$cache_dir"
    chmod +x "$cache_dir/xray" 2>/dev/null || chmod +x "$bin" 2>/dev/null
    rm -f "$zip"
    [ -x "$bin" ] && echo "$bin" && return 0
    return 1
}

run_xray_x25519_to_file() {
    local out="$1"

    local xray_bin
    if xray_bin=$(ensure_xray_host_binary 2>/dev/null); then
        "$xray_bin" x25519 > "$out" 2>/dev/null && [ -s "$out" ] && return 0
    fi

    if command -v xray &>/dev/null; then
        xray x25519 > "$out" 2>/dev/null && [ -s "$out" ] && return 0
    fi

    if docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^xray$'; then
        docker exec xray x25519 > "$out" 2>/dev/null && [ -s "$out" ] && return 0
        docker exec xray xray x25519 > "$out" 2>/dev/null && [ -s "$out" ] && return 0
    fi

    if docker image inspect "$XRAY_DOCKER_IMAGE" &>/dev/null; then
        docker run --rm "$XRAY_DOCKER_IMAGE" x25519 > "$out" 2>/dev/null && [ -s "$out" ] && return 0
    fi

    if docker run --rm "$XRAY_DOCKER_IMAGE" x25519 > "$out" 2>/dev/null && [ -s "$out" ]; then
        return 0
    fi

    if command -v python3 &>/dev/null && python3 -c "import cryptography" 2>/dev/null; then
        python3 << 'PY' > "$out" 2>/dev/null
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives import serialization
import base64
pk = X25519PrivateKey.generate()
pub = pk.public_key()
priv_b = pk.private_bytes(serialization.Encoding.Raw, serialization.PrivateFormat.Raw, serialization.NoEncryption())
pub_b = pub.public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
print(f"PrivateKey: {base64.b64encode(priv_b).decode()}")
print(f"Password (PublicKey): {base64.b64encode(pub_b).decode()}")
PY
        [ -s "$out" ] && return 0
    fi

    return 1
}

ensure_xray_runtime_permissions() {
    local xray_uid=65532
    local xray_gid=65532

    mkdir -p "$CONFIG_XRAY" "$DATA_XRAY"

    if [ -f "$CONFIG_XRAY/config.json" ]; then
        chmod 644 "$CONFIG_XRAY/config.json"
    fi
    if [ -f "$CONFIG_XRAY/reality_params.json" ]; then
        chmod 644 "$CONFIG_XRAY/reality_params.json"
    fi
    chmod 755 "$CONFIG_XRAY" 2>/dev/null || true

    if chown -R "$xray_uid:$xray_gid" "$DATA_XRAY" 2>/dev/null; then
        chmod 755 "$DATA_XRAY"
        touch "$DATA_XRAY/access.log" "$DATA_XRAY/error.log" 2>/dev/null || true
        chown "$xray_uid:$xray_gid" "$DATA_XRAY/access.log" "$DATA_XRAY/error.log" 2>/dev/null || true
        chmod 644 "$DATA_XRAY/access.log" "$DATA_XRAY/error.log" 2>/dev/null || true
    else
        chmod 777 "$DATA_XRAY" 2>/dev/null || true
    fi
}

ensure_xray_privileged_ports() {
    local dropin="/etc/sysctl.d/99-xray-unprivileged-ports.conf"
    if [ "$EUID" -eq 0 ]; then
        echo 'net.ipv4.ip_unprivileged_port_start=0' > "$dropin"
        sysctl -w net.ipv4.ip_unprivileged_port_start=0 >/dev/null 2>&1
        echo "✅ Порт 443 доступен для Xray (uid 65532): ip_unprivileged_port_start=0"
        return 0
    fi
    if sudo -n true 2>/dev/null; then
        if sudo sh -c "echo 'net.ipv4.ip_unprivileged_port_start=0' > '$dropin' && sysctl -p '$dropin'" >/dev/null 2>&1; then
            echo "✅ ip_unprivileged_port_start=0 (sudo)"
            return 0
        fi
    fi
    return 1
}

resolve_reality_tcp_port() {
    if [ "${REALITY_PORT}" = "443" ] && ensure_xray_privileged_ports 2>/dev/null; then
        RESOLVED_REALITY_TCP_PORT=443
    elif [ "${REALITY_PORT}" = "443" ]; then
        RESOLVED_REALITY_TCP_PORT="${REALITY_FALLBACK_TCP_PORT:-44301}"
        echo "⚠️  Порт 443 недоступен без sudo — TCP Reality на ${RESOLVED_REALITY_TCP_PORT}" >&2
        echo "   Для :443 выполните: sudo make repair" >&2
    else
        RESOLVED_REALITY_TCP_PORT="${REALITY_PORT}"
    fi
}

get_server_ipv4() {
    local ipv4=""

    ipv4=$(curl -4 -s --connect-timeout 5 ifconfig.me 2>/dev/null)
    if [[ "$ipv4" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]]; then
        echo "$ipv4"
        return 0
    fi

    ipv4=$(curl -4 -s --connect-timeout 5 api.ipify.org 2>/dev/null)
    if [[ "$ipv4" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]]; then
        echo "$ipv4"
        return 0
    fi

    ipv4=$(curl -4 -s --connect-timeout 5 ipinfo.io/ip 2>/dev/null)
    if [[ "$ipv4" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]]; then
        echo "$ipv4"
        return 0
    fi

    ipv4=$(curl -4 -s --connect-timeout 5 icanhazip.com 2>/dev/null)
    if [[ "$ipv4" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]]; then
        echo "$ipv4"
        return 0
    fi

    return 1
}

get_server_ipv6() {
    local ipv6=""

    ipv6=$(curl -6 -s --connect-timeout 5 ifconfig.me 2>/dev/null)
    if [[ "$ipv6" =~ : ]]; then
        echo "$ipv6"
        return 0
    fi

    ipv6=$(curl -6 -s --connect-timeout 5 api6.ipify.org 2>/dev/null)
    if [[ "$ipv6" =~ : ]]; then
        echo "$ipv6"
        return 0
    fi

    return 1
}

get_server_ip() {
    local ip=""
    ip=$(get_server_ipv4)

    if [ -n "$ip" ]; then
        echo "$ip"
        return 0
    fi

    ip=$(get_server_ipv6)

    if [ -n "$ip" ]; then
        echo "$ip"
        return 0
    fi

    return 1
}

format_ip_for_url() {
    local ip="$1"

    if [[ "$ip" =~ : ]]; then
        echo "[$ip]"
    else
        echo "$ip"
    fi
}
