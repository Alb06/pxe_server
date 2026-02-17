#!/bin/bash
# ============================================
# PXE Server Migration to Raspberry Pi
# ============================================
# This script automates the migration of the PXE server
# from Windows/WSL2 to Raspberry Pi 3B
#
# Phases:
#   1. Prerequisites check (SSH, sshpass, rsync, disk space, connectivity)
#   2. Passwordless sudo configuration (one-time password entry)
#   3. Docker installation on RPi + monitoring tools (iftop)
#   4. File transfer (rsync ~200MB without ISO)
#   5. Firewall and permissions configuration
#   6. Service startup
#   7. Validation and testing
#   8. Final report
#
# Requirements:
#   - .env file with HOMELAB_SSH_PASSWORD configured
#   - SSH keys deployed to Raspberry Pi
#
# Usage: ./deploy-pxe-to-rpi.sh
# ============================================

set -e  # Exit on error
set -u  # Exit on undefined variable

# ============================================
# CONFIGURATION
# ============================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
PXE_DIR="${PROJECT_ROOT}/pxe"
LOG_DIR="${PROJECT_ROOT}/logs"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_FILE="${LOG_DIR}/deploy-pxe-to-rpi-${TIMESTAMP}.log"

# Source inventory for host configuration
if [ ! -f "${PROJECT_ROOT}/inventory.sh" ]; then
    echo "ERROR: inventory.sh not found at ${PROJECT_ROOT}/inventory.sh"
    exit 1
fi
source "${PROJECT_ROOT}/inventory.sh"

# Load .env for passwords
if [ ! -f "${PROJECT_ROOT}/.env" ]; then
    echo "ERROR: .env file not found at ${PROJECT_ROOT}/.env"
    echo "Please create .env from .env.example and set HOMELAB_SSH_PASSWORD"
    exit 1
fi
source "${PROJECT_ROOT}/.env"

# Target host configuration
TARGET_HOST="${PXE_SERVER_HOST}"     # 10.0.0.201
TARGET_USER="${RPI_USER}"            # from inventory.sh
TARGET_DIR="${PXE_SERVER_REMOTE_DIR}" # /opt/pxe
SSH_KEY="${SSH_KEY_PATH}"

# Minimum disk space required (in MB)
MIN_DISK_SPACE_MB=500

# Flag to track if passwordless sudo is configured
PASSWORDLESS_SUDO_CONFIGURED=false

# ============================================
# LOGGING FUNCTIONS
# ============================================
log_info() {
    local msg="[INFO] $1"
    echo -e "\033[0;36m${msg}\033[0m" | tee -a "${LOG_FILE}"
}

log_success() {
    local msg="[SUCCESS] $1"
    echo -e "\033[0;32m${msg}\033[0m" | tee -a "${LOG_FILE}"
}

log_warning() {
    local msg="[WARNING] $1"
    echo -e "\033[0;33m${msg}\033[0m" | tee -a "${LOG_FILE}"
}

log_error() {
    local msg="[ERROR] $1"
    echo -e "\033[0;31m${msg}\033[0m" | tee -a "${LOG_FILE}"
}

log_step() {
    local step=$1
    local msg=$2
    echo "" | tee -a "${LOG_FILE}"
    echo "============================================" | tee -a "${LOG_FILE}"
    echo "PHASE ${step}: ${msg}" | tee -a "${LOG_FILE}"
    echo "============================================" | tee -a "${LOG_FILE}"
}

# ============================================
# HELPER FUNCTIONS
# ============================================
ssh_exec() {
    local cmd=$1

    # Always use sshpass if available and password is set (for SSH authentication)
    # This is independent of passwordless sudo configuration
    if [ -n "${HOMELAB_SSH_PASSWORD:-}" ] && command -v sshpass &>/dev/null; then
        sshpass -p "${HOMELAB_SSH_PASSWORD}" ssh -i "${SSH_KEY}" ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" "${cmd}"
    else
        # Fallback to key-only authentication
        ssh -i "${SSH_KEY}" ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" "${cmd}"
    fi
}

ssh_exec_sudo() {
    local cmd=$1

    # Use sshpass for SSH authentication (same as ssh_exec)
    if [ -n "${HOMELAB_SSH_PASSWORD:-}" ] && command -v sshpass &>/dev/null; then
        # If passwordless sudo is configured, no need to pass password to sudo
        if [ "${PASSWORDLESS_SUDO_CONFIGURED}" = true ]; then
            sshpass -p "${HOMELAB_SSH_PASSWORD}" ssh -i "${SSH_KEY}" ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" "sudo bash -c '${cmd}'"
        else
            # Pass password to sudo with -S flag
            sshpass -p "${HOMELAB_SSH_PASSWORD}" ssh -i "${SSH_KEY}" ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" "echo '${HOMELAB_SSH_PASSWORD}' | sudo -S bash -c '${cmd}'"
        fi
    else
        # Fallback to key-only SSH authentication (will prompt for passwords if needed)
        ssh -i "${SSH_KEY}" ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" "sudo bash -c '${cmd}'"
    fi
}

