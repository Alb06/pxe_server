#!/bin/bash
# ============================================
# PXE Server Management Script (Raspberry Pi)
# ============================================
# Manages the PXE server with installation control
# running on Raspberry Pi 3B
#
# Service Management:
#   ./manage-pxe-rpi.sh start             - Start PXE services
#   ./manage-pxe-rpi.sh stop              - Stop PXE services
#   ./manage-pxe-rpi.sh restart           - Restart PXE services
#   ./manage-pxe-rpi.sh status            - Show service status
#   ./manage-pxe-rpi.sh logs [service]    - Show container logs (dnsmasq, http-server, or all)
#   ./manage-pxe-rpi.sh sync              - Sync local changes to RPi
#   ./manage-pxe-rpi.sh test              - Run test suite
#   ./manage-pxe-rpi.sh shell             - SSH to Raspberry Pi
#
# Installation Control:
#   ./manage-pxe-rpi.sh list-macs                - List all MAC addresses and status
#   ./manage-pxe-rpi.sh check-mac <MAC>          - Check status for specific MAC
#   ./manage-pxe-rpi.sh allow-reinstall <MAC>    - Authorize reinstallation
#   ./manage-pxe-rpi.sh disallow-reinstall <MAC> - Block reinstallation
# ============================================

set -e  # Exit on error
set -u  # Exit on undefined variable

# ============================================
# CONFIGURATION
# ============================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
PXE_DIR="${PROJECT_ROOT}/pxe"

# Source inventory for host configuration
if [ ! -f "${PROJECT_ROOT}/inventory.sh" ]; then
    echo "ERROR: inventory.sh not found at ${PROJECT_ROOT}/inventory.sh"
    exit 1
fi
source "${PROJECT_ROOT}/inventory.sh"

# Source .env for SSH password (if available)
if [ -f "${PROJECT_ROOT}/.env" ]; then
    source "${PROJECT_ROOT}/.env"
fi

# Target host configuration
TARGET_HOST="${PXE_SERVER_HOST}"     # 10.0.0.201
TARGET_USER="${RPI_USER}"            # from inventory.sh
TARGET_DIR="${PXE_SERVER_REMOTE_DIR}" # /opt/pxe
SSH_KEY="${SSH_KEY_PATH}"

# ============================================
# PRE-FLIGHT CHECK
# ============================================
# Check if sshpass is needed and installed
if [ -n "${HOMELAB_SSH_PASSWORD:-}" ]; then
    if ! command -v sshpass &> /dev/null; then
        echo -e "\033[0;33m[WARNING] sshpass is not installed but HOMELAB_SSH_PASSWORD is set in .env\033[0m"
        echo -e "\033[0;36m[INFO] Falling back to SSH key authentication\033[0m"
        echo -e "\033[0;36m[INFO] To use password auth, install sshpass: sudo apt-get install sshpass\033[0m"
        echo ""
        # Clear password to force SSH key authentication
        HOMELAB_SSH_PASSWORD=""
    fi
fi

# ============================================
# LOGGING FUNCTIONS
# ============================================
log_info() {
    echo -e "\033[0;36m[INFO] $1\033[0m"
}

log_success() {
    echo -e "\033[0;32m[SUCCESS] $1\033[0m"
}

log_warning() {
    echo -e "\033[0;33m[WARNING] $1\033[0m"
}

log_error() {
    echo -e "\033[0;31m[ERROR] $1\033[0m"
}

# ============================================
# HELPER FUNCTIONS
# ============================================
ssh_exec() {
    local cmd=$1

    # If password is available in .env, use sshpass
    if [ -n "${HOMELAB_SSH_PASSWORD:-}" ]; then
        sshpass -p "${HOMELAB_SSH_PASSWORD}" ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" "${cmd}"
    else
        # Use SSH key authentication
        ssh -i "${SSH_KEY}" ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" "${cmd}"
    fi
}

check_connectivity() {
    if ! ssh_exec "echo 'OK'" &> /dev/null; then
        log_error "Cannot connect to ${TARGET_HOST}"
        log_info "Check: 1) Host is online, 2) SSH key is deployed, 3) Network connectivity"
        exit 1
    fi
}

# ============================================
# COMMAND: START
# ============================================
cmd_start() {
    log_info "Starting PXE services on ${TARGET_HOST}..."
    check_connectivity

    ssh_exec "cd ${TARGET_DIR} && docker compose up -d"

    log_info "Waiting for containers to start..."
    sleep 5

    cmd_status
    log_success "PXE services started"
}

