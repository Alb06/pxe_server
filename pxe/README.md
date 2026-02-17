# PXE Automated OS Reinstallation System

This directory contains a complete PXE (Preboot Execution Environment) boot system for automated OS reinstallation of homelab machines.

## Overview

The PXE system enables **fully automated** OS installation for:

- **3 x86 mini PCs** (Node-01, Node-02, Node-03) → Ubuntu 24.04 Server via PXE

**PXE Server:** Raspberry Pi 3B (10.0.0.201) - manually prepared, serves as orchestrator

**Time savings:** 60 min (manual) → 15 min (automated) = **75% faster** (for x86 machines)

## Architecture

**PXE Server Location:** Raspberry Pi 3B (10.0.0.201)
**Deployment:** Docker containers (ARM64-compatible images)
**Network:** Host mode, Ethernet-only (eth0)

### Components

1. **Docker Stack** (`docker-compose.yml`):
   - `dnsmasq`: Proxy DHCP + TFTP server (4km3/dnsmasq:latest - ARM multi-arch)
   - `http-server`: Python Flask server (python:3.11-alpine) with dynamic boot script generation and installation control

2. **Boot Files** (`tftp/`):
   - `boot.ipxe`: Redirector that chains to dynamic server
   - `efi64/bootx64.efi`: iPXE bootloader for UEFI systems
   - `pxelinux.0`: PXELINUX bootloader for legacy BIOS

3. **HTTP Server** (`http-server/`):
   - `pxe_server.py`: Flask application with REST API for installation control
   - `templates/boot.ipxe.template`: Dynamic boot script template (Jinja2)
   - **Features:**
     - Dynamic boot script generation based on MAC address
     - Installation status tracking (prevents infinite reinstallation loops)
     - REST API for managing installations remotely

4. **HTTP Content** (`http/`):
   - `ubuntu/24.04/`: Ubuntu kernel and initrd
   - `ubuntu/autoinstall/`: Host-specific autoinstall configs (node-01, node-02, node-03)
   - `raspios/cloud-init/`: Cloud-init files for manual Raspberry Pi setup (one-time, not part of PXE workflow)

5. **Data Persistence** (`data/`):
   - `allowed-macs.json`: Authorized MAC addresses with hostname/IP mapping
   - `install-status.json`: Installation status tracking per MAC address

6. **Scripts** (`scripts/`):
   - `setup-pxe-server.sh`: Initial PXE server setup (local)
   - `deploy-pxe-to-rpi.sh`: Deploy PXE server to Raspberry Pi
   - `manage-pxe-rpi.sh`: Remote server management (start/stop/status/logs/installation control)
   - `test-pxe-rpi.sh`: Automated health tests
   - `get-mac-addresses.sh`: Retrieve MAC addresses from hosts
   - `verify-hosts-ready.sh`: Post-install validation

### Network Optimization

**APT Package Caching:**
- apt-cacher-ng runs on port 3142 (Raspberry Pi)
- Caches all APT packages downloaded during installation
- First installation downloads ~500MB of packages
- Subsequent installations use cache (near-instant package installation)
- Cache statistics: http://10.0.0.201:3142/acng-report.html

**ISO Download Optimization:**
- `cloud-config-url=/dev/null` kernel parameter prevents redundant ISO downloads
- Without optimization: ISO downloaded 3 times (~9GB per machine)
- With optimization: ISO downloaded once (~3GB per machine)
- Savings: ~70% network transfer reduction per installation

**Expected Network Transfer:**
- First installation: ~3.5GB (ISO + packages)
- Subsequent installations: ~3.1GB (ISO only, packages cached)
- Total for 3 machines: ~10GB (vs ~27GB without optimization)

## Quick Start

### Phase 0: One-Time Setup