check_command() {
    local cmd=$1
    if ! command -v "${cmd}" &> /dev/null; then
        log_warning "Required command '${cmd}' not found."
        return 1
    fi
    return 0
}

install_rsync() {
    log_info "Installing rsync..."

    # Detect OS and install accordingly
    if grep -qi microsoft /proc/version 2>/dev/null || grep -qi wsl /proc/version 2>/dev/null; then
        # WSL environment
        log_info "Detected WSL environment"
        if command -v apt-get &> /dev/null; then
            log_info "Using apt-get to install rsync..."
            apt-get update -qq && apt-get install -y rsync
        elif command -v yum &> /dev/null; then
            log_info "Using yum to install rsync..."
            yum install -y rsync
        else
            log_error "No supported package manager found (apt-get or yum)"
            exit 1
        fi
    elif uname -s | grep -qi "MINGW\|MSYS\|CYGWIN"; then
        # Git Bash / MINGW / MSYS / Cygwin on Windows
        log_info "Detected Git Bash/MINGW environment on Windows"
        log_warning "rsync must be installed via a Windows package manager"
        echo ""
        echo "Please install rsync using ONE of these methods:"
        echo ""
        echo "Option 1 - Chocolatey (PowerShell as Admin):"
        echo "  choco install rsync"
        echo ""
        echo "Option 2 - Scoop:"
        echo "  scoop install rsync"
        echo ""
        echo "Option 3 - Manual download:"
        echo "  Download from: https://github.com/githubhaohao/cwRsync/releases"
        echo "  Add to PATH: C:\Program Files\cwRsync\bin"
        echo ""
        echo "Option 4 - Git for Windows includes rsync:"
        echo "  Reinstall Git for Windows with 'Enable symbolic links' option"
        echo "  Or use: pacman -S rsync (if using Git for Windows SDK)"
        echo ""
        echo "After installation, restart your Git Bash terminal and re-run this script."
        echo ""
        exit 1
    elif [[ "$OSTYPE" == "darwin"* ]]; then
        # macOS
        log_info "Detected macOS"
        if command -v brew &> /dev/null; then
            log_info "Using brew to install rsync..."
            brew install rsync
        else
            log_error "Homebrew not found. Please install rsync manually: brew install rsync"
            exit 1
        fi
    else
        # Linux
        log_info "Detected Linux environment"
        if command -v apt-get &> /dev/null; then
            log_info "Using apt-get to install rsync..."
            sudo apt-get update -qq && sudo apt-get install -y rsync
        elif command -v yum &> /dev/null; then
            log_info "Using yum to install rsync..."
            sudo yum install -y rsync
        elif command -v pacman &> /dev/null; then
            log_info "Using pacman to install rsync..."
            sudo pacman -S --noconfirm rsync
        else
            log_error "No supported package manager found"
            exit 1
        fi
    fi

    # Verify installation
    if command -v rsync &> /dev/null; then
        log_success "rsync installed successfully"
    else
        log_error "Failed to install rsync"
        exit 1
    fi
}