# ============================================
# COMMAND: STOP
# ============================================
cmd_stop() {
    log_info "Stopping PXE services on ${TARGET_HOST}..."
    check_connectivity

    ssh_exec "cd ${TARGET_DIR} && docker compose down"

    log_success "PXE services stopped"
}

# ============================================
# COMMAND: RESTART
# ============================================
cmd_restart() {
    log_info "Restarting PXE services on ${TARGET_HOST}..."
    cmd_stop
    sleep 2
    cmd_start
}

# ============================================
# COMMAND: STATUS
# ============================================
cmd_status() {
    log_info "Checking PXE service status on ${TARGET_HOST}..."
    check_connectivity

    echo ""
    echo "=========================================="
    echo "Container Status"
    echo "=========================================="
    ssh_exec "cd ${TARGET_DIR} && docker compose ps"

    echo ""
    echo "=========================================="
    echo "Service URLs"
    echo "=========================================="
    echo "HTTP Server:  http://${TARGET_HOST}:${PXE_SERVER_HTTP_PORT}"
    echo "TFTP Server:  ${TARGET_HOST}:${PXE_SERVER_TFTP_PORT}"
    echo "APT Cache:    http://${TARGET_HOST}:3142/acng-report.html"
    echo ""

    # Quick connectivity test
    echo "=========================================="
    echo "Connectivity Test"
    echo "=========================================="

    # HTTP test
    if curl -s -o /dev/null -w "%{http_code}" "http://${TARGET_HOST}:${PXE_SERVER_HTTP_PORT}/" 2>/dev/null | grep -q "200"; then
        log_success "✓ HTTP server accessible"
    else
        log_warning "✗ HTTP server not accessible"
    fi

    # Port listening tests
    if ssh_exec "ss -ulpn | grep -q ':69'" 2>/dev/null; then
        log_success "✓ TFTP port 69 listening"
    else
        log_warning "✗ TFTP port not listening"
    fi

    if ssh_exec "ss -ulpn | grep -q ':67'" 2>/dev/null; then
        log_success "✓ DHCP port 67 listening"
    else
        log_warning "✗ DHCP port not listening"
    fi

    echo "=========================================="
}

# ============================================
# COMMAND: LOGS
# ============================================
cmd_logs() {
    local service="${1:-all}"

    log_info "Showing logs for ${service} on ${TARGET_HOST}..."
    log_info "Press Ctrl+C to exit"
    check_connectivity

    echo ""

    case "${service}" in
        dnsmasq)
            ssh_exec "cd ${TARGET_DIR} && docker compose logs -f dnsmasq"
            ;;
        http-server|http)
            ssh_exec "cd ${TARGET_DIR} && docker compose logs -f http-server"
            ;;
        apt-cacher|apt)
            ssh_exec "cd ${TARGET_DIR} && docker compose logs -f apt-cacher-ng"
            ;;
        all|*)
            ssh_exec "cd ${TARGET_DIR} && docker compose logs -f"
            ;;
    esac
}