```bash
cd /path/to/pxe_server

# Step 1: Collect MAC addresses from current hosts
./pxe/scripts/get-mac-addresses.sh

# Step 2: Setup PXE server locally (downloads images, generates configs)
./pxe/scripts/setup-pxe-server.sh

# Step 3: IMPORTANT - Update passwords in autoinstall files BEFORE deployment
# Generate hash: mkpasswd --method=SHA-512 'YourPassword'
# Edit: pxe/http/ubuntu/autoinstall/*/user-data

# Step 4: Deploy PXE server to Raspberry Pi (installs Docker, transfers files)
./pxe/scripts/deploy-pxe-to-rpi.sh
```

**Notes:**

- Step 1 requires hosts to be online and SSH-accessible
- Step 3 is CRITICAL for security - default password is insecure (testing only)
- Step 4 requires Raspberry Pi to be manually prepared with cloud-init (see `pxe/http/raspios/README-rpi.md`)

### Phase 1: OS Reinstallation (Each Test Cycle)

```bash
# Step 1: Start PXE server on Raspberry Pi
./pxe/scripts/manage-pxe-rpi.sh start

# Step 2 (Optional): Check installation status and authorize reinstallation
./pxe/scripts/manage-pxe-rpi.sh list-macs                          # View all MACs and their status
./pxe/scripts/manage-pxe-rpi.sh allow-reinstall aa:bb:cc:dd:ee:01  # Authorize specific MAC if needed

# Step 3: Boot x86 machines via PXE (all 3 in parallel)
# - Power off machines (node-01, node-02, node-03)
# - Enter BIOS (F2, F12, or DEL during boot)
# - Select "Network Boot" or "PXE Boot"
# - Machines install Ubuntu 24.04 automatically (~15 min)
# - Installation automatically notifies server when complete (prevents reinstall loops)

# Step 4: Verify installation
./pxe/scripts/verify-hosts-ready.sh

# Step 5: Stop PXE server
./pxe/scripts/manage-pxe-rpi.sh stop
```

**Installation Control Features:**

The PXE server tracks installation status per MAC address to prevent infinite reinstallation loops:

- **First boot**: Installation proceeds automatically
- **Subsequent boots**: Machine boots from local disk (installation already complete)
- **Manual override**: Use `allow-reinstall` to authorize reinstallation for a specific MAC

**Note:** Raspberry Pi is NOT reinstalled during this process. It serves as the PXE server.
For Raspberry Pi initial setup, see [`pxe/http/raspios/README-rpi.md`](http/raspios/README-rpi.md) (one-time manual process).

### Phase 2: Standard Deployment

```bash
# Continue with existing workflow
./setup-local.sh
./deploy.sh --full
./scripts/install/07-deploy-k3s.sh
./scripts/install/08-deploy-wireguard.sh
```

**Total time:** ~45 min (vs 2-3h manual)

## Detailed Setup Instructions

### Prerequisites

1. **wget** installed (`sudo apt-get install wget`)
2. **7z** installed for ISO extraction (`sudo apt-get install p7zip-full`)
3. **Network access** to all homelab hosts (for MAC address collection)
4. **Raspberry Pi 3B** with Raspberry Pi OS installed and SSH enabled

### Initial Configuration

#### 1. Collect MAC Addresses

**Before reinstalling**, run this script while hosts are still online:

```bash
./pxe/scripts/get-mac-addresses.sh
```

**Output:** Creates `pxe/config/hosts.map` with MAC addresses:

```text
aa:bb:cc:dd:ee:01 node-01 10.0.0.202
aa:bb:cc:dd:ee:02 node-02 10.0.0.203
aa:bb:cc:dd:ee:03 node-03 10.0.0.204
```

#### 2. Setup PXE Server

```bash
./pxe/scripts/setup-pxe-server.sh
```

**What it does:**

1. Downloads Ubuntu 24.04 ISO (~2.6 GB, takes 10-15 min)
2. Extracts kernel and initrd from ISO
3. Downloads iPXE bootloader for UEFI
4. Downloads PXELINUX bootloader for legacy BIOS
5. Updates `boot.ipxe` with server IP and MAC addresses
6. Validates all configuration files

**Duration:** 20-30 minutes (mostly download time)

#### 3. Update Passwords (IMPORTANT!)