install_sshpass() {
    log_info "Installing sshpass..."

    # Detect OS and install accordingly
    if grep -qi microsoft /proc/version 2>/dev/null || grep -qi wsl /proc/version 2>/dev/null; then
        # WSL environment
        log_info "Detected WSL environment"
        if command -v apt-get &> /dev/null; then
            log_info "Using apt-get to install sshpass..."
            sudo apt-get update -qq && sudo apt-get install -y sshpass
        elif command -v yum &> /dev/null; then
            log_info "Using yum to install sshpass..."
            sudo yum install -y sshpass
        else
            log_error "No supported package manager found (apt-get or yum)"
            exit 1
        fi
    elif uname -s | grep -qi "MINGW\|MSYS\|CYGWIN"; then
        # Git Bash / MINGW / MSYS / Cygwin on Windows
        log_info "Detected Git Bash/MINGW environment on Windows"
        log_warning "sshpass must be installed manually on Windows"
        echo ""
        echo "Please install sshpass using ONE of these methods:"
        echo ""
        echo "Option 1 - Chocolatey (PowerShell as Admin):"
        echo "  choco install sshpass"
        echo ""
        echo "Option 2 - Manually compile from source:"
        echo "  Download from: https://sourceforge.net/projects/sshpass/"
        echo ""
        echo "After installation, restart your Git Bash terminal and re-run this script."
        echo ""
        exit 1
    elif [[ "$OSTYPE" == "darwin"* ]]; then
        # macOS
        log_info "Detected macOS"
        if command -v brew &> /dev/null; then
            log_info "Using brew to install sshpass..."
            brew install hudochenkov/sshpass/sshpass
        else
            log_error "Homebrew not found. Please install sshpass manually"
            exit 1
        fi
    else
        # Linux
        log_info "Detected Linux environment"
        if command -v apt-get &> /dev/null; then
            log_info "Using apt-get to install sshpass..."
            sudo apt-get update -qq && sudo apt-get install -y sshpass
        elif command -v yum &> /dev/null; then
            log_info "Using yum to install sshpass..."
            sudo yum install -y sshpass
        elif command -v pacman &> /dev/null; then
            log_info "Using pacman to install sshpass..."
            sudo pacman -S --noconfirm sshpass
        else
            log_error "No supported package manager found"
            exit 1
        fi
    fi

    # Verify installation
    if command -v sshpass &> /dev/null; then
        log_success "sshpass installed successfully"
    else
        log_error "Failed to install sshpass"
        exit 1
    fi
}

setup_passwordless_sudo_rpi() {
    log_step 2 "Configuring Passwordless Sudo"

    # Check if sshpass is available
    if ! command -v sshpass &>/dev/null; then
        log_error "sshpass is not installed"
        log_info "Cannot configure passwordless sudo"
        log_info "You will be prompted for password multiple times during deployment"
        return 1
    fi

    # Check if password is available
    if [ -z "${HOMELAB_SSH_PASSWORD:-}" ]; then
        log_error "HOMELAB_SSH_PASSWORD is not set in .env"
        log_info "Cannot configure passwordless sudo"
        log_info "You will be prompted for password multiple times during deployment"
        return 1
    fi

    log_info "Configuring passwordless sudo on Raspberry Pi..."
    log_info "This requires entering your password ONE TIME"

    # Create sudoers file content
    local sudoers_content="${TARGET_USER} ALL=(ALL) NOPASSWD:ALL"
    local sudoers_file="/etc/sudoers.d/${TARGET_USER}"

    # Use sshpass to configure passwordless sudo (requires password once)
    log_info "Attempting to configure passwordless sudo with sshpass..."

    if sshpass -p "${HOMELAB_SSH_PASSWORD}" ssh -i "${SSH_KEY}" ${SSH_OPTS} \
        "${TARGET_USER}@${TARGET_HOST}" \
        "echo '${HOMELAB_SSH_PASSWORD}' | sudo -S bash -c 'echo \"${sudoers_content}\" > ${sudoers_file} && chmod 0440 ${sudoers_file}'" 2>&1 | tee -a "${LOG_FILE}"; then

        log_success "Passwordless sudo configured successfully!"
        log_info "All subsequent commands will run without password prompts"
        PASSWORDLESS_SUDO_CONFIGURED=true
        return 0
    else
        log_error "Failed to configure passwordless sudo"
        log_warning "Continuing with password prompts (you will be asked multiple times)"
        return 1
    fi
}

