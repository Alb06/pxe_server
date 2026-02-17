#!/bin/bash
# ============================================
# PXE - Get MAC Addresses from PXE Target Hosts
# ============================================
# This script retrieves MAC addresses from PXE target hosts
# (x86 machines only - excludes Raspberry Pi which is the PXE server).
# Used for PXE boot configuration (allowed-macs.json).
#
# Target machines: node-01, node-02, node-03
# PXE server: pxe-server (10.0.0.201)
#
# Usage: ./get-mac-addresses.sh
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

# ============================================
# MAIN FUNCTION
# ============================================

print_banner "PXE - MAC Address Discovery"

log_info "This script will connect to PXE target hosts (node-01, node-02, node-03)"
log_info "Raspberry Pi is excluded as it serves as the PXE server"
log_info "Make sure all target hosts are powered on and accessible via SSH"
echo ""

# Check SSH connectivity first
log_step "Testing SSH connectivity..."
all_reachable=true

for i in "${!PXE_TARGET_HOSTS[@]}"; do
    hostname="${PXE_TARGET_HOSTNAMES[$i]}"
    ip="${PXE_TARGET_HOSTS[$i]}"
    user="${PXE_TARGET_USERS[$i]}"

    if test_ssh "${ip}" "${user}"; then
        log_success "${hostname} (${ip}) - SSH OK"
    else
        log_error "${hostname} (${ip}) - SSH FAILED"
        all_reachable=false
    fi
done

echo ""

if [ "$all_reachable" = false ]; then
    log_error "Some hosts are not reachable"
    log_info "Please ensure:"
    echo "  1. All hosts are powered on"
    echo "  2. SSH keys are deployed (run ./setup-local.sh)"
    echo "  3. Network connectivity is working"
    exit 1
fi

# Retrieve MAC addresses
log_step "Retrieving MAC addresses..."
echo ""

declare -A mac_addresses

for i in "${!PXE_TARGET_HOSTS[@]}"; do
    hostname="${PXE_TARGET_HOSTNAMES[$i]}"
    ip="${PXE_TARGET_HOSTS[$i]}"
    user="${PXE_TARGET_USERS[$i]}"

    log_info "Querying ${hostname} (${ip})..."

    # Get the MAC address of the primary network interface
    # This command finds the interface with the default route and gets its MAC
    mac=$(ssh_exec "${ip}" "${user}" "ip route show default | awk '{print \$5}' | head -n1 | xargs -I{} ip link show {} | grep 'link/ether' | awk '{print \$2}'")

    if [ -n "$mac" ]; then
        mac_addresses["$hostname"]="$mac"
        log_success "${hostname}: ${mac}"
    else
        log_error "${hostname}: Failed to retrieve MAC address"
    fi
done

echo ""

# Generate allowed-macs.json file
log_step "Generating configuration files..."
echo ""

ALLOWED_MACS_FILE="${PROJECT_ROOT}/pxe/data/allowed-macs.json"

# Create data directory if it doesn't exist
mkdir -p "${PROJECT_ROOT}/pxe/data"

log_info "Creating ${ALLOWED_MACS_FILE}..."

# Generate JSON structure
echo "{" > "${ALLOWED_MACS_FILE}"

first=true
for i in "${!PXE_TARGET_HOSTS[@]}"; do
    hostname="${PXE_TARGET_HOSTNAMES[$i]}"
    ip="${PXE_TARGET_HOSTS[$i]}"
    mac="${mac_addresses[$hostname]}"

    if [ -n "$mac" ]; then
        if [ "$first" = false ]; then
            echo "," >> "${ALLOWED_MACS_FILE}"
        fi
        first=false

        # Add JSON entry for this MAC
        echo -n "  \"${mac}\": {\"hostname\": \"${hostname}\", \"ip\": \"${ip}\"}" >> "${ALLOWED_MACS_FILE}"
    fi
done

echo "" >> "${ALLOWED_MACS_FILE}"
echo "}" >> "${ALLOWED_MACS_FILE}"

log_success "allowed-macs.json created"

# Display summary
echo ""
print_banner "MAC Address Summary"

# Display JSON content
cat "${ALLOWED_MACS_FILE}"

echo ""
log_success "MAC addresses retrieved successfully!"
echo ""

log_info "Next steps:"
echo "  1. Review the MAC addresses in: ${ALLOWED_MACS_FILE}"
echo "  2. Run ./pxe/scripts/setup-pxe-server.sh to prepare PXE boot files"
echo "  3. Deploy to Raspberry Pi: ./pxe/scripts/deploy-pxe-to-rpi.sh"
echo ""

exit 0
