#!/bin/bash
# ============================================
# Common Functions for Homelab Scripts
# ============================================
# This file contains shared functions used across all scripts
# Source this file at the beginning of other scripts:
# source "$(dirname "$0")/../utils/common.sh"
# ============================================

set -e  # Exit on error
set -u  # Exit on undefined variable

# ============================================
# COLORS & FORMATTING
# ============================================
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[1;33m'
export BLUE='\033[0;34m'
export MAGENTA='\033[0;35m'
export CYAN='\033[0;36m'
export WHITE='\033[1;37m'
export NC='\033[0m' # No Color

# ============================================
# LOGGING FUNCTIONS
# ============================================

# Log directory
export LOG_DIR="${PROJECT_ROOT:-$(pwd)}/logs"
mkdir -p "${LOG_DIR}"

# Current log file
export LOG_FILE
LOG_FILE="${LOG_DIR}/deploy-$(date +%Y%m%d-%H%M%S).log"

# Initialize log file
init_logging() {
    echo "========================================" > "${LOG_FILE}"
    echo "Homelab Deployment Log" >> "${LOG_FILE}"
    echo "Started: $(date)" >> "${LOG_FILE}"
    echo "========================================" >> "${LOG_FILE}"
    echo "" >> "${LOG_FILE}"
}

# Log to both console and file
log() {
    local level=$1
    shift
    local message="$*"
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')

    # Log to file (always)
    echo "[${timestamp}] [${level}] ${message}" >> "${LOG_FILE}"

    # Log to console (with colors)
    case "${level}" in
        INFO)
            echo -e "${BLUE}[INFO]${NC} ${message}"
            ;;
        SUCCESS)
            echo -e "${GREEN}[SUCCESS]${NC} ${message}"
            ;;
        WARNING)
            echo -e "${YELLOW}[WARNING]${NC} ${message}"
            ;;
        ERROR)
            echo -e "${RED}[ERROR]${NC} ${message}"
            ;;
        DEBUG)
            if [ "${DEBUG:-false}" = "true" ]; then
                echo -e "${MAGENTA}[DEBUG]${NC} ${message}"
            fi
            ;;
        *)
            echo "${message}"
            ;;
    esac
}

log_info() {
    log INFO "$@"
}

log_success() {
    log SUCCESS "$@"
}

log_warning() {
    log WARNING "$@"
}

log_error() {
    log ERROR "$@"
}

log_debug() {
    log DEBUG "$@"
}

# Section and step logging (aliases for print functions)
log_section() {
    print_section "$@"
}

log_step() {
    print_step "$@"
}

# ============================================
# BANNER & UI FUNCTIONS
# ============================================

print_banner() {
    local title="$1"
    echo ""
    echo "=========================================="
    echo "${title}"
    echo "=========================================="
    echo ""
}

print_section() {
    local section="$1"
    echo ""
    echo "===================="
    echo "${section}"
    echo "===================="
}

print_step() {
    local step="$1"
    echo -e "${CYAN}▶${NC} ${step}"
}

# ============================================
# SSH HELPER FUNCTIONS
# ============================================

# Execute command on remote host
ssh_exec() {
    local host=$1
    local user=$2
    shift 2
    local command="$*"

    log_debug "Executing on ${user}@${host}: ${command}"

    if [ -f "${SSH_KEY_PATH}" ]; then
        # Use SSH key
        ssh -i "${SSH_KEY_PATH}" \
            -o StrictHostKeyChecking=no \
            -o UserKnownHostsFile=/dev/null \
            -o LogLevel=ERROR \
            "${user}@${host}" \
            "${command}"
    else
        # Fallback to password (if sshpass available)
        if command -v sshpass &> /dev/null; then
            sshpass -p "${HOMELAB_SSH_PASSWORD}" \
                ssh -o StrictHostKeyChecking=no \
                    -o UserKnownHostsFile=/dev/null \
                    -o LogLevel=ERROR \
                    "${user}@${host}" \
                    "${command}"
        else
            log_error "SSH key not found and sshpass not available"
            return 1
        fi
    fi
}

