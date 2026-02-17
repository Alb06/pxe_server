# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

PXE Server for automated Ubuntu 24.04 installation on x86 mini-PCs in a homelab environment. The server runs on a Raspberry Pi 3B and provides network boot services via Docker containers.

**Target machines:** 3 x86 mini-PCs (node-01, node-02, node-03) at 10.0.0.202-204
**PXE Server:** Raspberry Pi 3B at 10.0.0.201

## Architecture

```
pxe_server/
├── inventory.sh              # Network topology and host configuration (source this first)
├── scripts/utils/common.sh   # Shared bash functions for all scripts
├── ssh/                      # SSH keys and setup scripts
└── pxe/
    ├── docker-compose.yml    # Docker stack (dnsmasq + Flask HTTP + apt-cacher-ng)
    ├── config/dnsmasq.conf   # Proxy DHCP + TFTP configuration
    ├── http-server/
    │   ├── pxe_server.py     # Flask REST API for boot control
    │   └── templates/        # Jinja2 boot script templates
    ├── data/                 # Runtime data (MAC lists, install status)
    ├── tftp/                 # TFTP boot files (iPXE, PXELINUX)
    ├── http/ubuntu/          # Ubuntu kernel, initrd, autoinstall configs
    └── scripts/              # Deployment and management scripts
```

### Boot Flow

1. Machine PXE boots → dnsmasq provides TFTP + proxy DHCP
2. iPXE loads `tftp/boot.ipxe` → chains to Flask HTTP server
3. Flask (`pxe_server.py`) checks MAC against `data/allowed-macs.json`
4. If authorized: serves dynamic boot script from Jinja2 template
5. Ubuntu installer boots with host-specific autoinstall config
6. Post-install callback marks MAC as installed (prevents reinstall loops)

### Key Components

- **dnsmasq**: Proxy DHCP (works alongside existing router DHCP) + TFTP server
- **pxe_server.py**: Flask REST API managing installation authorization per MAC address
- **autoinstall configs**: Per-host Ubuntu cloud-init in `pxe/http/ubuntu/autoinstall/{hostname}/user-data`

## Common Commands

### PXE Server Management (run from WSL)

```bash
# Source inventory first (required for all scripts)
source inventory.sh

# Deploy PXE server to Raspberry Pi (one-time setup)
./pxe/scripts/deploy-pxe-to-rpi.sh

# Start/stop/status
./pxe/scripts/manage-pxe-rpi.sh start
./pxe/scripts/manage-pxe-rpi.sh stop
./pxe/scripts/manage-pxe-rpi.sh status
./pxe/scripts/manage-pxe-rpi.sh logs

# Sync local changes to Raspberry Pi
./pxe/scripts/manage-pxe-rpi.sh sync

# Installation control
./pxe/scripts/manage-pxe-rpi.sh list-macs
./pxe/scripts/manage-pxe-rpi.sh allow-reinstall <MAC>
./pxe/scripts/manage-pxe-rpi.sh check-mac <MAC>
```

### Setup Scripts

```bash
# Collect MAC addresses from running hosts
./pxe/scripts/get-mac-addresses.sh

# Download Ubuntu ISO and extract boot files
./pxe/scripts/setup-pxe-server.sh

# Regenerate autoinstall configs
./pxe/scripts/generate-autoinstall.sh --password-hash "$HASH"

# Verify hosts after installation
./pxe/scripts/verify-hosts-ready.sh
```

### HTTP API (Flask server on port 8001)

```bash
# Health check
curl http://10.0.0.201:8001/health

# List all MACs and status
curl http://10.0.0.201:8001/list-macs

# Check specific MAC status
curl http://10.0.0.201:8001/status/<mac>

# Allow reinstallation
curl -X POST http://10.0.0.201:8001/allow-reinstall/<mac>
```

## Script Conventions

- All scripts source `inventory.sh` for host configuration
- Use `scripts/utils/common.sh` for logging (`log_info`, `log_error`, `log_success`)
- SSH helper functions: `ssh_exec`, `ssh_copy`, `test_ssh`
- Environment variables for hosts: `$BEELINK_IP`, `$NIPOGI_IP`, `$ACE_IP`, `$RPI_IP`
- SSH key path: `$SSH_KEY_PATH` (auto-detected for WSL vs native Linux)

## Configuration Files

- **Host IPs/MACs**: `pxe/data/allowed-macs.json`
- **Install status**: `pxe/data/install-status.json` (runtime, tracks completed installs)
- **Autoinstall**: `pxe/http/ubuntu/autoinstall/{hostname}/user-data` (cloud-config YAML)
- **Network config**: `inventory.sh` exports all IPs, ports, and service mappings
