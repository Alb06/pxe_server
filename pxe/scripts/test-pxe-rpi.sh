#!/bin/bash
# ============================================
# PXE Server Test Suite (Raspberry Pi)
# ============================================
# Automated tests to validate PXE server deployment
# on Raspberry Pi 3B
#
# Tests:
#   1. SSH connectivity
#   2. Docker daemon running
#   3. Containers healthy
#   4. HTTP server responds
#   5. TFTP accessible
#   6. Boot files present
#   7. Firewall configured
#   8. dnsmasq listening on ports
#
# Usage: ./test-pxe-rpi.sh
# Exit code: 0 if all tests pass, 1 if any test fails
# ============================================

set -e  # Exit on error
set -u  # Exit on undefined variable

# ============================================
# CONFIGURATION
# ============================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# Source inventory for host configuration
if [ ! -f "${PROJECT_ROOT}/inventory.sh" ]; then
    echo "ERROR: inventory.sh not found at ${PROJECT_ROOT}/inventory.sh"
    exit 1
fi
source "${PROJECT_ROOT}/inventory.sh"

# Target host configuration
TARGET_HOST="${PXE_SERVER_HOST}"     # 10.0.0.201
TARGET_USER="${RPI_USER}"            # from inventory.sh
TARGET_DIR="${PXE_SERVER_REMOTE_DIR}" # /opt/pxe
SSH_KEY="${SSH_KEY_PATH}"

# Test counters
TESTS_TOTAL=0
TESTS_PASSED=0
TESTS_FAILED=0

# ============================================
# LOGGING FUNCTIONS
# ============================================
log_info() {
    echo -e "\033[0;36m[INFO] $1\033[0m"
}

log_success() {
    echo -e "\033[0;32m[✓] $1\033[0m"
}

log_failure() {
    echo -e "\033[0;31m[✗] $1\033[0m"
}

log_warning() {
    echo -e "\033[0;33m[WARNING] $1\033[0m"
}

# ============================================
# HELPER FUNCTIONS
# ============================================
ssh_exec() {
    local cmd=$1
    ssh -i "${SSH_KEY}" ${SSH_OPTS} -o ConnectTimeout=10 "${TARGET_USER}@${TARGET_HOST}" "${cmd}" 2>/dev/null || return 1
}

ssh_exec_sudo() {
    local cmd=$1
    ssh -i "${SSH_KEY}" ${SSH_OPTS} -o ConnectTimeout=10 "${TARGET_USER}@${TARGET_HOST}" "sudo bash -c '${cmd}'" 2>/dev/null || return 1
}

run_test() {
    local test_name=$1
    local test_function=$2

    TESTS_TOTAL=$((TESTS_TOTAL + 1))
    echo ""
    log_info "Test ${TESTS_TOTAL}: ${test_name}"

    if ${test_function}; then
        log_success "PASS - ${test_name}"
        TESTS_PASSED=$((TESTS_PASSED + 1))
        return 0
    else
        log_failure "FAIL - ${test_name}"
        TESTS_FAILED=$((TESTS_FAILED + 1))
        return 1
    fi
}

# ============================================
# TEST 1: SSH CONNECTIVITY
# ============================================
test_ssh_connectivity() {
    if ssh -i "${SSH_KEY}" ${SSH_OPTS} -o ConnectTimeout=5 "${TARGET_USER}@${TARGET_HOST}" "echo 'OK'" &> /dev/null; then
        return 0
    else
        log_failure "Cannot connect to ${TARGET_HOST} via SSH"
        return 1
    fi
}

# ============================================
# TEST 2: DOCKER DAEMON RUNNING
# ============================================
test_docker_running() {
    if ssh_exec "docker info" > /dev/null 2>&1; then
        local docker_version
        docker_version=$(ssh_exec "docker --version | cut -d' ' -f3 | tr -d ','") || docker_version="unknown"
        log_info "Docker version: ${docker_version}"
        return 0
    else
        log_failure "Docker daemon not running"
        return 1
    fi
}