The default password in autoinstall files is **insecure** (changeme123).

**Generate secure password hash:**

```bash
mkpasswd --method=SHA-512 'YourSecurePassword123'
```

**Update autoinstall files:**
Edit these files and replace the `password:` field:

- `pxe/http/ubuntu/autoinstall/node-01/user-data`
- `pxe/http/ubuntu/autoinstall/node-02/user-data`
- `pxe/http/ubuntu/autoinstall/node-03/user-data`
- `pxe/http/raspios/cloud-init/user-data`

Or regenerate all configs with new password:

```bash
# Generate hash
HASH=$(mkpasswd --method=SHA-512 'YourPassword')

# Regenerate configs
./pxe/scripts/generate-autoinstall.sh --password-hash "$HASH"
```

#### 4. Deploy to Raspberry Pi

**IMPORTANT:** This step deploys the PXE server to the Raspberry Pi. Must be done ONCE before first use.

```bash
./pxe/scripts/deploy-pxe-to-rpi.sh
```

**What it does:**

1. Checks prerequisites (SSH, rsync, disk space, network connectivity)
2. Installs Docker CE on Raspberry Pi (if not already installed)
3. Transfers all PXE files to `/opt/pxe` on Raspberry Pi (~200MB via rsync)
4. Configures firewall (UFW) - opens ports 67/68/69 UDP (DHCP/TFTP) and 8001 TCP (HTTP)
5. Sets file permissions and ownership
6. Pulls Docker images (4km3/dnsmasq + nginx:alpine)
7. Starts PXE services (dnsmasq + nginx)
8. Validates deployment (HTTP server, TFTP port, DHCP ports)

**Duration:** 15-20 minutes (Docker install + file transfer)

**Prerequisites:**

- Raspberry Pi must be manually prepared with cloud-init (see `pxe/http/raspios/README-rpi.md`)
- SSH keys deployed to Raspberry Pi (run `./setup-local.sh` or `./ssh/setup-keys.sh` first)
- Raspberry Pi on network at 10.0.0.201

**Verification:**

After deployment completes, verify services are running:

```bash
# Check status
./pxe/scripts/manage-pxe-rpi.sh status

# Run health tests
./pxe/scripts/test-pxe-rpi.sh

# Test HTTP server
curl http://10.0.0.201:8001/

# View logs
./pxe/scripts/manage-pxe-rpi.sh logs
```

**Troubleshooting:**

If deployment fails with SSH errors, see the detailed troubleshooting guide in the error message, or run:

- `./setup-local.sh` (complete setup including SSH keys)
- `./ssh/setup-keys.sh` (SSH keys only)

### OS Reinstallation Workflow

#### Starting PXE Server

```bash
./pxe/scripts/manage-pxe-rpi.sh start
```

**Verification:**

- Check server status: `./pxe/scripts/manage-pxe-rpi.sh status`
- Run health tests: `./pxe/scripts/test-pxe-rpi.sh`
- HTTP server: `curl http://10.0.0.201:8001/`
- TFTP available on port 69 (dnsmasq)

#### Booting x86 Machines

**For each machine (Node-01, Node-02, Node-03):**

1. **Power off** machine
2. **Enter BIOS** (usually F2, F12, or DEL key during POST)
3. **Enable Network Boot** in BIOS settings:
   - Look for "Network Boot", "PXE Boot", or "Boot from LAN"
   - May be under "Boot Options" or "Advanced" menu
4. **Set boot order:** Network Boot first
5. **Save and exit** BIOS
6. **Power on** machine

**What happens:**

1. Machine sends DHCP request with PXE option
2. Router assigns IP (normal DHCP)
3. dnsmasq (proxy DHCP) provides PXE boot info
4. Machine downloads iPXE bootloader via TFTP
5. iPXE reads `boot.ipxe` (redirector script)
6. iPXE chains to HTTP server: `http://10.0.0.201:8001/boot.ipxe?mac=<MAC>`
7. Python server checks MAC address and installation status
8. Server generates dynamic boot script:
   - **If not installed or reinstall authorized**: Downloads kernel/initrd, boots Ubuntu installer
   - **If already installed**: Exits PXE boot, machine boots from local disk
