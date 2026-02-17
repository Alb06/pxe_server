#!/bin/bash
# ============================================
# PXE Server - Local Preparation Script
# ============================================
# This script prepares PXE boot files LOCALLY before deployment to Raspberry Pi:
#   - Checks prerequisites (wget, 7z)
#   - Downloads Ubuntu 24.04 ISO and extracts kernel/initrd
#   - Downloads iPXE bootloader (UEFI)
#   - Downloads PXELINUX (BIOS legacy)
#   - Updates boot.ipxe with server IP and MAC addresses
#   - Validates configuration
#
# This script does NOT deploy to Raspberry Pi. Use deploy-pxe-to-rpi.sh for that.
#
# Usage: ./setup-pxe-server.sh
# ============================================

set -e
set -u

# ============================================
# CONFIGURATION
# ============================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
PXE_ROOT="${PROJECT_ROOT}/pxe"

# Load common functions
source "${PROJECT_ROOT}/scripts/utils/common.sh"

# Load inventory
source "${PROJECT_ROOT}/inventory.sh"

# Ubuntu version
UBUNTU_VERSION="24.04.3"
UBUNTU_ISO_URL="https://releases.ubuntu.com/24.04.3/ubuntu-24.04.3-live-server-amd64.iso"
UBUNTU_ISO_FILE="${PXE_ROOT}/http/ubuntu/ubuntu-24.04.3-live-server-amd64.iso"

# iPXE bootloader
IPXE_EFI_URL="https://boot.ipxe.org/ipxe.efi"
IPXE_EFI_FILE="${PXE_ROOT}/tftp/efi64/bootx64.efi"

# PXELINUX bootloader (legacy BIOS)
SYSLINUX_VERSION="6.03"
PXELINUX_URL="https://mirrors.edge.kernel.org/pub/linux/utils/boot/syslinux/syslinux-${SYSLINUX_VERSION}.tar.gz"

# ============================================
# HELPER FUNCTIONS
# ============================================