# ============================================
# COMMAND: SYNC
# ============================================
cmd_sync() {
    log_info "Synchronizing local changes to ${TARGET_HOST}..."
    check_connectivity

    # Check if PXE directory exists locally
    if [ ! -d "${PXE_DIR}" ]; then
        log_error "PXE directory not found at ${PXE_DIR}"
        exit 1
    fi

    log_info "Source: ${PXE_DIR}/"
    log_info "Destination: ${TARGET_USER}@${TARGET_HOST}:${TARGET_DIR}/"

    # Determine SSH command for rsync
    local rsync_ssh_cmd
    if [ -n "${HOMELAB_SSH_PASSWORD:-}" ]; then
        rsync_ssh_cmd="sshpass -p '${HOMELAB_SSH_PASSWORD}' ssh ${SSH_OPTS}"
    else
        rsync_ssh_cmd="ssh -i ${SSH_KEY} ${SSH_OPTS}"
    fi

    rsync -avz --progress \
        --exclude='.git/' \
        --exclude='*.iso' \
        --exclude='*.ps1' \
        --exclude='PORT-FORWARDING-GUIDE.md' \
        --exclude='__pycache__/' \
        --exclude='*.pyc' \
        --exclude='cache/' \
        -e "${rsync_ssh_cmd}" \
        "${PXE_DIR}/" \
        "${TARGET_USER}@${TARGET_HOST}:${TARGET_DIR}/"

    log_success "Synchronization complete"

    # Transfer Ubuntu ISO separately if it exists (large file, excluded from main rsync)
    log_info "Checking for Ubuntu ISO to sync..."
    local iso_file
    iso_file=$(find "${PXE_DIR}/http/ubuntu" -name "ubuntu-*.iso" -type f 2>/dev/null | head -1)

    if [ -n "${iso_file}" ]; then
        local iso_name
        iso_name=$(basename "${iso_file}")
        local iso_size
        iso_size=$(du -h "${iso_file}" | cut -f1)

        log_info "Found ISO: ${iso_name} (${iso_size})"

        # Check if ISO already exists remotely and has the same size
        if ssh_exec "[ -f ${TARGET_DIR}/http/ubuntu/${iso_name} ]" 2>/dev/null; then
            local local_size
            local_size=$(du -b "${iso_file}" | cut -f1)
            local remote_size_bytes
            remote_size_bytes=$(ssh_exec "du -b ${TARGET_DIR}/http/ubuntu/${iso_name} | cut -f1")

            if [ "${local_size}" = "${remote_size_bytes}" ]; then
                log_success "ISO already synced (${iso_size})"
            else
                log_info "ISO size mismatch, syncing..."
                rsync -avz --progress \
                    -e "${rsync_ssh_cmd}" \
                    "${iso_file}" \
                    "${TARGET_USER}@${TARGET_HOST}:${TARGET_DIR}/http/ubuntu/"
                log_success "ISO sync complete"
            fi
        else
            log_info "Syncing ISO (this will take 10-15 minutes)..."
            rsync -avz --progress \
                -e "${rsync_ssh_cmd}" \
                "${iso_file}" \
                "${TARGET_USER}@${TARGET_HOST}:${TARGET_DIR}/http/ubuntu/"
            log_success "ISO sync complete"
        fi
    fi

    # Ask if user wants to restart services
    echo ""
    read -p "Restart services to apply changes? (y/N): " -n 1 -r
    echo ""
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        cmd_restart
    else
        log_info "Skipping restart. Run './manage-pxe-rpi.sh restart' to apply changes."
    fi
}

# ============================================
# COMMAND: TEST
# ============================================
cmd_test() {
    log_info "Running PXE server tests..."

    # Check if test script exists
    local test_script="${SCRIPT_DIR}/test-pxe-rpi.sh"
    if [ ! -f "${test_script}" ]; then
        log_error "Test script not found at ${test_script}"
        exit 1
    fi

    # Execute test script
    bash "${test_script}"
}

# ============================================
# COMMAND: SHELL
# ============================================
cmd_shell() {
    log_info "Opening SSH shell to ${TARGET_HOST}..."
    log_info "Working directory: ${TARGET_DIR}"
    check_connectivity

    if [ -n "${HOMELAB_SSH_PASSWORD:-}" ]; then
        sshpass -p "${HOMELAB_SSH_PASSWORD}" ssh ${SSH_OPTS} -t "${TARGET_USER}@${TARGET_HOST}" "cd ${TARGET_DIR} && bash"
    else
        ssh -i "${SSH_KEY}" ${SSH_OPTS} -t "${TARGET_USER}@${TARGET_HOST}" "cd ${TARGET_DIR} && bash"
    fi
}

# ============================================
# COMMAND: LIST-MACS
# ============================================
cmd_list_macs() {
    log_info "Fetching MAC address status from PXE server..."
    check_connectivity

    echo ""
    ssh_exec "curl -s http://localhost:8001/list-macs | python3 -m json.tool" || {
        log_error "Failed to fetch MAC list from PXE server"
        log_info "Ensure the http-server container is running"
        exit 1
    }
    echo ""
}

# ============================================
# COMMAND: ALLOW-REINSTALL
# ============================================
cmd_allow_reinstall() {
    local mac=$1

    if [[ -z "$mac" ]]; then
        log_error "Usage: $0 allow-reinstall <MAC_ADDRESS>"
        exit 1
    fi

    log_info "Authorizing reinstallation for MAC: $mac"
    check_connectivity

    local response=$(ssh_exec "curl -s -X POST http://localhost:8001/allow-reinstall/$mac")

    if echo "$response" | grep -q '"status":"success"'; then
        log_success "Reinstallation authorized for $mac"
        echo "$response" | python3 -m json.tool
    else
        log_error "Failed to authorize reinstallation"
        echo "$response" | python3 -m json.tool
        exit 1
    fi
}