9. Ubuntu installer boots with autoinstall config (~15 min if installing)
10. At end of installation, machine notifies server via callback
11. Server marks MAC as installed (prevents future reinstallations)
12. Machine reboots to fresh Ubuntu install

**All 3 x86 machines can boot simultaneously!**

**Note:** Raspberry Pi is NOT part of the PXE boot workflow. It must be manually set up ONCE before first use as the PXE server. See: [`pxe/http/raspios/README-rpi.md`](http/raspios/README-rpi.md)

#### Verifying Installation

```bash
./pxe/scripts/verify-hosts-ready.sh
```

**What it checks (PXE target hosts only - node-01, node-02, node-03):**

- SSH connectivity to PXE target hosts
- Correct hostname and IP address
- User account exists (`homelab`)
- `/opt/homelab` directory exists
- OS version and disk space

**Note:** Raspberry Pi (PXE server) is NOT verified by this script.

**Expected output:**

```text
========================================
Verification Summary
========================================
Hosts checked: 3
Hosts ready: 3
Hosts failed: 0

✓ All PXE target hosts are ready for deployment!
```

#### Stopping PXE Server

```bash
./pxe/scripts/manage-pxe-rpi.sh stop
```

**Note:** The server runs on Raspberry Pi which is always on. You can leave it running or stop it when not actively installing.

**Management Commands:**

```bash
# Service Management
./pxe/scripts/manage-pxe-rpi.sh status        # Check status
./pxe/scripts/manage-pxe-rpi.sh logs          # View logs (real-time)
./pxe/scripts/manage-pxe-rpi.sh sync          # Sync local changes to Raspberry Pi
./pxe/scripts/manage-pxe-rpi.sh shell         # SSH to Raspberry Pi

# Installation Control (NEW)
./pxe/scripts/manage-pxe-rpi.sh list-macs                       # List all MACs and installation status
./pxe/scripts/manage-pxe-rpi.sh check-mac aa:bb:cc:dd:ee:01    # Check status for specific MAC
./pxe/scripts/manage-pxe-rpi.sh allow-reinstall aa:bb:cc:dd:ee:01    # Authorize reinstallation
./pxe/scripts/manage-pxe-rpi.sh disallow-reinstall aa:bb:cc:dd:ee:01 # Block reinstallation

# Bandwidth Monitoring
ssh homelab@10.0.0.201 "sudo iftop -i eth0"  # Monitor network bandwidth in real-time
```

## Configuration Files

### Ubuntu Autoinstall (user-data)

Each host has a `user-data` file defining:

- Hostname and IP address
- User account and SSH key
- Network configuration (static IP)
- Keyboard layout (French alt)
- Storage layout (LVM)
- Package installation
- Firewall rules (UFW)
- Post-install commands

**Template:** `pxe/http/ubuntu/autoinstall/node-01/user-data`

### Boot Logic (Dynamic Boot System)

**Static Redirector** (`pxe/tftp/boot.ipxe`):

- Detects machine MAC address
- Chains to dynamic server: `http://10.0.0.201:8001/boot.ipxe?mac=<MAC>`

**Dynamic Generator** (`pxe/http-server/pxe_server.py`):

- Receives MAC address from iPXE
- Checks against authorized MACs (`data/allowed-macs.json`)
- Checks installation status (`data/install-status.json`)
- Generates appropriate boot script using Jinja2 template:
  - **Unknown MAC**: Shows error, exits
  - **Already installed**: Exits PXE boot (boots from local disk)
  - **Installation authorized**: Boots Ubuntu installer with autoinstall config

**Installation Callback**: After installation completes, the autoinstall `user-data` script calls:

```bash
POST http://10.0.0.201:8001/installation-complete
{
  "mac": "aa:bb:cc:dd:ee:01",
  "hostname": "node-01"
}
```

This marks the MAC as installed and prevents future reinstallations.

