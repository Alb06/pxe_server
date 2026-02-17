#!/bin/bash
# ============================================
# Homelab Inventory Configuration
# ============================================
# This file contains the network topology and host information
# for the homelab infrastructure deployment.
#
# SECURITY NOTE: This file contains IP addresses and usernames.
# Passwords are stored in .env files (gitignored).
# ============================================

# ============================================
# NETWORK CONFIGURATION
# ============================================
export HOMELAB_NETWORK="10.0.0.0/24"
export HOMELAB_DOMAIN="homelab.loc"

# ============================================
# HOST DEFINITIONS
# ============================================

# Raspberry Pi 3B - Monitoring Node
export RPI_HOSTNAME="pxe-server"
export RPI_IP="10.0.0.201"
export RPI_USER="homelab"
export RPI_ROLE="monitoring"
export RPI_OS="Raspberry OS"
export RPI_SERVICES="pxe-server"

# ============================================
# PXE SERVER CONFIGURATION
# ============================================
export PXE_SERVER_HOST="${RPI_IP}"              # 10.0.0.201
export PXE_SERVER_HTTP_PORT="8001"
export PXE_SERVER_TFTP_PORT="69"
export PXE_SERVER_REMOTE_DIR="/opt/pxe"
export PXE_HTTP_URL="http://${PXE_SERVER_HOST}:${PXE_SERVER_HTTP_PORT}"
export PXE_TFTP_SERVER="${PXE_SERVER_HOST}"

# Node-01 - Critical Services + VPN Node
export BEELINK_HOSTNAME="node-01"
export BEELINK_IP="10.0.0.202"
export BEELINK_USER="homelab"
export BEELINK_ROLE="critical-services-vpn"
export BEELINK_RAM="16GB"
export BEELINK_OS="Ubuntu 24.04.3"
export BEELINK_SERVICES="gitlab,redis-shared,traefik,wireguard,postfix,dns"

# Node-02 - Collaborative Services + K3S Node
export NIPOGI_HOSTNAME="node-02"
export NIPOGI_IP="10.0.0.203"
export NIPOGI_USER="homelab"
export NIPOGI_ROLE="collaborative-k3s"
export NIPOGI_RAM="16GB"
export NIPOGI_DISK="2TB"
export NIPOGI_OS="Ubuntu 24.04.3"
export NIPOGI_SERVICES="nextcloud,bookstack,postgresql-local,redis-local,k3s"

# Node-03 - Automation Node
export ACE_HOSTNAME="node-03"
export ACE_IP="10.0.0.204"
export ACE_USER="homelab"
export ACE_ROLE="automation"
export ACE_RAM="8GB"
export ACE_OS="Ubuntu 24.04.3"
export ACE_SERVICES="n8n,postgresql-n8n,wekan,mongodb"

# ============================================
# SERVICE TO HOST MAPPING
# ============================================

# Reverse Proxy (Traefik)
export TRAEFIK_HOST="${BEELINK_IP}"
export TRAEFIK_HTTP_PORT="80"
export TRAEFIK_DASHBOARD_PORT="8080"

# Shared Database Services (Node-01)
export POSTGRES_SHARED_HOST="${BEELINK_IP}"
export POSTGRES_SHARED_PORT="5432"
export REDIS_SHARED_HOST="${BEELINK_IP}"
export REDIS_SHARED_PORT="6379"

# GitLab (Node-01)
export GITLAB_HOST="${BEELINK_IP}"
export GITLAB_HTTP_PORT="80"
export GITLAB_SSH_PORT="2222"
export GITLAB_DOMAIN="gitlab.${HOMELAB_DOMAIN}"

# Nextcloud (Node-02)
export NEXTCLOUD_HOST="${NIPOGI_IP}"
export NEXTCLOUD_PORT="80"
export NEXTCLOUD_DOMAIN="nextcloud.${HOMELAB_DOMAIN}"

# BookStack (Node-02)
export BOOKSTACK_HOST="${NIPOGI_IP}"
export BOOKSTACK_PORT="6875"
export BOOKSTACK_DOMAIN="docs.${HOMELAB_DOMAIN}"

# Portainer (Raspberry Pi)
export PORTAINER_HOST="${RPI_IP}"
export PORTAINER_PORT="9000"
export PORTAINER_DOMAIN="portainer.${HOMELAB_DOMAIN}"

# Uptime Kuma (Raspberry Pi)
export UPTIME_KUMA_HOST="${RPI_IP}"
export UPTIME_KUMA_PORT="3001"
export UPTIME_KUMA_DOMAIN="uptime.${HOMELAB_DOMAIN}"

# N8N (Node-03)
export N8N_HOST="${ACE_IP}"
export N8N_PORT="5678"
export N8N_DOMAIN="n8n.${HOMELAB_DOMAIN}"

# Wekan (Node-03)
export WEKAN_HOST="${ACE_IP}"
export WEKAN_PORT="3000"
export WEKAN_DOMAIN="wekan.${HOMELAB_DOMAIN}"

# K3S (Node-02)
export K3S_HOST="${NIPOGI_IP}"
export K3S_API_PORT="6443"
export K3S_KUBECONFIG_PATH="/etc/rancher/k3s/k3s.yaml"

# WireGuard VPN (Node-01)
export WIREGUARD_HOST="${BEELINK_IP}"
export WIREGUARD_PORT="51820"
export WIREGUARD_DOMAIN="vpn.${HOMELAB_DOMAIN}"
export WIREGUARD_VPN_SUBNET="10.8.0.0/24"

# DNS Server (Node-01)
export DNS_HOST="${BEELINK_IP}"
export DNS_PORT="53"
export DNS_DOMAIN="dns.${HOMELAB_DOMAIN}"

