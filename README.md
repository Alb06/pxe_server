# PXE Server - Automated Ubuntu Deployment for Homelab

Fully automated OS installation system for x86 mini-PCs using PXE network boot, running on a Raspberry Pi 3B with Docker.

## Highlights

- **Zero-touch installation** - Boot any authorized machine and Ubuntu 24.04 installs automatically
- **MAC-based access control** - Flask REST API manages per-machine installation authorization
- **Anti-reinstall loop** - Tracks installation state to prevent infinite PXE boot cycles
- **Proxy DHCP** - Works alongside existing router DHCP with no network disruption
- **APT caching** - apt-cacher-ng reduces bandwidth by ~70% for repeated installations
- **Parallel installs** - All 3 machines can install simultaneously (~15 min total)

## Architecture

```
                          +-----------------+
                          |  Home Router    |
                          |  (DHCP Server)  |
                          +-------+---------+
                                  |
                    LAN (10.0.0.0/24)
         +------------+---+-------+--------+-----------+
         |                |                |           |
  +------+------+  +------+------+  +------+------+   |
  |   Node-01   |  |   Node-02    |  | Node-03|   |
  | 10.0.0.202  |  | 10.0.0.203  |  | 10.0.0.204  |   |
  |  (x86 PC)   |  |  (x86 PC)   |  |  (x86 PC)   |   |
  +------+------+  +------+------+  +------+------+   |
         |                |                |           |
         |     PXE Boot (TFTP + HTTP)      |           |
         +--------+-----------------------+           |
                  |                                    |
           +------+------+                             |
           | Raspberry Pi|-----------------------------+
           |  3B (ARM)   |
           | 10.0.0.201  |
           +------+------+
                  |
    +-------------+-------------+
    |             |             |
+---+---+   +----+----+   +---+---+
|dnsmasq|   | Flask   |   | apt-  |
| Proxy |   | HTTP    |   |cacher |
| DHCP  |   | Server  |   |  -ng  |
| +TFTP |   | :8001   |   | :3142 |
+-------+   +---------+   +-------+
     Docker Compose Stack
```

## Boot Flow

```
1. Machine PXE boots
      |
2. Router assigns IP (normal DHCP)
      |
3. dnsmasq (proxy DHCP) provides PXE boot info
      |
4. iPXE bootloader loads via TFTP
      |
5. iPXE chains to Flask HTTP server
      |
6. Flask checks MAC against allowed-macs.json
      |
   +--+--+
   |     |
   v     v
 Known  Unknown
   |     |
   |     +--> Exit PXE (boot from disk)
   |
   +--+--+
   |     |
   v     v
 First  Already
 boot   installed
   |     |
   |     +--> Exit PXE (boot from disk)
   |
   v
7. Serve Ubuntu installer with host-specific autoinstall
      |
8. Ubuntu installs automatically (~15 min)
      |
9. Post-install callback marks MAC as "installed"
      |
10. Machine reboots to fresh Ubuntu
```

## Tech Stack

| Component | Technology | Purpose |
|-----------|-----------|---------|
| PXE/DHCP | dnsmasq | Proxy DHCP + TFTP server |
| Boot Control | Flask + Jinja2 | Dynamic boot script generation per MAC |
| OS Installer | Ubuntu autoinstall (cloud-init) | Unattended Ubuntu 24.04 installation |
| Containerization | Docker Compose | Service orchestration on Raspberry Pi |
| Boot Chain | iPXE + PXELINUX | UEFI and Legacy BIOS network boot |
| Package Cache | apt-cacher-ng | APT package caching proxy |

## Project Structure

```
pxe_server/
├── inventory.sh                    # Network topology and host configuration
├── .env.example                    # Environment variables template
├── scripts/utils/common.sh         # Shared bash functions (logging, SSH helpers)
├── ssh/
│   ├── setup-keys.sh              # SSH key generation and deployment
│   └── README.md
└── pxe/
    ├── docker-compose.yml          # Docker stack (dnsmasq + Flask + apt-cacher-ng)
    ├── config/dnsmasq.conf         # Proxy DHCP + TFTP configuration
    ├── http-server/
    │   ├── pxe_server.py           # Flask REST API for boot control
    │   └── templates/              # Jinja2 boot script templates
    ├── data/
    │   ├── allowed-macs.json.example   # MAC whitelist template
    │   └── install-status.json.example # Installation tracking template
    ├── tftp/
    │   └── boot.ipxe              # iPXE boot redirector script
    ├── http/
    │   ├── ubuntu/autoinstall/     # Per-host autoinstall configs (cloud-init)
    │   └── raspios/cloud-init/     # Raspberry Pi initial setup (one-time)
    └── scripts/
        ├── deploy-pxe-to-rpi.sh    # Deploy PXE server to Raspberry Pi
        ├── manage-pxe-rpi.sh       # Start/stop/status + installation control
        ├── setup-pxe-server.sh     # Download Ubuntu ISO and extract boot files
        ├── generate-autoinstall.sh # Generate autoinstall configs per host
        ├── get-mac-addresses.sh    # Collect MAC addresses from hosts
        ├── test-pxe-rpi.sh         # Automated health tests
        └── verify-hosts-ready.sh   # Post-install validation
```

## REST API

The Flask server exposes these endpoints on port 8001:

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/health` | Health check |
| GET | `/boot.ipxe?mac=<MAC>` | Dynamic boot script generation (called by iPXE) |
| GET | `/list-macs` | List all MACs and their installation status |
| GET | `/status/<mac>` | Check specific MAC installation status |
| POST | `/allow-reinstall/<mac>` | Authorize reinstallation for a MAC |
| POST | `/disallow-reinstall/<mac>` | Block reinstallation for a MAC |
| POST | `/installation-complete` | Callback from installer to mark MAC as installed |

## Key Design Decisions

| Decision | Rationale |
|----------|-----------|
| **Proxy DHCP** over dedicated DHCP | Coexists with home router - no network disruption |
| **Flask** over static nginx | Enables dynamic MAC-based boot control and installation tracking |
| **Jinja2 templates** for boot scripts | Per-host boot scripts generated at request time |
| **Installation tracking** (allow/disallow) | Solves the "infinite PXE boot loop" problem |
| **Docker on ARM** (Raspberry Pi) | Reproducible deployment, easy teardown |
| **apt-cacher-ng** | ~70% bandwidth reduction on repeated installations |

## Getting Started

See the detailed technical documentation in [`pxe/README.md`](pxe/README.md) for:
- Prerequisites and initial setup
- Step-by-step deployment guide
- OS reinstallation workflow
- Troubleshooting guide
- Advanced usage (updating Ubuntu version, adding hosts, custom configs)

## Performance

| Metric | Manual | Automated | Improvement |
|--------|--------|-----------|-------------|
| Install 3 machines | 60 min | 15 min (parallel) | **-75%** |
| Configure network | 15 min | 0 min (autoinstall) | **-100%** |
| Configure SSH | 10 min | 0 min (autoinstall) | **-100%** |
| **Total** | **85 min** | **15 min** | **-82%** |

## License

This project is licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE).

You may use this project for noncommercial purposes only. See the LICENSE file for details.