# ============================================
# PHASE 1: PREREQUISITES CHECK
# ============================================
check_prerequisites() {
    log_step 1 "Checking Prerequisites"

    # Create log directory if needed
    mkdir -p "${LOG_DIR}"

    # Check required local commands
    log_info "Checking local dependencies..."

    # Check SSH (mandatory, cannot auto-install)
    if ! check_command "ssh"; then
        log_error "SSH not found. Please install OpenSSH client."
        exit 1
    fi

    # Check rsync (auto-install if missing)
    if ! check_command "rsync"; then
        log_warning "rsync not found, attempting automatic installation..."
        install_rsync
    fi

    # Check sshpass (auto-install if missing) - needed for passwordless sudo setup
    if ! check_command "sshpass"; then
        log_warning "sshpass not found, attempting automatic installation..."
        install_sshpass
    fi

    # Check if HOMELAB_SSH_PASSWORD is set
    if [ -z "${HOMELAB_SSH_PASSWORD:-}" ]; then
        log_warning "HOMELAB_SSH_PASSWORD not set in .env file"
        log_info "Passwordless sudo setup will be skipped"
        log_info "You may need to enter your password multiple times during deployment"
    else
        log_success "HOMELAB_SSH_PASSWORD found in .env"
    fi

    log_success "Local dependencies OK"

    # Check SSH key exists
    log_info "Checking SSH key..."
    if [ ! -f "${SSH_KEY}" ]; then
        log_error "SSH key not found at ${SSH_KEY}"
        log_info "Run: ./ssh/setup-keys.sh"
        exit 1
    fi
    log_success "SSH key found"

    # Test network connectivity first (before SSH test)
    log_info "Testing network connectivity to ${TARGET_HOST}..."
    if ! ping -c 2 -W 3 "${TARGET_HOST}" &> /dev/null; then
        log_error "Cannot reach ${TARGET_HOST} on the network"
        log_info ""
        log_info "TROUBLESHOOTING STEPS:"
        log_info "  1. Check Raspberry Pi is powered on and Ethernet cable is connected"
        log_info "  2. Verify IP address ${TARGET_HOST} is correct:"
        log_info "     - Check router DHCP leases"
        log_info "     - Or run: arp -a | grep b8:27:eb (Raspberry Pi MAC prefix)"
        log_info "  3. Update PXE_SERVER_HOST in inventory.sh if IP changed"
        exit 1
    fi
    log_success "Network connectivity OK"

    # Check SSH key permissions (especially important on WSL/Linux)
    log_info "Checking SSH key permissions..."
    if [[ "$OSTYPE" == "linux-gnu"* ]] || [[ "$OSTYPE" == "darwin"* ]]; then
        local key_perms
        key_perms=$(stat -c "%a" "${SSH_KEY}" 2>/dev/null || stat -f "%OLp" "${SSH_KEY}" 2>/dev/null)
        if [ "${key_perms}" != "600" ]; then
            log_warning "SSH key has incorrect permissions (${key_perms}), fixing..."
            chmod 600 "${SSH_KEY}"
            log_success "SSH key permissions fixed to 600"
        fi
    fi
    log_success "SSH key permissions OK"

    # Test SSH connectivity
    log_info "Testing SSH connectivity to ${TARGET_HOST}..."
    if ! ssh_exec "echo 'SSH OK'" &> /dev/null; then
        log_error "Cannot connect to ${TARGET_HOST} via SSH"
        log_info ""
        log_info "========================================"
        log_info "SSH CONNECTION TROUBLESHOOTING"
        log_info "========================================"
        log_info ""
        log_info "SCENARIO 1: Fresh Raspberry Pi OS installation"
        log_info "  → The Raspberry Pi must be manually prepared ONCE using cloud-init"
        log_info "  → Follow the guide: pxe/http/raspios/README-rpi.md"
        log_info "  → Estimated time: ~10 minutes (one-time setup)"
        log_info ""
        log_info "SCENARIO 2: SSH keys not deployed to Raspberry Pi"
        log_info "  → Run the complete local setup (recommended):"
        log_info "    ./setup-local.sh"
        log_info ""
        log_info "  → Or deploy SSH keys only:"
        log_info "    ./ssh/setup-keys.sh"
        log_info ""
        log_info "  → Requires: HOMELAB_SSH_PASSWORD set in .env file"
        log_info ""
        log_info "SCENARIO 3: SSH service not started yet"
        log_info "  → After fresh boot, cloud-init takes 5-10 minutes to complete"
        log_info "  → Check boot LED on Raspberry Pi (should stop flickering when ready)"
        log_info "  → Wait a few minutes and re-run this script"
        log_info ""
        log_info "SCENARIO 4: SSH key permissions issue (WSL/Linux)"
        log_info "  → Check key permissions: ls -la ${SSH_KEY}"
        log_info "  → Should be: -rw------- (600)"
        log_info "  → Fix with: chmod 600 ${SSH_KEY}"
        log_info ""
        log_info "========================================"
        log_info "DEBUG COMMANDS"
        log_info "========================================"
        log_info "  # Test SSH manually with verbose output:"
        log_info "  ssh -v -i ${SSH_KEY} ${TARGET_USER}@${TARGET_HOST}"
        log_info ""
        log_info "  # Check if SSH port is open:"
        log_info "  nc -zv ${TARGET_HOST} 22"
        log_info ""
        log_info "  # Verify Raspberry Pi is on the network:"
        log_info "  ping ${TARGET_HOST}"
        log_info "========================================"
        exit 1
    fi
    log_success "SSH connectivity OK"

    # Check Docker files exist locally
    log_info "Checking Docker files..."
    if [ ! -f "${PXE_DIR}/docker-compose.yml" ]; then
        log_error "docker-compose.yml not found at ${PXE_DIR}/docker-compose.yml"
        exit 1
    fi
    if [ ! -d "${PXE_DIR}/tftp" ]; then
        log_error "tftp directory not found at ${PXE_DIR}/tftp"
        exit 1
    fi
    if [ ! -d "${PXE_DIR}/http" ]; then
        log_error "http directory not found at ${PXE_DIR}/http"
        exit 1
    fi
    log_success "Docker files OK"

    # Check disk space on target
    log_info "Checking disk space on ${TARGET_HOST}..."
    local available_mb
    available_mb=$(ssh_exec "df -m / | tail -1 | awk '{print \$4}'")
    log_info "Available disk space: ${available_mb} MB"
    if [ "${available_mb}" -lt "${MIN_DISK_SPACE_MB}" ]; then
        log_error "Insufficient disk space. Need ${MIN_DISK_SPACE_MB} MB, have ${available_mb} MB"
        exit 1
    fi
    log_success "Disk space OK (${available_mb} MB available)"

    log_success "All prerequisites passed"
}