# ============================================
# ALL HOSTS ARRAYS
# ============================================

# All Ubuntu hosts (for Docker installation)
export UBUNTU_HOSTS=("${BEELINK_IP}" "${NIPOGI_IP}" "${ACE_IP}")
export UBUNTU_USERS=("${BEELINK_USER}" "${NIPOGI_USER}" "${ACE_USER}")
export UBUNTU_HOSTNAMES=("${BEELINK_HOSTNAME}" "${NIPOGI_HOSTNAME}" "${ACE_HOSTNAME}")

# PXE target hosts (only x86 machines - Raspberry Pi is the PXE server, not a target)
export PXE_TARGET_HOSTS=("${BEELINK_IP}" "${NIPOGI_IP}" "${ACE_IP}")
export PXE_TARGET_USERS=("${BEELINK_USER}" "${NIPOGI_USER}" "${ACE_USER}")
export PXE_TARGET_HOSTNAMES=("${BEELINK_HOSTNAME}" "${NIPOGI_HOSTNAME}" "${ACE_HOSTNAME}")

# All hosts including RPi (for network configuration)
export ALL_HOSTS=("${RPI_IP}" "${BEELINK_IP}" "${NIPOGI_IP}" "${ACE_IP}")
export ALL_USERS=("${RPI_USER}" "${BEELINK_USER}" "${NIPOGI_USER}" "${ACE_USER}")
export ALL_HOSTNAMES=("${RPI_HOSTNAME}" "${BEELINK_HOSTNAME}" "${NIPOGI_HOSTNAME}" "${ACE_HOSTNAME}")

# ============================================
# SSH CONFIGURATION
# ============================================
# Determine the project root (where this inventory.sh is located)
INVENTORY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# On WSL, use the Linux home directory for SSH keys (proper permissions)
# On other systems, use the project directory
if grep -qi microsoft /proc/version 2>/dev/null || grep -qi wsl /proc/version 2>/dev/null; then
    # Running on WSL - use Linux home directory
    export SSH_KEY_PATH="${HOME}/.ssh/id_homelab"
    # Ensure the key exists and has correct permissions
    if [ ! -f "${SSH_KEY_PATH}" ]; then
        mkdir -p "${HOME}/.ssh"
        cp "${INVENTORY_DIR}/ssh/id_homelab" "${SSH_KEY_PATH}" 2>/dev/null || true
        chmod 600 "${SSH_KEY_PATH}" 2>/dev/null || true
    fi
else
    # Not on WSL - use project directory
    export SSH_KEY_PATH="${INVENTORY_DIR}/ssh/id_homelab"
fi

export SSH_KEY_TYPE="ed25519"
export SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"

# ============================================
# DEPLOYMENT PATHS
# ============================================
export REMOTE_HOMELAB_DIR="/opt/homelab"
export REMOTE_DOCKER_DIR="${REMOTE_HOMELAB_DIR}/docker"
export REMOTE_SCRIPTS_DIR="${REMOTE_HOMELAB_DIR}/scripts"
export REMOTE_BACKUP_DIR="${REMOTE_HOMELAB_DIR}/backups"

# ============================================
# HELPER FUNCTIONS
# ============================================

# Get host info by IP
get_hostname_by_ip() {
    local ip=$1
    case $ip in
        "${RPI_IP}") echo "${RPI_HOSTNAME}" ;;
        "${BEELINK_IP}") echo "${BEELINK_HOSTNAME}" ;;
        "${NIPOGI_IP}") echo "${NIPOGI_HOSTNAME}" ;;
        "${ACE_IP}") echo "${ACE_HOSTNAME}" ;;
        *) echo "unknown" ;;
    esac
}

# Get user by IP
get_user_by_ip() {
    local ip=$1
    case $ip in
        "${RPI_IP}") echo "${RPI_USER}" ;;
        "${BEELINK_IP}") echo "${BEELINK_USER}" ;;
        "${NIPOGI_IP}") echo "${NIPOGI_USER}" ;;
        "${ACE_IP}") echo "${ACE_USER}" ;;
        *) echo "unknown" ;;
    esac
}

# Print inventory summary
print_inventory() {
    echo "=========================================="
    echo "Homelab Inventory"
    echo "=========================================="
    echo ""
    echo "Network: ${HOMELAB_NETWORK}"
    echo "Domain:  ${HOMELAB_DOMAIN}"
    echo ""
    echo "Hosts:"
    local i
    for i in "${!ALL_HOSTS[@]}"; do
        echo "  ${ALL_HOSTNAMES[$i]}: ${ALL_HOSTS[$i]} (${ALL_USERS[$i]})"
    done
    echo ""
    echo "Services:"
    echo "  Traefik:      http://${TRAEFIK_HOST}:${TRAEFIK_DASHBOARD_PORT}"
    echo "  GitLab:       http://${GITLAB_DOMAIN}"
    echo "  Nextcloud:    http://${NEXTCLOUD_DOMAIN}"
    echo "  BookStack:    http://${BOOKSTACK_DOMAIN}"
    echo "  Portainer:    http://${PORTAINER_DOMAIN}"
    echo "  Uptime Kuma:  http://${UPTIME_KUMA_DOMAIN}"
    echo "  N8N:          http://${N8N_DOMAIN}"
    echo "  Wekan:        http://${WEKAN_DOMAIN}"
    echo "  K3S:          https://${K3S_HOST}:${K3S_API_PORT}"
    echo "  WireGuard:    ${WIREGUARD_HOST}:${WIREGUARD_PORT} (VPN: ${WIREGUARD_VPN_SUBNET})"
    echo "=========================================="
}

# Export functions for use in other scripts
export -f get_hostname_by_ip
export -f get_user_by_ip
export -f print_inventory