# ============================================
# TEST 3: CONTAINERS HEALTHY
# ============================================
test_containers_healthy() {
    # Check if docker compose is running
    local container_count
    container_count=$(ssh_exec "cd ${TARGET_DIR} && docker compose ps -q 2>/dev/null | wc -l") || container_count=0

    if [ "${container_count}" -lt 2 ]; then
        log_failure "Expected 2 containers, found ${container_count}"
        return 1
    fi

    # Check dnsmasq container
    if ssh_exec "cd ${TARGET_DIR} && docker compose ps dnsmasq 2>/dev/null | grep -q 'Up'"; then
        log_info "dnsmasq container: Up"
    else
        log_failure "dnsmasq container not running"
        return 1
    fi

    # Check http-server container
    if ssh_exec "cd ${TARGET_DIR} && docker compose ps http-server 2>/dev/null | grep -q 'Up'"; then
        log_info "http-server container: Up"
    else
        log_failure "http-server container not running"
        return 1
    fi

    return 0
}

# ============================================
# TEST 4: HTTP SERVER RESPONDS
# ============================================
test_http_server() {
    local http_code
    http_code=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 5 "http://${TARGET_HOST}:${PXE_SERVER_HTTP_PORT}/" 2>/dev/null) || http_code="000"

    if [ "${http_code}" = "200" ] || [ "${http_code}" = "403" ]; then
        log_info "HTTP status code: ${http_code}"
        return 0
    else
        log_failure "HTTP server not responding (status: ${http_code})"
        return 1
    fi
}

# ============================================
# TEST 5: TFTP ACCESSIBLE
# ============================================
test_tftp_accessible() {
    # Check if TFTP port is listening
    if ssh_exec "ss -ulpn | grep -q ':69 '"; then
        log_info "TFTP port 69 is listening"
        return 0
    else
        log_failure "TFTP port 69 not listening"
        return 1
    fi
}

# ============================================
# TEST 6: BOOT FILES PRESENT
# ============================================
test_boot_files_present() {
    local files_ok=0
    local files_total=0

    # Check bootx64.efi
    files_total=$((files_total + 1))
    if ssh_exec "[ -f ${TARGET_DIR}/tftp/efi64/bootx64.efi ]"; then
        files_ok=$((files_ok + 1))
        log_info "✓ bootx64.efi found"
    else
        log_failure "✗ bootx64.efi missing"
    fi

    # Check boot.ipxe
    files_total=$((files_total + 1))
    if ssh_exec "[ -f ${TARGET_DIR}/tftp/boot.ipxe ]"; then
        files_ok=$((files_ok + 1))
        log_info "✓ boot.ipxe found"

        # Verify IP address in boot.ipxe
        if ssh_exec "grep -q 'server_ip ${TARGET_HOST}' ${TARGET_DIR}/tftp/boot.ipxe"; then
            log_info "✓ boot.ipxe has correct server IP (${TARGET_HOST})"
        else
            log_warning "boot.ipxe may have incorrect server IP"
        fi
    else
        log_failure "✗ boot.ipxe missing"
    fi

    # Check Ubuntu directory
    files_total=$((files_total + 1))
    if ssh_exec "[ -d ${TARGET_DIR}/http/ubuntu/24.04 ]"; then
        files_ok=$((files_ok + 1))
        log_info "✓ Ubuntu 24.04 directory found"

        # Check for vmlinuz and initrd
        if ssh_exec "[ -f ${TARGET_DIR}/http/ubuntu/24.04/vmlinuz ]"; then
            log_info "  ✓ vmlinuz present"
        else
            log_warning "  ✗ vmlinuz missing"
        fi

        if ssh_exec "[ -f ${TARGET_DIR}/http/ubuntu/24.04/initrd ]"; then
            log_info "  ✓ initrd present"
        else
            log_warning "  ✗ initrd missing"
        fi
    else
        log_failure "✗ Ubuntu directory missing"
    fi

    if [ "${files_ok}" -eq "${files_total}" ]; then
        return 0
    else
        log_failure "Boot files check: ${files_ok}/${files_total} present"
        return 1
    fi
}

