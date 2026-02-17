#!/bin/bash
# ============================================
# SSH Key Generation and Deployment Script
# ============================================
# This script automates SSH key pair generation and deployment
# to all homelab machines for passwordless authentication.
#
# Location: ssh/setup-keys.sh
# Generated keys: ssh/id_homelab (private), ssh/id_homelab.pub (public)
#
# SECURITY NOTES:
# - Keys are stored in ssh/ directory (gitignored)
# - Uses ED25519 algorithm (modern, secure)
# - Private key permissions set to 600
# - Public key deployed to all machines
# ============================================

set -e  # Exit on error
set -u  # Exit on undefined variable

# ============================================
# CONFIGURATION
# ============================================

# Load inventory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "${SCRIPT_DIR}")"
source "${PROJECT_ROOT}/inventory.sh"

# Load environment variables
if [ ! -f "${PROJECT_ROOT}/.env" ]; then
    echo "❌ Error: .env file not found!"
    echo "   Please copy .env.example to .env and configure it:"
    echo "   cp .env.example .env"
    exit 1
fi
source "${PROJECT_ROOT}/.env"

# Key configuration
SSH_DIR="${SCRIPT_DIR}"
PRIVATE_KEY_SOURCE="${SSH_DIR}/id_homelab"
PUBLIC_KEY_SOURCE="${SSH_DIR}/id_homelab.pub"
KEY_COMMENT="homelab-automation-$(date +%Y%m%d)"

# WSL compatibility: Copy keys to WSL home directory for proper permissions
WSL_SSH_DIR="${HOME}/.ssh"
PRIVATE_KEY="${WSL_SSH_DIR}/id_homelab"
PUBLIC_KEY="${WSL_SSH_DIR}/id_homelab.pub"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# ============================================
# HELPER FUNCTIONS
# ============================================

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# ============================================
# CHECK PREREQUISITES
# ============================================

check_prerequisites() {
    log_info "Checking prerequisites..."

    # Check for ssh-keygen
    if ! command -v ssh-keygen &> /dev/null; then
        log_error "ssh-keygen not found. Please install OpenSSH client."
        exit 1
    fi

    # Check for ssh-copy-id
    if ! command -v ssh-copy-id &> /dev/null; then
        log_error "ssh-copy-id not found. Please install OpenSSH client."
        exit 1
    fi

    # Check for sshpass (for initial password authentication)
    if ! command -v sshpass &> /dev/null; then
        log_warning "sshpass not found. You'll need to enter password manually for each host."
        log_info "To install sshpass:"
        log_info "  Ubuntu/Debian: sudo apt install sshpass"
        log_info "  macOS: brew install hudochenkov/sshpass/sshpass"
        log_info "  Windows: Install via WSL or Git Bash"
        USE_SSHPASS=false
    else
        USE_SSHPASS=true
    fi

    log_success "Prerequisites check completed"
}

# ============================================
# GENERATE SSH KEY PAIR
# ============================================

generate_keys() {
    log_info "Generating SSH key pair..."

    # Create both directories if they don't exist
    mkdir -p "${SSH_DIR}"
    mkdir -p "${WSL_SSH_DIR}"

    # Check if keys already exist in source location
    if [ -f "${PRIVATE_KEY_SOURCE}" ]; then
        log_warning "SSH key already exists: ${PRIVATE_KEY_SOURCE}"
        read -p "Do you want to overwrite it? (y/N): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log_info "Using existing SSH key"
            # Copy to WSL directory with proper permissions
            log_info "Copying keys to WSL home directory for proper permissions..."
            cp "${PRIVATE_KEY_SOURCE}" "${PRIVATE_KEY}"
            cp "${PUBLIC_KEY_SOURCE}" "${PUBLIC_KEY}"
            chmod 600 "${PRIVATE_KEY}"
            chmod 644 "${PUBLIC_KEY}"
            log_success "Keys copied to ${WSL_SSH_DIR} with correct permissions"
            return 0
        fi
        log_warning "Backing up existing key..."
        mv "${PRIVATE_KEY_SOURCE}" "${PRIVATE_KEY_SOURCE}.backup.$(date +%Y%m%d_%H%M%S)"
        [ -f "${PUBLIC_KEY_SOURCE}" ] && mv "${PUBLIC_KEY_SOURCE}" "${PUBLIC_KEY_SOURCE}.backup.$(date +%Y%m%d_%H%M%S)"
    fi

    # Generate ED25519 key pair in source directory
    ssh-keygen -t ed25519 \
        -f "${PRIVATE_KEY_SOURCE}" \
        -C "${KEY_COMMENT}" \
        -N "" \
        -q

    if [ $? -eq 0 ]; then
        log_success "SSH key pair generated successfully"
        log_info "Source private key: ${PRIVATE_KEY_SOURCE}"
        log_info "Source public key:  ${PUBLIC_KEY_SOURCE}"
    else
        log_error "Failed to generate SSH key pair"
        exit 1
    fi

    # Copy to WSL directory with proper permissions
    log_info "Copying keys to WSL home directory for proper permissions..."
    cp "${PRIVATE_KEY_SOURCE}" "${PRIVATE_KEY}"
    cp "${PUBLIC_KEY_SOURCE}" "${PUBLIC_KEY}"
    chmod 600 "${PRIVATE_KEY}"
    chmod 644 "${PUBLIC_KEY}"

    log_success "Keys copied to ${WSL_SSH_DIR} with correct permissions"
    log_info "Working private key: ${PRIVATE_KEY}"
    log_info "Working public key:  ${PUBLIC_KEY}"
}