### Docker Stack (docker-compose.yml)

Defines two services:

- **dnsmasq**: Proxy DHCP + TFTP (port 69, host network mode)
- **http-server**: Python Flask server (port 8001, host network mode)
  - Dynamic boot script generation
  - Installation status tracking
  - REST API for installation control

**File:** `pxe/docker-compose.yml`

## Troubleshooting

### Network Bandwidth Monitoring

**Tool:** `iftop` (automatically installed during deployment)

**Usage:**

Monitor real-time network bandwidth on the PXE server (useful during OS installations):

```bash
# SSH to Raspberry Pi and run iftop
ssh homelab@10.0.0.201 "sudo iftop -i eth0"

# Common options:
# -i eth0     : Monitor eth0 interface (Ethernet)
# -n          : Don't resolve hostnames (faster)
# -P          : Show ports
# -B          : Show bandwidth in bytes instead of bits

# Example: Monitor with ports and no DNS resolution
ssh homelab@10.0.0.201 "sudo iftop -i eth0 -nP"
```

**Interpreting output:**

- **TX**: Upload bandwidth (PXE server → client machines)
- **RX**: Download bandwidth (client machines → PXE server)
- **Top connections**: Shows which IPs are consuming bandwidth
- **Peak**: Maximum bandwidth seen

**Typical bandwidth during PXE installation:**

- Initial boot (TFTP): ~1-2 MB/s for 30 seconds (downloading bootx64.efi + boot.ipxe)
- Kernel/initrd download (HTTP): ~10-15 MB/s for 1-2 minutes (vmlinuz + initrd ~100MB)
- Package installation: ~5-10 MB/s for 5-10 minutes (downloading Ubuntu packages)

**Troubleshooting with iftop:**

- **No traffic during boot**: Machine not requesting PXE (check BIOS settings)
- **Low bandwidth (<1 MB/s)**: Network congestion or hardware issue
- **Traffic stops after 30s**: HTTP server issue (check `docker logs http-server`)

### PXE Boot Not Working

**Symptom:** Machine boots from disk instead of network

**Solutions:**

1. **Check BIOS settings:**
   - Network boot enabled?
   - Boot order correct (network first)?
   - UEFI vs Legacy BIOS mode

2. **Check PXE server:**

   ```bash
   docker ps | grep pxe  # Containers running?
   docker compose logs dnsmasq  # Any DHCP/TFTP requests?
   docker compose logs http-server  # HTTP server logs
   curl http://10.0.0.201:8001/health  # HTTP server OK?
   curl http://10.0.0.201:8001/list-macs  # Check MAC list
   ```

3. **Check network:**
   - Ethernet cable connected?
   - Machine on same network (10.0.0.0/24)?
   - Firewall blocking port 69 or 8000?

### Wrong Hostname or IP After Install

**Symptom:** SSH works but hostname/IP incorrect

**Cause:** Wrong autoinstall config loaded

**Solutions:**

1. **Verify MAC address mapping:**

   ```bash
   cat pxe/config/hosts.map  # Correct MACs?
   cat pxe/tftp/boot.ipxe     # MACs match?
   ```

2. **Re-run setup:**

   ```bash
   ./pxe/scripts/get-mac-addresses.sh  # Collect fresh MACs
   ./pxe/scripts/setup-pxe-server.sh    # Regenerate boot.ipxe
   ```

### Installation Hangs or Fails

**Symptom:** Installation freezes or shows errors

**Solutions:**

1. **Check dnsmasq logs:**

   ```bash
   docker compose logs -f dnsmasq
   ```

2. **Check HTTP server logs:**

   ```bash
   docker compose logs -f http-server
   ```

3. **Verify autoinstall syntax:**

   ```bash
   # Validate YAML syntax
   python3 -c "import yaml; yaml.safe_load(open('pxe/http/ubuntu/autoinstall/node-01/user-data'))"
   ```

4. **Common issues:**
   - Invalid YAML in user-data
   - Network timeout during package installation
   - Disk size too small (need 10GB+)
   - Incorrect interface name in network config