# ============================================
# COMMAND: DISALLOW-REINSTALL
# ============================================
cmd_disallow_reinstall() {
    local mac=$1

    if [[ -z "$mac" ]]; then
        log_error "Usage: $0 disallow-reinstall <MAC_ADDRESS>"
        exit 1
    fi

    log_info "Blocking reinstallation for MAC: $mac"
    check_connectivity

    local response=$(ssh_exec "curl -s -X POST http://localhost:8001/disallow-reinstall/$mac")

    if echo "$response" | grep -q '"status":"success"'; then
        log_success "Reinstallation blocked for $mac"
        echo "$response" | python3 -m json.tool
    else
        log_error "Failed to block reinstallation"
        echo "$response" | python3 -m json.tool
        exit 1
    fi
}

# ============================================
# COMMAND: CHECK-MAC
# ============================================
cmd_check_mac() {
    local mac=$1

    if [[ -z "$mac" ]]; then
        log_error "Usage: $0 check-mac <MAC_ADDRESS>"
        exit 1
    fi

    log_info "Checking status for MAC: $mac"
    check_connectivity

    echo ""
    ssh_exec "curl -s http://localhost:8001/status/$mac | python3 -m json.tool" || {
        log_error "Failed to fetch MAC status from PXE server"
        exit 1
    }
    echo ""
}

# ============================================
# USAGE
# ============================================
usage() {
    echo ""
    echo "============================================"
    echo "PXE Server Management Script"
    echo "============================================"
    echo ""
    echo "Usage: $0 <command> [options]"
    echo ""
    echo "Service Management:"
    echo "  start             Start PXE services"
    echo "  stop              Stop PXE services"
    echo "  restart           Restart PXE services"
    echo "  status            Show service status"
    echo "  logs [service]    Show container logs (dnsmasq, http-server, apt-cacher, or all)"
    echo "  sync              Sync local changes to RPi"
    echo "  test              Run test suite"
    echo "  shell             Open SSH shell to RPi"
    echo ""
    echo "Installation Control (NEW):"
    echo "  list-macs                   List all MAC addresses and their installation status"
    echo "  check-mac <MAC>             Check installation status for a specific MAC"
    echo "  allow-reinstall <MAC>       Authorize reinstallation for a specific MAC"
    echo "  disallow-reinstall <MAC>    Block/cancel reinstallation for a specific MAC"
    echo ""
    echo "Examples:"
    echo "  $0 start"
    echo "  $0 logs http-server"
    echo "  $0 sync"
    echo "  $0 list-macs"
    echo "  $0 check-mac aa:bb:cc:dd:ee:01"
    echo "  $0 allow-reinstall aa:bb:cc:dd:ee:01"
    echo "  $0 disallow-reinstall aa:bb:cc:dd:ee:01"
    echo ""
    echo "Target: ${TARGET_HOST} (${TARGET_USER})"
    echo "Directory: ${TARGET_DIR}"
    echo "============================================"
    echo ""
}

# ============================================
# MAIN EXECUTION
# ============================================
main() {
    if [ $# -eq 0 ]; then
        usage
        exit 1
    fi

    local command=$1
    shift

    case "${command}" in
        start)
            cmd_start
            ;;
        stop)
            cmd_stop
            ;;
        restart)
            cmd_restart
            ;;
        status)
            cmd_status
            ;;
        logs)
            cmd_logs "$@"
            ;;
        sync)
            cmd_sync
            ;;
        test)
            cmd_test
            ;;
        shell)
            cmd_shell
            ;;
        list-macs)
            cmd_list_macs
            ;;
        check-mac)
            cmd_check_mac "$@"
            ;;
        allow-reinstall)
            cmd_allow_reinstall "$@"
            ;;
        disallow-reinstall)
            cmd_disallow_reinstall "$@"
            ;;
        help|-h|--help)
            usage
            exit 0
            ;;
        *)
            log_error "Unknown command: ${command}"
            usage
            exit 1
            ;;
    esac
}

# Run main function
main "$@"