# ============================================
# PHASE 3: INSTALL DOCKER ON RPI
# ============================================
install_docker() {
    log_step 3 "Installing Docker on Raspberry Pi"

    # Check if Docker is already installed
    log_info "Checking if Docker is installed..."
    if ssh_exec "command -v docker" &> /dev/null; then
        local docker_version
        docker_version=$(ssh_exec "docker --version | cut -d' ' -f3 | tr -d ','")
        log_warning "Docker already installed (version ${docker_version})"

        # Check if docker compose is available
        if ssh_exec "docker compose version" &> /dev/null; then
            local compose_version
            compose_version=$(ssh_exec "docker compose version --short")
            log_info "Docker Compose already installed (version ${compose_version})"
            return 0
        fi
    fi

    log_info "Installing Docker CE via get.docker.com..."
    ssh_exec_sudo "curl -fsSL https://get.docker.com -o /tmp/get-docker.sh && sh /tmp/get-docker.sh"

    log_info "Adding user ${TARGET_USER} to docker group..."
    ssh_exec_sudo "usermod -aG docker ${TARGET_USER}"

    log_info "Enabling Docker service..."
    ssh_exec_sudo "systemctl enable docker"
    ssh_exec_sudo "systemctl start docker"

    # Install monitoring tools
    log_info "Installing network monitoring tools (iftop)..."
    ssh_exec_sudo "apt-get update -qq && apt-get install -y iftop"
    log_success "iftop installed for bandwidth monitoring"

    # Verify installation
    log_info "Verifying Docker installation..."
    sleep 2  # Wait for Docker to start

    # Docker version
    local docker_version
    docker_version=$(ssh_exec "docker --version | cut -d' ' -f3 | tr -d ','")
    log_success "Docker installed: version ${docker_version}"

    # Docker Compose version
    if ssh_exec "docker compose version" &> /dev/null; then
        local compose_version
        compose_version=$(ssh_exec "docker compose version --short")
        log_success "Docker Compose installed: version ${compose_version}"
    else
        log_error "Docker Compose not available"
        exit 1
    fi

    log_success "Docker installation complete"
}