### SSH Connection Failed After Install

**Symptom:** `ssh: connect to host 10.0.0.202 port 22: Connection refused`

**Possible causes:**

1. **Installation not finished** - wait 2-3 more minutes
2. **Machine not rebooted yet** - check screen/LED
3. **Wrong IP address** - check router DHCP leases
4. **SSH key not deployed** - check user-data

**Verification:**

```bash
ping 10.0.0.202  # Machine reachable?
nmap -p22 10.0.0.202  # SSH port open?
```

## File Structure

```text
pxe/
├── docker-compose.yml          # PXE server stack
├── README.md                   # This file
├── config/
│   ├── dnsmasq.conf           # Proxy DHCP + TFTP config
│   └── hosts.map              # MAC → hostname mapping
├── tftp/
│   ├── boot.ipxe              # iPXE redirector script
│   ├── pxelinux.0             # BIOS bootloader
│   ├── ldlinux.c32            # SYSLINUX module
│   └── efi64/
│       └── bootx64.efi        # UEFI bootloader (iPXE)
├── http-server/               # Python Flask HTTP server
│   ├── pxe_server.py          # Flask application with REST API
│   └── templates/
│       └── boot.ipxe.template # Dynamic boot script template (Jinja2)
├── data/                      # Persistent data (gitignored)
│   ├── allowed-macs.json      # Authorized MAC addresses with hostname/IP
│   └── install-status.json    # Installation status tracking per MAC
├── http/
│   ├── ubuntu/
│   │   ├── 24.04/
│   │   │   ├── vmlinuz        # Ubuntu kernel
│   │   │   └── initrd         # Ubuntu initramfs
│   │   ├── ubuntu-*.iso       # Full ISO (gitignored)
│   │   └── autoinstall/
│   │       ├── node-01/
│   │       │   ├── user-data  # With installation-complete callback
│   │       │   └── meta-data
│   │       ├── node-02/
│   │       │   ├── user-data  # With installation-complete callback
│   │       │   └── meta-data
│   │       └── node-03/
│   │           ├── user-data  # With installation-complete callback
│   │           └── meta-data
│   └── raspios/
│       ├── cloud-init/
│       │   ├── user-data
│       │   ├── network-config
│       │   └── meta-data
│       └── README-rpi.md
└── scripts/
    ├── setup-pxe-server.sh         # Initial setup (local)
    ├── deploy-pxe-to-rpi.sh        # Deploy to Raspberry Pi
    ├── manage-pxe-rpi.sh           # Remote server management + installation control
    ├── test-pxe-rpi.sh             # Automated health tests
    ├── get-mac-addresses.sh        # Collect MACs
    ├── update-boot-images.sh       # Update Ubuntu images
    ├── generate-autoinstall.sh     # Regenerate configs
    └── verify-hosts-ready.sh       # Post-install check
```

## Advanced Usage

### Updating Ubuntu Version

To upgrade to a newer Ubuntu release (e.g., 24.04.1 → 24.04.3):

#### Step 1: Update local preparation script

Edit `pxe/scripts/setup-pxe-server.sh` and change:

```bash
UBUNTU_VERSION="24.04.3"  # New version
UBUNTU_ISO_URL="https://releases.ubuntu.com/24.04.3/ubuntu-24.04.3-live-server-amd64.iso"
```

#### Step 2: Clean old files locally

```bash
# Delete old ISO and extracted files to force re-download
rm -f pxe/http/ubuntu/ubuntu-*.iso
rm -f pxe/http/ubuntu/24.04/vmlinuz
rm -f pxe/http/ubuntu/24.04/initrd
```

#### Step 3: Prepare new files locally

```bash
# Downloads new ISO, extracts kernel/initrd
./pxe/scripts/setup-pxe-server.sh
```

#### Step 4: Sync to Raspberry Pi

```bash
# Transfers updated files to Raspberry Pi
./pxe/scripts/manage-pxe-rpi.sh sync
```

#### Step 5: Restart PXE server (optional)

