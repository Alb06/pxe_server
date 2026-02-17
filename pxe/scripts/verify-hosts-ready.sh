#!/bin/bash
# ============================================
# PXE - Verify Target Hosts Ready Script
# ============================================
# This script verifies that PXE target hosts (x86 machines only)
# have been successfully installed via PXE and are ready for deployment.
#
# Target machines: node-01, node-02, node-03
# PXE server: pxe-server (10.0.0.201) - NOT verified by this script
#
# Tests performed:
#   - SSH connectivity
#   - Correct hostname
#   - Correct IP address
#   - User account exists
#   - /opt/homelab directory exists
#
# Usage: ./verify-hosts-ready.sh [--quick]
# ============================================

set -e
set -u

# ============================================
# CONFIGURATION
# ============================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# Load common functions
source "${PROJECT_ROOT}/scripts/utils/common.sh"

# Load inventory
source "${PROJECT_ROOT}/inventory.sh"

QUICK_MODE=false

# ============================================
# PARSE ARGUMENTS
# ============================================

while [[ $# -gt 0 ]]; do
    case $1 in
        --quick)
            QUICK_MODE=true
            shift
            ;;
        *)
            log_error "Unknown option: $1"
            echo "Usage: $0 [--quick]"
            exit 1
            ;;
    esac
done

# ============================================
# VERIFY FUNCTION
# ============================================

verify_host() {
    local hostname=$1
    local ip=$2
    local user=$3

    log_step "Verifying ${hostname} (${ip})..."

    # Test 1: SSH connectivity
    if ! test_ssh "${ip}" "${user}"; then
        log_error "${hostname}: SSH connection failed"
        return 1
    fi
    log_success "${hostname}: SSH connection OK"

    if [ "$QUICK_MODE" = true ]; then
        return 0
    fi

    # Test 2: Hostname verification
    local actual_hostname
    actual_hostname=$(ssh_exec "${ip}" "${user}" "hostname")

    if [ "$actual_hostname" != "$hostname" ]; then
        log_error "${hostname}: Hostname mismatch (expected: ${hostname}, actual: ${actual_hostname})"
        return 1
    fi
    log_success "${hostname}: Hostname correct"

    # Test 3: IP address verification
    local actual_ip
    actual_ip=$(ssh_exec "${ip}" "${user}" "hostname -I | awk '{print \$1}'")

    if [ "$actual_ip" != "$ip" ]; then
        log_error "${hostname}: IP address mismatch (expected: ${ip}, actual: ${actual_ip})"
        return 1
    fi
    log_success "${hostname}: IP address correct"

    # Test 4: User account
    local user_exists
    user_exists=$(ssh_exec "${ip}" "${user}" "id -u ${user} >/dev/null 2>&1 && echo 'yes' || echo 'no'")

    if [ "$user_exists" != "yes" ]; then
        log_error "${hostname}: User ${user} does not exist"
        return 1
    fi
    log_success "${hostname}: User ${user} exists"

    # Test 5: Homelab directory
    local homelab_dir_exists
    homelab_dir_exists=$(ssh_exec "${ip}" "${user}" "[ -d /opt/homelab ] && echo 'yes' || echo 'no'")

    if [ "$homelab_dir_exists" != "yes" ]; then
        log_error "${hostname}: /opt/homelab directory does not exist"
        return 1
    fi
    log_success "${hostname}: /opt/homelab directory exists"

    # Test 6: Check OS version
    local os_version
    os_version=$(ssh_exec "${ip}" "${user}" "lsb_release -d | cut -f2")

    log_info "${hostname}: OS: ${os_version}"

    # Test 7: Check disk space
    local disk_space
    disk_space=$(ssh_exec "${ip}" "${user}" "df -h / | tail -1 | awk '{print \$4}'")

    log_info "${hostname}: Free disk space: ${disk_space}"

    echo ""
    return 0
}

# ============================================
# MAIN EXECUTION
# ============================================

print_banner "PXE - Host Readiness Verification"

log_info "Verifying PXE target hosts: node-01, node-02, node-03"
log_info "Raspberry Pi (PXE server) is NOT included in verification"
echo ""

if [ "$QUICK_MODE" = true ]; then
    log_info "Running in quick mode (SSH test only)"
else
    log_info "Running full verification (SSH, hostname, IP, user, directories)"
fi
echo ""

all_ready=true
ready_count=0
total_count=${#PXE_TARGET_HOSTS[@]}

for i in "${!PXE_TARGET_HOSTS[@]}"; do
    hostname="${PXE_TARGET_HOSTNAMES[$i]}"
    ip="${PXE_TARGET_HOSTS[$i]}"
    user="${PXE_TARGET_USERS[$i]}"

    if verify_host "${hostname}" "${ip}" "${user}"; then
        ready_count=$((ready_count + 1))
    else
        all_ready=false
    fi
done

# Summary
echo ""
print_banner "Verification Summary"

log_info "Hosts checked: ${total_count}"
log_info "Hosts ready: ${ready_count}"
log_info "Hosts failed: $((total_count - ready_count))"
echo ""

if [ "$all_ready" = true ]; then
    log_success "All PXE target hosts are ready for deployment!"
    echo ""
    log_info "Next steps:"
    echo "  1. Stop PXE server: ./pxe/scripts/manage-pxe-rpi.sh stop"
    echo "  2. Run deployment: ./setup-local.sh"
    echo "  3. Deploy services: ./deploy.sh --full"
    echo ""
    exit 0
else
    log_error "Some PXE target hosts are not ready"
    echo ""
    log_info "Troubleshooting:"
    echo "  - Check if PXE installation completed (look for reboot)"
    echo "  - Verify machines are powered on"
    echo "  - Check network connectivity"
    echo "  - Review PXE server logs: ./pxe/scripts/manage-pxe-rpi.sh logs"
    echo ""
    exit 1
fi