# ============================================
# TEST 7: FIREWALL CONFIGURED
# ============================================
test_firewall_configured() {
    # Check if UFW is installed
    if ! ssh_exec_sudo "command -v ufw" > /dev/null 2>&1; then
        log_warning "UFW not installed, skipping firewall test"
        return 0
    fi

    # Check UFW status
    if ! ssh_exec_sudo "ufw status 2>/dev/null | grep -q 'Status: active'"; then
        log_warning "UFW not active"
        return 0
    fi

    local ports_ok=0
    local ports_total=4

    # Check port 67 (DHCP)
    if ssh_exec_sudo "ufw status 2>/dev/null | grep -q '67/udp'"; then
        ports_ok=$((ports_ok + 1))
        log_info "✓ Port 67/udp allowed"
    else
        log_warning "✗ Port 67/udp not allowed"
    fi

    # Check port 68 (DHCP)
    if ssh_exec_sudo "ufw status 2>/dev/null | grep -q '68/udp'"; then
        ports_ok=$((ports_ok + 1))
        log_info "✓ Port 68/udp allowed"
    else
        log_warning "✗ Port 68/udp not allowed"
    fi

    # Check port 69 (TFTP)
    if ssh_exec_sudo "ufw status 2>/dev/null | grep -q '69/udp'"; then
        ports_ok=$((ports_ok + 1))
        log_info "✓ Port 69/udp allowed"
    else
        log_warning "✗ Port 69/udp not allowed"
    fi

    # Check port 8001 (HTTP)
    if ssh_exec_sudo "ufw status 2>/dev/null | grep -q '8001/tcp'"; then
        ports_ok=$((ports_ok + 1))
        log_info "✓ Port 8001/tcp allowed"
    else
        log_warning "✗ Port 8001/tcp not allowed"
    fi

    if [ "${ports_ok}" -ge 3 ]; then
        return 0
    else
        log_failure "Firewall check: ${ports_ok}/${ports_total} ports configured"
        return 1
    fi
}

# ============================================
# TEST 8: DNSMASQ LISTENING ON PORTS
# ============================================
test_dnsmasq_listening() {
    local ports_ok=0
    local ports_total=2

    # Check port 67 (DHCP)
    if ssh_exec "ss -ulpn | grep -q ':67 '"; then
        ports_ok=$((ports_ok + 1))
        log_info "✓ dnsmasq listening on port 67 (DHCP)"
    else
        log_failure "✗ dnsmasq not listening on port 67"
    fi

    # Check port 69 (TFTP)
    if ssh_exec "ss -ulpn | grep -q ':69 '"; then
        ports_ok=$((ports_ok + 1))
        log_info "✓ dnsmasq listening on port 69 (TFTP)"
    else
        log_failure "✗ dnsmasq not listening on port 69"
    fi

    if [ "${ports_ok}" -eq "${ports_total}" ]; then
        return 0
    else
        log_failure "dnsmasq listening check: ${ports_ok}/${ports_total} ports"
        return 1
    fi
}

# ============================================
# MAIN TEST EXECUTION
# ============================================
main() {
    echo ""
    echo "============================================"
    echo "PXE Server Test Suite"
    echo "============================================"
    echo "Target: ${TARGET_HOST} (${TARGET_USER})"
    echo "============================================"

    # Run all tests (|| true to continue on failure with set -e)
    run_test "SSH Connectivity" test_ssh_connectivity || true
    run_test "Docker Daemon Running" test_docker_running || true
    run_test "Containers Healthy" test_containers_healthy || true
    run_test "HTTP Server Responds" test_http_server || true
    run_test "TFTP Accessible" test_tftp_accessible || true
    run_test "Boot Files Present" test_boot_files_present || true
    run_test "Firewall Configured" test_firewall_configured || true
    run_test "dnsmasq Listening on Ports" test_dnsmasq_listening || true

    # Print summary
    echo ""
    echo "============================================"
    echo "Test Summary"
    echo "============================================"
    echo "Total tests:  ${TESTS_TOTAL}"
    echo "Passed:       ${TESTS_PASSED}"
    echo "Failed:       ${TESTS_FAILED}"
    echo "============================================"

    if [ "${TESTS_FAILED}" -eq 0 ]; then
        log_success "All tests passed!"
        echo ""
        log_info "PXE server is ready for use"
        log_info "Next step: Test PXE boot with a physical machine"
        echo ""
        exit 0
    else
        log_failure "Some tests failed"
        echo ""
        log_info "Check failed tests above for details"
        log_info "Run './pxe/scripts/manage-pxe-rpi.sh logs' to view container logs"
        echo ""
        exit 1
    fi
}

# Run main function
main "$@"