```bash
# Only needed if server is currently running
./pxe/scripts/manage-pxe-rpi.sh restart
```

**Verification:**

Check that new kernel/initrd are present:

```bash
./pxe/scripts/manage-pxe-rpi.sh shell
ls -lh /opt/pxe/http/ubuntu/24.04/
# Should show vmlinuz and initrd with recent timestamps
```

### Custom Autoinstall Configuration

To customize OS installation (packages, partitions, etc.):

1. **Edit template:** `pxe/http/ubuntu/autoinstall/node-01/user-data`

2. **Regenerate for all hosts:**

   ```bash
   ./pxe/scripts/generate-autoinstall.sh
   ```

3. **Test on one machine** (Node-03 recommended - lowest RAM)

4. **Deploy to all** once validated

### Adding a New Host

1. **Collect MAC address:**

   ```bash
   ssh new-host "ip link show | grep ether | awk '{print \$2}'"
   ```

2. **Add to hosts.map:**

   ```bash
   echo "aa:bb:cc:dd:ee:ff newhost 10.0.0.205" >> pxe/config/hosts.map
   ```

3. **Update boot.ipxe:**

   ```ipxe
   :check_newhost
   iseq ${net0/mac} aa:bb:cc:dd:ee:ff && set hostname newhost || goto unknown
   goto install
   ```

4. **Create autoinstall config:**

   ```bash
   mkdir -p pxe/http/ubuntu/autoinstall/newhost
   # Copy and customize user-data and meta-data
   ```

## Security Notes

1. **PXE Server Exposure:**
   - PXE server should only run during installation
   - Stop when not actively installing: `./pxe/scripts/stop-pxe-server.sh`
   - dnsmasq uses host network mode (no isolation)

2. **Password Hashes:**
   - Default hash is **insecure** (testing only)
   - Always generate strong hash before deployment
   - Hashes visible in autoinstall configs (gitignored)

3. **SSH Keys:**
   - Public key deployed during install
   - Password authentication disabled after install
   - Keys in `ssh/id_homelab` (gitignored)

4. **Firewall:**
   - UFW configured during autoinstall
   - SSH (22) and homelab network (10.0.0.0/24) allowed
   - Host-specific ports configured per role

## Performance

### Time Comparison (PXE Target Hosts Only)

| Task | Manual | Automated | Savings |
| ------ | -------- | ----------- | --------- |
| Install OS (3 x86) | 60 min | 15 min (parallel) | -75% |
| Configure network | 15 min | 0 min (autoinstall) | -100% |
| Configure SSH | 10 min | 0 min (autoinstall) | -100% |
| **Total** | **85 min** | **15 min** | **-82%** |

**Note:** Raspberry Pi setup is a one-time manual process (~30 min), not part of regular PXE reinstallation cycles.

### Network Usage

- Ubuntu ISO download: 2.6 GB (one-time)
- Per-installation bandwidth:
  - Kernel + initrd: ~100 MB
  - Package updates: ~500 MB
  - Total per machine: ~600 MB

### Disk Usage

```text
pxe/ total: ~3 GB
├── ISO: 2.6 GB (can be deleted after extraction)
├── kernel + initrd: 100 MB
├── bootloaders: 5 MB
├── configs: < 1 MB
```

## References

- [Ubuntu Autoinstall Documentation](https://canonical-subiquity.readthedocs-hosted.com/en/latest/reference/autoinstall-reference.html)
- [iPXE Documentation](https://ipxe.org/docs)
- [dnsmasq PXE Setup Guide](http://www.thekelleys.org.uk/dnsmasq/docs/setup.html)
- [Raspberry Pi Cloud-init](https://www.raspberrypi.com/documentation/computers/configuration.html#cloud-init)

## Support

For issues or questions:

1. Check troubleshooting section above
2. Review logs: `docker compose logs -f`
3. Verify configuration: `./pxe/scripts/setup-pxe-server.sh`
4. Test one host before all: Start with Node-03 (lowest RAM)

Happy automated reinstalling!