# Copy file/directory to remote host
ssh_copy() {
    local source=$1
    local host=$2
    local user=$3
    local destination=$4

    log_debug "Copying ${source} to ${user}@${host}:${destination}"

    # Check if rsync is available
    if command -v rsync &> /dev/null; then
        # Use rsync if available
        if [ -f "${SSH_KEY_PATH}" ]; then
            rsync -avz --progress \
                -e "ssh -i ${SSH_KEY_PATH} -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR" \
                "${source}" \
                "${user}@${host}:${destination}"
        else
            if command -v sshpass &> /dev/null; then
                sshpass -p "${HOMELAB_SSH_PASSWORD}" \
                    rsync -avz --progress \
                    -e "ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR" \
                    "${source}" \
                    "${user}@${host}:${destination}"
            else
                log_error "SSH key not found and sshpass not available"
                return 1
            fi
        fi
    else
        # Fallback to scp if rsync is not available
        log_debug "rsync not available, using scp instead"
        if [ -f "${SSH_KEY_PATH}" ]; then
            scp -i "${SSH_KEY_PATH}" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
                "${source}" \
                "${user}@${host}:${destination}"
        else
            if command -v sshpass &> /dev/null; then
                sshpass -p "${HOMELAB_SSH_PASSWORD}" \
                    scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
                    "${source}" \
                    "${user}@${host}:${destination}"
            else
                log_error "SSH key not found and sshpass not available"
                return 1
            fi
        fi
    fi
}

# Test SSH connection
test_ssh() {
    local host=$1
    local user=$2

    if ssh_exec "${host}" "${user}" "echo 'OK'" &>/dev/null; then
        return 0
    else
        return 1
    fi
}

# ============================================
# SERVICE HELPER FUNCTIONS
# ============================================

# Wait for service to be healthy
wait_for_service() {
    local host=$1
    local user=$2
    local service_name=$3
    local max_wait=${4:-300}  # Default 5 minutes

    log_info "Waiting for ${service_name} to be healthy (max ${max_wait}s)..."

    local elapsed=0
    local interval=10

    while [ ${elapsed} -lt ${max_wait} ]; do
        if ssh_exec "${host}" "${user}" "cd ${REMOTE_DOCKER_DIR}/${service_name} && docker compose ps | grep -q healthy" &>/dev/null; then
            log_success "${service_name} is healthy"
            return 0
        fi

        echo -n "."
        sleep ${interval}
        elapsed=$((elapsed + interval))
    done

    echo ""
    log_warning "${service_name} did not become healthy within ${max_wait}s"
    return 1
}

# Check if service is running
is_service_running() {
    local host=$1
    local user=$2
    local service_name=$3

    ssh_exec "${host}" "${user}" "cd ${REMOTE_DOCKER_DIR}/${service_name} && docker compose ps | grep -q Up" &>/dev/null
}

# ============================================
# VALIDATION FUNCTIONS
# ============================================

# Check if command exists
command_exists() {
    command -v "$1" &> /dev/null
}

# Validate IP address
validate_ip() {
    local ip=$1
    if [[ $ip =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]]; then
        return 0
    else
        return 1
    fi
}

# Check if host is reachable
is_host_reachable() {
    local host=$1
    # Use nc (netcat) to test if SSH port (22) is open
    # This works on both Windows and Linux without requiring admin rights
    if command -v nc &>/dev/null; then
        timeout 3 nc -z -w 2 "${host}" 22 &>/dev/null
    elif command -v timeout &>/dev/null; then
        # Fallback: try to connect to SSH port using bash built-in
        timeout 3 bash -c "echo > /dev/tcp/${host}/22" 2>/dev/null
    else
        # Last resort: assume reachable (ssh test will fail later if not)
        return 0
    fi
}