# ============================================
# DEPLOY PUBLIC KEY TO HOST
# ============================================

deploy_key_to_host() {
    local host_ip=$1
    local host_user=$2
    local host_name=$3

    log_info "Deploying key to ${host_name} (${host_user}@${host_ip})..."

    # Test if key is already deployed
    if ssh -i "${PRIVATE_KEY}" -o BatchMode=yes -o ConnectTimeout=5 "${host_user}@${host_ip}" "exit" 2>/dev/null; then
        log_success "Key already deployed to ${host_name}"
        return 0
    fi

    # Ensure .ssh directory exists on remote host
    log_info "Ensuring .ssh directory exists on ${host_name}..."
    if [ "${USE_SSHPASS}" = true ]; then
        if ! sshpass -p "${HOMELAB_SSH_PASSWORD}" ssh \
            -o StrictHostKeyChecking=no \
            -o UserKnownHostsFile=/dev/null \
            "${host_user}@${host_ip}" \
            "mkdir -p ~/.ssh && chmod 700 ~/.ssh"; then
            log_error "Failed to create .ssh directory on ${host_name}"
            return 1
        fi
    else
        log_info "Please enter password for ${host_user}@${host_ip} to create .ssh directory"
        if ! ssh -o StrictHostKeyChecking=no \
            -o UserKnownHostsFile=/dev/null \
            "${host_user}@${host_ip}" \
            "mkdir -p ~/.ssh && chmod 700 ~/.ssh"; then
            log_error "Failed to create .ssh directory on ${host_name}"
            return 1
        fi
    fi

    # Deploy public key to remote host's authorized_keys
    log_info "Deploying public key to ${host_name}..."
    local public_key_content
    public_key_content=$(cat "${PUBLIC_KEY}")

    if [ "${USE_SSHPASS}" = true ]; then
        # Use sshpass for automatic password entry
        if sshpass -p "${HOMELAB_SSH_PASSWORD}" ssh \
            -o StrictHostKeyChecking=no \
            -o UserKnownHostsFile=/dev/null \
            "${host_user}@${host_ip}" \
            "grep -qF '${public_key_content}' ~/.ssh/authorized_keys 2>/dev/null || echo '${public_key_content}' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys && chmod 700 ~/.ssh"; then
            log_success "Key deployed to ${host_name}"
        else
            log_error "Failed to deploy key to ${host_name}"
            return 1
        fi
    else
        # Manual password entry
        log_info "Please enter password for ${host_user}@${host_ip}"
        if ssh -o StrictHostKeyChecking=no \
            -o UserKnownHostsFile=/dev/null \
            "${host_user}@${host_ip}" \
            "grep -qF '${public_key_content}' ~/.ssh/authorized_keys 2>/dev/null || echo '${public_key_content}' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys && chmod 700 ~/.ssh"; then
            log_success "Key deployed to ${host_name}"
        else
            log_error "Failed to deploy key to ${host_name}"
            return 1
        fi
    fi

    # Verify key-based authentication works
    log_info "Verifying SSH key authentication for ${host_name}..."
    if ssh -i "${PRIVATE_KEY}" \
        -o BatchMode=yes \
        -o ConnectTimeout=5 \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        "${host_user}@${host_ip}" "exit" 2>&1; then
        log_success "SSH key authentication verified for ${host_name}"
    else
        log_error "SSH key authentication failed for ${host_name}"
        log_warning "Trying to debug the issue..."
        log_info "Private key path: ${PRIVATE_KEY}"
        log_info "Private key permissions: $(ls -l "${PRIVATE_KEY}" 2>&1 || echo 'File not found')"
        return 1
    fi
}