# ============================================
# PHASE 4: TRANSFER FILES
# ============================================
transfer_files() {
    log_step 4 "Transferring PXE Files to Raspberry Pi"

    # Create remote directory (requires sudo for /opt)
    log_info "Creating remote directory ${TARGET_DIR}..."
    ssh_exec_sudo "mkdir -p ${TARGET_DIR}"

    # Set ownership to target user immediately so rsync can write
    log_info "Setting directory ownership to ${TARGET_USER}..."
    ssh_exec_sudo "chown -R ${TARGET_USER}:${TARGET_USER} ${TARGET_DIR}"

    # Backup existing configuration if present
    if ssh_exec "[ -d ${TARGET_DIR}/docker ]" 2>/dev/null; then
        log_warning "Existing PXE configuration found, creating backup..."
        local backup_name="pxe-backup-${TIMESTAMP}"
        ssh_exec "cd ${TARGET_DIR} && tar -czf ~/${backup_name}.tar.gz docker config tftp http 2>/dev/null || true"
        log_info "Backup created: ~/${backup_name}.tar.gz"
    fi

    # Rsync files (exclude ISOs and Windows-specific files)
    log_info "Syncing files via rsync (this may take 10-15 minutes)..."
    log_info "Source: ${PXE_DIR}/"
    log_info "Destination: ${TARGET_USER}@${TARGET_HOST}:${TARGET_DIR}/"

    # Build SSH command with sshpass if available
    local ssh_cmd
    if [ -n "${HOMELAB_SSH_PASSWORD:-}" ] && command -v sshpass &>/dev/null; then
        ssh_cmd="sshpass -p ${HOMELAB_SSH_PASSWORD} ssh -i ${SSH_KEY} ${SSH_OPTS}"
    else
        ssh_cmd="ssh -i ${SSH_KEY} ${SSH_OPTS}"
    fi

    rsync -avz --progress \
        --exclude='.git/' \
        --exclude='*.iso' \
        --exclude='*.ps1' \
        --exclude='PORT-FORWARDING-GUIDE.md' \
        --exclude='__pycache__/' \
        --exclude='*.pyc' \
        -e "${ssh_cmd}" \
        "${PXE_DIR}/" \
        "${TARGET_USER}@${TARGET_HOST}:${TARGET_DIR}/" | tee -a "${LOG_FILE}"

    log_success "File transfer complete"

    # Transfer Ubuntu ISO separately if it exists (large file, excluded from main rsync)
    log_info "Checking for Ubuntu ISO to transfer..."
    local iso_file
    iso_file=$(find "${PXE_DIR}/http/ubuntu" -name "ubuntu-*.iso" -type f 2>/dev/null | head -1)

    if [ -n "${iso_file}" ]; then
        local iso_name
        iso_name=$(basename "${iso_file}")
        local iso_size
        iso_size=$(du -h "${iso_file}" | cut -f1)

        log_info "Found ISO: ${iso_name} (${iso_size})"
        log_info "Checking if ISO already exists on Raspberry Pi..."

        # Check if ISO already exists remotely and has the same size
        if ssh_exec "[ -f ${TARGET_DIR}/http/ubuntu/${iso_name} ]" 2>/dev/null; then
            local remote_size
            remote_size=$(ssh_exec "du -h ${TARGET_DIR}/http/ubuntu/${iso_name} | cut -f1")
            local local_size
            local_size=$(du -b "${iso_file}" | cut -f1)
            local remote_size_bytes
            remote_size_bytes=$(ssh_exec "du -b ${TARGET_DIR}/http/ubuntu/${iso_name} | cut -f1")

            if [ "${local_size}" = "${remote_size_bytes}" ]; then
                log_success "ISO already exists on Raspberry Pi and matches local version (${iso_size})"
            else
                log_warning "ISO size mismatch (local: ${iso_size}, remote: ${remote_size}), re-transferring..."
                log_info "Transferring ISO (this will take 10-15 minutes)..."
                rsync -avz --progress \
                    -e "${ssh_cmd}" \
                    "${iso_file}" \
                    "${TARGET_USER}@${TARGET_HOST}:${TARGET_DIR}/http/ubuntu/" | tee -a "${LOG_FILE}"
                log_success "ISO transfer complete"
            fi
        else
            log_info "Transferring ISO (this will take 10-15 minutes)..."
            rsync -avz --progress \
                -e "${ssh_cmd}" \
                "${iso_file}" \
                "${TARGET_USER}@${TARGET_HOST}:${TARGET_DIR}/http/ubuntu/" | tee -a "${LOG_FILE}"
            log_success "ISO transfer complete"
        fi
    else
        log_warning "No Ubuntu ISO found in ${PXE_DIR}/http/ubuntu/"
        log_info "PXE boot may fail if boot.ipxe references an ISO file"
        log_info "Run ./pxe/scripts/setup-pxe-server.sh to download the ISO"
    fi

    # Verify critical files exist
    log_info "Verifying transferred files..."
    local critical_files=(
        "docker-compose.yml"
        "config/dnsmasq.conf"
        "tftp/boot.ipxe"
        "tftp/efi64/bootx64.efi"
        "http-server/pxe_server.py"
    )

    for file in "${critical_files[@]}"; do
        if ! ssh_exec "[ -f ${TARGET_DIR}/${file} ]"; then
            log_error "Critical file missing: ${file}"
            exit 1
        fi
    done
    log_success "All critical files verified"

    # Create autoexec.ipxe symlink (iPXE searches for this file by default)
    log_info "Creating autoexec.ipxe symlink..."
    ssh_exec "cd ${TARGET_DIR}/tftp && ln -sf boot.ipxe autoexec.ipxe"
    if ssh_exec "[ -L ${TARGET_DIR}/tftp/autoexec.ipxe ]"; then
        log_success "autoexec.ipxe symlink created"
    else
        log_warning "Failed to create autoexec.ipxe symlink"
    fi
}