# Validate required environment variables
check_env_vars() {
    local required_vars=("$@")
    local missing_vars=()

    for var in "${required_vars[@]}"; do
        if [ -z "${!var:-}" ]; then
            missing_vars+=("${var}")
        fi
    done

    if [ ${#missing_vars[@]} -gt 0 ]; then
        log_error "Missing required environment variables: ${missing_vars[*]}"
        return 1
    fi

    return 0
}

# ============================================
# FILE & DIRECTORY FUNCTIONS
# ============================================

# Create directory if it doesn't exist
ensure_dir() {
    local dir=$1
    if [ ! -d "${dir}" ]; then
        mkdir -p "${dir}"
        log_debug "Created directory: ${dir}"
    fi
}

# Backup file or directory
backup_file() {
    local file=$1
    local backup_suffix
    backup_suffix=$(date +%Y%m%d-%H%M%S)

    if [ -e "${file}" ]; then
        cp -r "${file}" "${file}.backup.${backup_suffix}"
        log_info "Backed up ${file} to ${file}.backup.${backup_suffix}"
    fi
}

# ============================================
# PROGRESS & SPINNER
# ============================================

# Show spinner while command runs
with_spinner() {
    local message=$1
    shift
    local command="$*"

    local spinstr='|/-\'
    echo -n "${message} "

    # Run command in background
    $command &>/dev/null &
    local pid=$!

    # Show spinner while command runs
    while kill -0 $pid 2>/dev/null; do
        local temp=${spinstr#?}
        printf "[%c]" "$spinstr"
        local spinstr=$temp${spinstr%"$temp"}
        sleep 0.1
        printf "\b\b\b"
    done

    # Check exit status
    wait $pid
    local status=$?

    if [ $status -eq 0 ]; then
        echo -e "${GREEN}✓${NC}"
        return 0
    else
        echo -e "${RED}✗${NC}"
        return 1
    fi
}

# ============================================
# ERROR HANDLING
# ============================================

# Trap errors and cleanup
error_exit() {
    local line=$1
    local message="${2:-Unknown error}"

    log_error "Error on line ${line}: ${message}"
    log_error "Deployment failed. Check log: ${LOG_FILE}"

    # Run cleanup if function exists
    if type cleanup &>/dev/null; then
        log_info "Running cleanup..."
        cleanup
    fi

    exit 1
}

# Set error trap
trap 'error_exit ${LINENO}' ERR

# ============================================
# CONFIRMATION PROMPTS
# ============================================

# Ask for confirmation
confirm() {
    local message=$1
    local default=${2:-n}  # Default to 'no'

    if [ "${default}" = "y" ]; then
        local prompt="[Y/n]"
    else
        local prompt="[y/N]"
    fi

    read -p "${message} ${prompt}: " -n 1 -r
    echo

    if [ "${default}" = "y" ]; then
        [[ ! $REPLY =~ ^[Nn]$ ]]
    else
        [[ $REPLY =~ ^[Yy]$ ]]
    fi
}

# ============================================
# SUMMARY & REPORTING
# ============================================

# Generate deployment summary
generate_summary() {
    local summary_file
    summary_file="${LOG_DIR}/summary-$(date +%Y%m%d-%H%M%S).txt"

    {
        echo "=========================================="
        echo "Homelab Deployment Summary"
        echo "=========================================="
        echo ""
        echo "Date: $(date)"
        echo "Log file: ${LOG_FILE}"
        echo ""
        echo "Services Deployed:"
        echo ""

        # List deployed services (populated by deployment scripts)
        if [ -n "${DEPLOYED_SERVICES:-}" ]; then
            echo "${DEPLOYED_SERVICES}"
        else
            echo "  (No services recorded)"
        fi

        echo ""
        echo "Access URLs:"
        echo ""
        echo "  Traefik Dashboard: http://traefik.homelab.loc:8080"
        echo "  GitLab:            http://gitlab.homelab.loc"
        echo "  Nextcloud:         http://nextcloud.homelab.loc"
        echo "  BookStack:         http://docs.homelab.loc"
        echo "  Portainer:         http://portainer.homelab.loc"
        echo "  Uptime Kuma:       http://uptime.homelab.loc"
        echo ""
        echo "=========================================="
    } | tee "${summary_file}"

    log_info "Summary saved to: ${summary_file}"
}

# ============================================
# INITIALIZATION
# ============================================

# Initialize common logging
init_logging

# Export all functions
export -f log log_info log_success log_warning log_error log_debug
export -f print_banner print_section print_step
export -f ssh_exec ssh_copy test_ssh
export -f wait_for_service is_service_running
export -f command_exists validate_ip is_host_reachable check_env_vars
export -f ensure_dir backup_file
export -f with_spinner
export -f error_exit confirm
export -f generate_summary

log_debug "Common functions loaded successfully"