check_prerequisites() {
    log_step "Checking prerequisites..."

    local missing_deps=()

    # Check wget
    if ! command -v wget &> /dev/null; then
        log_error "wget is not installed"
        missing_deps+=("wget")
    fi

    # Check 7z for ISO extraction (required on WSL)
    if grep -qi microsoft /proc/version 2>/dev/null || grep -qi wsl /proc/version 2>/dev/null; then
        # Running on WSL - 7z is required
        if ! command -v 7z &> /dev/null; then
            log_warning "7z (p7zip-full) not found - required for ISO extraction on WSL"
            log_info "Installing p7zip-full automatically..."

            if sudo apt-get update -qq && sudo apt-get install -y p7zip-full; then
                log_success "p7zip-full installed successfully"
            else
                log_error "Failed to install p7zip-full"
                log_info "Install manually with: sudo apt-get install p7zip-full"
                missing_deps+=("p7zip-full")
            fi
        else
            log_success "7z: available"
        fi
    else
        # Native Linux - can use mount, but 7z is preferred
        if ! command -v 7z &> /dev/null && ! command -v unzip &> /dev/null; then
            log_info "7z/unzip not found - will use mount for ISO extraction"
        fi
    fi

    if [ ${#missing_deps[@]} -gt 0 ]; then
        log_error "Missing dependencies: ${missing_deps[*]}"
        echo ""
        log_info "Install missing dependencies:"
        echo "  - wget: sudo apt-get install wget"
        echo "  - p7zip-full: sudo apt-get install p7zip-full"
        exit 1
    fi

    log_success "All prerequisites met"
    echo ""
}

download_ubuntu_iso() {
    log_step "Downloading Ubuntu 24.04 ISO..."

    if [ -f "${UBUNTU_ISO_FILE}" ]; then
        log_info "ISO already exists: ${UBUNTU_ISO_FILE}"
        log_info "Skipping download (delete the file to re-download)"
        echo ""
        return 0
    fi

    log_info "Downloading from: ${UBUNTU_ISO_URL}"
    log_info "This may take 10-15 minutes depending on your connection..."
    log_warning "Size: ~3.2 GB"
    echo ""

    wget --progress=bar:force:noscroll "${UBUNTU_ISO_URL}" -O "${UBUNTU_ISO_FILE}" || {
        log_error "Failed to download Ubuntu ISO"
        rm -f "${UBUNTU_ISO_FILE}"
        exit 1
    }

    log_success "Ubuntu ISO downloaded"
    echo ""
}

extract_kernel_initrd() {
    log_step "Extracting kernel and initrd from ISO..."

    local kernel_file="${PXE_ROOT}/http/ubuntu/24.04/vmlinuz"
    local initrd_file="${PXE_ROOT}/http/ubuntu/24.04/initrd"

    if [ -f "${kernel_file}" ] && [ -f "${initrd_file}" ]; then
        log_info "Kernel and initrd already extracted"
        log_info "Skipping extraction (delete files to re-extract)"
        echo ""
        return 0
    fi

    # Create temporary mount point
    local mount_dir="${PXE_ROOT}/http/ubuntu/.iso_mount"
    mkdir -p "${mount_dir}"

    log_info "Mounting ISO..."

    # Check if running in WSL or native Linux
    if grep -qi microsoft /proc/version 2>/dev/null || grep -qi wsl /proc/version 2>/dev/null; then
        # WSL - use 7z or unzip
        if command -v 7z &> /dev/null; then
            log_info "Extracting with 7z..."
            7z x -o"${mount_dir}" "${UBUNTU_ISO_FILE}" casper/vmlinuz casper/initrd &> /dev/null || {
                log_error "Failed to extract with 7z"
                rm -rf "${mount_dir}"
                exit 1
            }
        else
            log_error "7z not available on WSL"
            log_info "Install with: sudo apt-get install p7zip-full"
            rm -rf "${mount_dir}"
            exit 1
        fi
    else
        # Native Linux - use mount
        sudo mount -o loop,ro "${UBUNTU_ISO_FILE}" "${mount_dir}" || {
            log_error "Failed to mount ISO"
            rm -rf "${mount_dir}"
            exit 1
        }
    fi

    # Copy kernel and initrd
    log_info "Copying kernel and initrd..."
    cp "${mount_dir}/casper/vmlinuz" "${kernel_file}" || {
        log_error "Failed to copy kernel"
        sudo umount "${mount_dir}" 2>/dev/null || true
        rm -rf "${mount_dir}"
        exit 1
    }

    cp "${mount_dir}/casper/initrd" "${initrd_file}" || {
        log_error "Failed to copy initrd"
        sudo umount "${mount_dir}" 2>/dev/null || true
        rm -rf "${mount_dir}"
        exit 1
    }

    # Cleanup
    if mount | grep -q "${mount_dir}"; then
        sudo umount "${mount_dir}"
    fi
    rm -rf "${mount_dir}"

    log_success "Kernel and initrd extracted"
    echo ""
}

download_ipxe_bootloader() {
    log_step "Downloading iPXE bootloader (UEFI)..."

    if [ -f "${IPXE_EFI_FILE}" ]; then
        log_info "iPXE bootloader already exists"
        log_info "Skipping download (delete the file to re-download)"
        echo ""
        return 0
    fi

    log_info "Downloading from: ${IPXE_EFI_URL}"

    wget --quiet "${IPXE_EFI_URL}" -O "${IPXE_EFI_FILE}" || {
        log_error "Failed to download iPXE bootloader"
        rm -f "${IPXE_EFI_FILE}"
        exit 1
    }

    log_success "iPXE bootloader downloaded"
    echo ""
}

download_pxelinux_bootloader() {
    log_step "Downloading PXELINUX bootloader (Legacy BIOS)..."

    local pxelinux_file="${PXE_ROOT}/tftp/pxelinux.0"
    local ldlinux_file="${PXE_ROOT}/tftp/ldlinux.c32"

    if [ -f "${pxelinux_file}" ] && [ -f "${ldlinux_file}" ]; then
        log_info "PXELINUX bootloader already exists"
        log_info "Skipping download (delete the files to re-download)"
        echo ""
        return 0
    fi

    log_info "Downloading SYSLINUX ${SYSLINUX_VERSION}..."

    local tmp_dir="${PXE_ROOT}/.tmp_syslinux"
    mkdir -p "${tmp_dir}"

    wget --quiet "${PXELINUX_URL}" -O "${tmp_dir}/syslinux.tar.gz" || {
        log_error "Failed to download SYSLINUX"
        rm -rf "${tmp_dir}"
        exit 1
    }

    log_info "Extracting PXELINUX files..."
    tar -xzf "${tmp_dir}/syslinux.tar.gz" -C "${tmp_dir}" || {
        log_error "Failed to extract SYSLINUX"
        rm -rf "${tmp_dir}"
        exit 1
    }

    # Copy required files
    cp "${tmp_dir}/syslinux-${SYSLINUX_VERSION}/bios/core/pxelinux.0" "${pxelinux_file}"
    cp "${tmp_dir}/syslinux-${SYSLINUX_VERSION}/bios/com32/elflink/ldlinux/ldlinux.c32" "${ldlinux_file}"

    # Cleanup
    rm -rf "${tmp_dir}"

    log_success "PXELINUX bootloader downloaded"
    echo ""
}

validate_pxe_data() {
    log_step "Validating PXE server data files..."

    local allowed_macs_file="${PXE_ROOT}/data/allowed-macs.json"

    # Check if allowed-macs.json exists
    if [ ! -f "${allowed_macs_file}" ]; then
        log_warning "allowed-macs.json not found"
        log_info "Run: ./pxe/scripts/get-mac-addresses.sh to generate it"
        echo ""
        log_info "The PXE server will work, but installation control requires this file"
        echo ""
        return 0
    fi

    # Validate JSON structure
    if command -v python3 &> /dev/null; then
        if python3 -c "import json; json.load(open('${allowed_macs_file}'))" 2>/dev/null; then
            log_success "allowed-macs.json is valid JSON"

            # Show MACs count
            local mac_count
            mac_count=$(python3 -c "import json; data=json.load(open('${allowed_macs_file}')); print(len(data))")
            log_info "Found ${mac_count} MAC address(es) configured"
        else
            log_warning "allowed-macs.json has invalid JSON syntax"
        fi
    fi

    echo ""
}

validate_configuration() {
    log_step "Validating PXE configuration..."

    local all_good=true

    # Check Docker files
    if [ ! -f "${PXE_ROOT}/docker-compose.yml" ]; then
        log_error "docker-compose.yml not found"
        all_good=false
    fi

    if [ ! -f "${PXE_ROOT}/config/dnsmasq.conf" ]; then
        log_error "dnsmasq.conf not found"
        all_good=false
    fi

    if [ ! -f "${PXE_ROOT}/http-server/pxe_server.py" ]; then
        log_error "pxe_server.py not found"
        all_good=false
    fi

    # Check boot files
    if [ ! -f "${PXE_ROOT}/tftp/boot.ipxe" ]; then
        log_error "boot.ipxe not found"
        all_good=false
    fi

    if [ ! -f "${IPXE_EFI_FILE}" ]; then
        log_error "iPXE bootloader not found"
        all_good=false
    fi

    # Check Ubuntu files
    if [ ! -f "${PXE_ROOT}/http/ubuntu/24.04/vmlinuz" ]; then
        log_error "Ubuntu kernel not found"
        all_good=false
    fi

    if [ ! -f "${PXE_ROOT}/http/ubuntu/24.04/initrd" ]; then
        log_error "Ubuntu initrd not found"
        all_good=false
    fi

    # Check autoinstall configs
    for hostname in node-01 node-02 node-03; do
        if [ ! -f "${PXE_ROOT}/http/ubuntu/autoinstall/${hostname}/user-data" ]; then
            log_error "autoinstall user-data for ${hostname} not found"
            all_good=false
        fi
    done

    # Check cache directory exists
    if [ ! -d "${PXE_ROOT}/cache/apt-cacher-ng" ]; then
        log_info "Creating apt-cacher-ng cache directory..."
        mkdir -p "${PXE_ROOT}/cache/apt-cacher-ng"
    fi

    if [ "$all_good" = true ]; then
        log_success "All configuration files present"
    else
        log_error "Some configuration files missing"
        exit 1
    fi

    echo ""
}

show_next_steps() {
    print_banner "PXE Server Setup Complete!"

    log_success "PXE server is ready to use"
    echo ""

    log_info "Next steps:"
    echo ""
    echo "  1. Start the PXE server:"
    echo "     ./pxe/scripts/start-pxe-server.sh"
    echo ""
    echo "  2. Configure BIOS on each machine:"
    echo "     - Enter BIOS (usually F2, F12, or DEL during boot)"
    echo "     - Enable Network Boot / PXE Boot"
    echo "     - Set boot order: Network Boot first"
    echo "     - Save and exit"
    echo ""
    echo "  3. Power on machines to trigger PXE boot"
    echo "     - Machines will automatically install Ubuntu 24.04"
    echo "     - Installation takes ~15 minutes per machine"
    echo "     - All 3 x86 machines can boot simultaneously"
    echo ""
    echo "  4. Verify installation completed:"
    echo "     ./pxe/scripts/verify-hosts-ready.sh"
    echo ""
    echo "  5. Stop the PXE server when done:"
    echo "     ./pxe/scripts/stop-pxe-server.sh"
    echo ""
    echo "  6. Monitor apt-cacher-ng cache statistics:"
    echo "     http://10.0.0.201:3142/acng-report.html"
    echo ""

    log_warning "IMPORTANT: Update passwords in autoinstall files!"
    echo "  Edit these files and replace the placeholder password hash:"
    echo "  - pxe/http/ubuntu/autoinstall/node-01/user-data"
    echo "  - pxe/http/ubuntu/autoinstall/node-02/user-data"
    echo "  - pxe/http/ubuntu/autoinstall/node-03/user-data"
    echo ""
    echo "  Generate password hash with:"
    echo "  mkpasswd --method=SHA-512 'your_password'"
    echo ""
}

# ============================================
# MAIN EXECUTION
# ============================================

main() {
    print_banner "PXE Server - Initial Setup"

    log_info "This script will configure the PXE server for automated OS installation"
    echo ""

    # Check prerequisites
    check_prerequisites

    # Download and prepare boot files
    download_ubuntu_iso
    extract_kernel_initrd
    download_ipxe_bootloader
    download_pxelinux_bootloader

    # Validate PXE data files
    validate_pxe_data

    # Validate everything
    validate_configuration

    # Show next steps
    show_next_steps
}

# Run main
main "$@"