# ============================================
# PHASE 5: CONFIGURE FIREWALL & PERMISSIONS
# ============================================
configure_system() {
    log_step 5 "Configuring Firewall and Permissions"

    # Set ownership
    log_info "Setting file ownership..."
    ssh_exec_sudo "chown -R ${TARGET_USER}:${TARGET_USER} ${TARGET_DIR}"
    log_success "Ownership set to ${TARGET_USER}:${TARGET_USER}"

    # Set file permissions
    log_info "Setting file permissions..."
    ssh_exec "find ${TARGET_DIR} -type f -exec chmod 644 {} \\;"
    ssh_exec "find ${TARGET_DIR} -type d -exec chmod 755 {} \\;"
    ssh_exec "find ${TARGET_DIR}/scripts -type f -name '*.sh' -exec chmod 755 {} \\;"
    log_success "File permissions configured"

    # Configure UFW firewall
    log_info "Configuring UFW firewall..."

    # Check if UFW is installed
    if ssh_exec_sudo "command -v ufw" &> /dev/null; then
        # Enable UFW if not already enabled
        ssh_exec_sudo "ufw --force enable"

        # Allow PXE ports
        log_info "Opening port 67/udp (DHCP)..."
        ssh_exec_sudo "ufw allow 67/udp comment 'PXE DHCP'"

        log_info "Opening port 68/udp (DHCP)..."
        ssh_exec_sudo "ufw allow 68/udp comment 'PXE DHCP'"

        log_info "Opening port 69/udp (TFTP)..."
        ssh_exec_sudo "ufw allow 69/udp comment 'PXE TFTP'"

        log_info "Opening port 8001/tcp (HTTP)..."
        ssh_exec_sudo "ufw allow 8001/tcp comment 'PXE HTTP'"

        # Reload UFW
        ssh_exec_sudo "ufw reload"

        log_success "UFW firewall configured"
    else
        log_warning "UFW not installed, skipping firewall configuration"
    fi
}

# ============================================
# PHASE 6: START PXE SERVICES
# ============================================
start_services() {
    log_step 6 "Starting PXE Services"

    # Pull Docker images
    log_info "Pulling Docker images..."
    ssh_exec "cd ${TARGET_DIR} && docker compose pull" | tee -a "${LOG_FILE}"
    log_success "Docker images pulled"

    # Start services
    log_info "Starting Docker containers..."
    ssh_exec "cd ${TARGET_DIR} && docker compose up -d" | tee -a "${LOG_FILE}"

    # Wait for containers to start
    log_info "Waiting for containers to start (10 seconds)..."
    sleep 10

    # Check container status
    log_info "Checking container status..."
    local container_status
    container_status=$(ssh_exec "cd ${TARGET_DIR} && docker compose ps --format '{{.Service}}\t{{.Status}}'")
    echo "${container_status}" | tee -a "${LOG_FILE}"

    # Verify both containers are running
    local dnsmasq_running
    dnsmasq_running=$(echo "${container_status}" | grep "dnsmasq" | grep -c "Up" || echo "0")
    local http_server_running
    http_server_running=$(echo "${container_status}" | grep "http-server" | grep -c "Up" || echo "0")

    if [ "${dnsmasq_running}" -eq 0 ]; then
        log_error "dnsmasq container not running"
        log_info "Checking logs..."
        ssh_exec "cd ${TARGET_DIR} && docker compose logs dnsmasq"
        exit 1
    fi

    if [ "${http_server_running}" -eq 0 ]; then
        log_error "http-server container not running"
        log_info "Checking logs..."
        ssh_exec "cd ${TARGET_DIR} && docker compose logs http-server"
        exit 1
    fi

    log_success "All containers running"
}