# ============================================
# DEPLOY TO ALL HOSTS
# ============================================

deploy_to_all_hosts() {
    log_info "Deploying SSH key to all homelab hosts..."
    echo ""

    local failed_hosts=()

    for i in "${!ALL_HOSTS[@]}"; do
        local host_ip="${ALL_HOSTS[$i]}"
        local host_user="${ALL_USERS[$i]}"
        local host_name="${ALL_HOSTNAMES[$i]}"

        echo "=========================================="
        deploy_key_to_host "${host_ip}" "${host_user}" "${host_name}"
        if [ $? -ne 0 ]; then
            failed_hosts+=("${host_name}")
        fi
        echo ""
    done

    echo "=========================================="

    # Report results
    if [ ${#failed_hosts[@]} -eq 0 ]; then
        log_success "SSH keys deployed to all hosts successfully!"
    else
        log_error "Failed to deploy keys to: ${failed_hosts[*]}"
        exit 1
    fi
}

# ============================================
# TEST SSH CONNECTIONS
# ============================================

test_connections() {
    log_info "Testing SSH connections to all hosts..."
    echo ""

    local failed_tests=()

    for i in "${!ALL_HOSTS[@]}"; do
        local host_ip="${ALL_HOSTS[$i]}"
        local host_user="${ALL_USERS[$i]}"
        local host_name="${ALL_HOSTNAMES[$i]}"

        echo -n "Testing ${host_name} (${host_ip})... "

        if ssh -i "${PRIVATE_KEY}" \
            -o BatchMode=yes \
            -o ConnectTimeout=5 \
            -o StrictHostKeyChecking=no \
            -o UserKnownHostsFile=/dev/null \
            "${host_user}@${host_ip}" \
            "echo 'OK'" &>/dev/null; then
            log_success "✓"
        else
            log_error "✗"
            failed_tests+=("${host_name}")
        fi
    done

    echo ""
    echo "=========================================="

    if [ ${#failed_tests[@]} -eq 0 ]; then
        log_success "All SSH connections successful!"
    else
        log_error "Failed connections: ${failed_tests[*]}"
        exit 1
    fi
}

# ============================================
# PRINT USAGE INSTRUCTIONS
# ============================================

print_usage_instructions() {
    echo ""
    echo "=========================================="
    echo "SSH Key Setup Complete!"
    echo "=========================================="
    echo ""
    echo "✓ Source private key: ${PRIVATE_KEY_SOURCE}"
    echo "✓ Source public key:  ${PUBLIC_KEY_SOURCE}"
    echo "✓ Working private key: ${PRIVATE_KEY}"
    echo "✓ Working public key:  ${PUBLIC_KEY}"
    echo ""
    echo "Usage examples:"
    echo ""
    echo "  # Connect to Node-01"
    echo "  ssh -i ${PRIVATE_KEY} ${BEELINK_USER}@${BEELINK_IP}"
    echo ""
    echo "  # Connect to Node-02"
    echo "  ssh -i ${PRIVATE_KEY} ${NIPOGI_USER}@${NIPOGI_IP}"
    echo ""
    echo "  # Connect to Node-03"
    echo "  ssh -i ${PRIVATE_KEY} ${ACE_USER}@${ACE_IP}"
    echo ""
    echo "  # Connect to Raspberry Pi"
    echo "  ssh -i ${PRIVATE_KEY} ${RPI_USER}@${RPI_IP}"
    echo ""
    echo "IMPORTANT NOTES:"
    echo ""
    echo "  1. Source keys stored in: ssh/ (gitignored)"
    echo "  2. Working keys stored in: ~/.ssh/ (with proper WSL permissions)"
    echo "  3. The working keys are used by SSH for authentication"
    echo "  4. Keep the private keys secure and never share them"
    echo "  5. Backup the source keys to a secure location"
    echo "  6. See docs/SSH_SETUP.md for detailed documentation"
    echo ""
    echo "Next steps:"
    echo ""
    echo "  1. Run deployment: ./deploy.sh --full"
    echo "  2. Check SSH documentation: cat docs/SSH_SETUP.md"
    echo ""
    echo "=========================================="
}

# ============================================
# MAIN EXECUTION
# ============================================

main() {
    echo "=========================================="
    echo "Homelab SSH Key Setup"
    echo "=========================================="
    echo ""

    check_prerequisites
    echo ""

    generate_keys
    echo ""

    deploy_to_all_hosts
    echo ""

    test_connections
    echo ""

    print_usage_instructions
}

# Run main function
main "$@"