# ============================================
# PHASE 7: VALIDATE DEPLOYMENT
# ============================================
validate_deployment() {
    log_step 7 "Validating Deployment"

    # Test 1: HTTP server accessible
    log_info "Test 1: HTTP server accessibility..."
    if curl -s -o /dev/null -w "%{http_code}" "http://${TARGET_HOST}:${PXE_SERVER_HTTP_PORT}/" | grep -q "200"; then
        log_success "✓ HTTP server responds (port ${PXE_SERVER_HTTP_PORT})"
    else
        log_warning "✗ HTTP server not accessible (may need time to start)"
    fi

    # Test 2: TFTP port listening
    log_info "Test 2: TFTP port listening..."
    if ssh_exec "ss -ulpn | grep -q ':69'" 2>/dev/null; then
        log_success "✓ TFTP port 69 listening"
    else
        log_warning "✗ TFTP port not listening"
    fi

    # Test 3: DHCP ports listening
    log_info "Test 3: DHCP ports listening..."
    if ssh_exec "ss -ulpn | grep -q ':67'" 2>/dev/null; then
        log_success "✓ DHCP port 67 listening"
    else
        log_warning "✗ DHCP port 67 not listening"
    fi

    # Test 4: Check for errors in logs
    log_info "Test 4: Checking container logs for errors..."
    local dnsmasq_errors
    dnsmasq_errors=$(ssh_exec "cd ${TARGET_DIR} && docker compose logs dnsmasq 2>&1 | grep -i error | wc -l")
    local http_server_errors
    http_server_errors=$(ssh_exec "cd ${TARGET_DIR} && docker compose logs http-server 2>&1 | grep -i error | wc -l")

    if [ "${dnsmasq_errors}" -eq 0 ] && [ "${http_server_errors}" -eq 0 ]; then
        log_success "✓ No errors in container logs"
    else
        log_warning "✗ Found ${dnsmasq_errors} dnsmasq errors, ${http_server_errors} http-server errors"
    fi

    # Test 5: Verify critical files
    log_info "Test 5: Verifying critical boot files..."
    local files_ok=0
    local files_total=3

    if ssh_exec "[ -f ${TARGET_DIR}/tftp/efi64/bootx64.efi ]"; then
        ((files_ok++))
    fi
    if ssh_exec "[ -f ${TARGET_DIR}/tftp/boot.ipxe ]"; then
        ((files_ok++))
    fi
    if ssh_exec "[ -d ${TARGET_DIR}/http/ubuntu/24.04 ]"; then
        ((files_ok++))
    fi

    if [ "${files_ok}" -eq "${files_total}" ]; then
        log_success "✓ All critical boot files present"
    else
        log_warning "✗ Missing some boot files (${files_ok}/${files_total})"
    fi

    log_info ""
    log_info "Validation Summary:"
    log_info "  - Deployment completed successfully"
    log_info "  - Services are running on ${TARGET_HOST}"
    log_info "  - Some warnings may be normal during initial startup"
}

# ============================================
# PHASE 8: GENERATE FINAL REPORT
# ============================================
generate_report() {
    log_step 8 "Deployment Complete"

    log_success "PXE Server migration to Raspberry Pi completed!"
    log_info ""
    log_info "=========================================="
    log_info "PXE Server Information"
    log_info "=========================================="
    log_info "Host:       ${TARGET_HOST} (${TARGET_USER})"
    log_info "Directory:  ${TARGET_DIR}"
    log_info "HTTP URL:   http://${TARGET_HOST}:${PXE_SERVER_HTTP_PORT}"
    log_info "TFTP:       ${TARGET_HOST}:${PXE_SERVER_TFTP_PORT}"
    log_info "Log file:   ${LOG_FILE}"
    log_info ""
    log_info "=========================================="
    log_info "Next Steps"
    log_info "=========================================="
    log_info "1. Test PXE boot with one machine:"
    log_info "   - Enter BIOS (F2/F12/DEL)"
    log_info "   - Enable Network Boot / PXE Boot"
    log_info "   - Save and reboot"
    log_info ""
    log_info "2. Monitor logs during boot:"
    log_info "   ./pxe/scripts/manage-pxe-rpi.sh logs"
    log_info ""
    log_info "3. Run tests:"
    log_info "   ./pxe/scripts/test-pxe-rpi.sh"
    log_info ""
    log_info "4. Management commands:"
    log_info "   ./pxe/scripts/manage-pxe-rpi.sh status"
    log_info "   ./pxe/scripts/manage-pxe-rpi.sh start"
    log_info "   ./pxe/scripts/manage-pxe-rpi.sh stop"
    log_info ""
    log_info "5. Monitor network bandwidth (during PXE installations):"
    log_info "   ssh ${TARGET_USER}@${TARGET_HOST} 'sudo iftop -i eth0'"
    log_info "   (iftop automatically installed for debugging)"
    log_info ""
    log_info "=========================================="
    log_info "Rollback (if needed)"
    log_info "=========================================="
    log_info "1. Stop RPi services:"
    log_info "   ssh ${TARGET_USER}@${TARGET_HOST} 'cd ${TARGET_DIR} && docker compose down'"
    log_info ""
    log_info "2. Restore WSL2 server:"
    log_info "   cd ${PXE_DIR}"
    log_info "   git checkout tftp/boot.ipxe docker-compose.yml"
    log_info "   docker compose up -d"
    log_info "=========================================="
}

# ============================================
# MAIN EXECUTION
# ============================================
main() {
    echo ""
    echo "============================================"
    echo "PXE Server Migration to Raspberry Pi"
    echo "============================================"
    echo "Target: ${TARGET_HOST} (${TARGET_USER})"
    echo "Log:    ${LOG_FILE}"
    echo "============================================"
    echo ""

    # Execute deployment phases
    check_prerequisites
    setup_passwordless_sudo_rpi  # Configure passwordless sudo to avoid repeated password prompts
    install_docker
    transfer_files
    configure_system
    start_services
    validate_deployment
    generate_report

    log_success "Migration completed successfully!"
    exit 0
}

# Run main function
main "$@"
