# Raspberry Pi OS Installation with Cloud-init (ONE-TIME SETUP)

This directory contains cloud-init configuration files for **ONE-TIME manual setup** of the Raspberry Pi as the PXE server.

**IMPORTANT:** This process is performed ONCE to prepare the Raspberry Pi. The Raspberry Pi is NOT part of the automated PXE reinstallation workflow - it serves as the PXE server orchestrator for the 3 x86 machines (node-01, node-02, node-03).

## Why Not PXE for Raspberry Pi?

The Raspberry Pi serves as the PXE server itself, so it cannot boot from PXE. Additionally:

- Requires enabling network boot in EEPROM firmware
- Needs NFS server for root filesystem
- More complex than SD card imaging for a single device
- The Raspberry Pi must be stable and always available to serve PXE requests

**Recommended approach:** Manual SD card imaging with cloud-init (ONE-TIME, ~10 minutes)

## Prerequisites

- Raspberry Pi Imager (download from <https://www.raspberrypi.com/software/>)
- MicroSD card (16GB+ recommended)
- SD card reader

## Installation Steps

### Step 1: Flash Raspberry Pi OS

1. **Launch Raspberry Pi Imager**

2. **Choose OS:**
   - Click "Choose OS"
   - Select "Raspberry Pi OS (other)"
   - Select "Raspberry Pi OS Lite (64-bit)" - headless server, no desktop

3. **Choose Storage:**
   - Insert SD card into reader
   - Click "Choose Storage"
   - Select your SD card

4. **Configure Settings (Optional):**
   - Click gear icon (⚙️) for advanced options
   - You can skip this as cloud-init will handle configuration

5. **Write:**
   - Click "Write"
   - Wait for flashing to complete (~5 minutes)

### Step 2: Add Cloud-init Files

1. **Eject and re-insert SD card** to mount the boot partition

2. **Copy cloud-init files to boot partition:**

   On Windows (using File Explorer):

   ```text
   Copy these files from:
   pxe/http/raspios/cloud-init/

   To the SD card boot partition (usually D:\ or E:\):
   - user-data
   - network-config
   - meta-data
   ```

   On WSL/Linux (command line):

   ```bash
   # Assuming SD card boot partition is mounted at /media/boot
   cp pxe/http/raspios/cloud-init/* /media/boot/
   ```

3. **Verify files are present:**
   - Check that the boot partition contains: user-data, network-config, meta-data

### Step 3: First Boot

1. **Insert SD card into Raspberry Pi**

2. **Connect Ethernet cable** (required for static IP configuration)

3. **Power on Raspberry Pi**

4. **Wait for cloud-init to complete** (~5-10 minutes)
   - First boot is slower due to package updates and configuration
   - Raspberry Pi will reboot automatically when done
   - LED will stop flickering when boot is complete

### Step 4: Verify Installation

From your PC (WSL or Linux):

```bash
# Test SSH connectivity (wait 1-2 minutes after boot)
ssh homelab@10.0.0.201

# Check hostname and directory
ssh homelab@10.0.0.201 "hostname && ls -ld /opt/homelab"
```

**Note:** The `verify-hosts-ready.sh` script verifies only PXE target hosts (x86 machines), NOT the Raspberry Pi.

Expected result:

- SSH connection successful
- Hostname: pxe-server
- IP: 10.0.0.201
- Directory `/opt/homelab` exists

## Configuration Details

The cloud-init files configure:

- **Hostname:** raspberrypi
- **Static IP:** 10.0.0.201/24
- **User:** homelab (with SSH key authentication)
- **SSH:** Enabled, password auth disabled
- **Keyboard:** French (alt)
- **Locale:** en_US.UTF-8
- **Timezone:** Europe/Paris
- **Packages:** openssh-server, curl, wget, git, rsync, htop, net-tools, vim, iotop

## Troubleshooting

### SSH Connection Refused

**Symptom:** `ssh: connect to host 10.0.0.201 port 22: Connection refused`

**Possible causes:**

1. Cloud-init still running - wait 2-3 more minutes
2. Raspberry Pi not booted - check power LED
3. Ethernet cable not connected
4. Router DHCP assigned different IP - check router admin panel

**Solution:**

```bash
# Check if Raspberry Pi is reachable
ping 10.0.0.201

# Try SSH with verbose output
ssh -v homelab@10.0.0.201

# If IP changed, scan network for Raspberry Pi
nmap -sn 10.0.0.0/24 | grep -B2 "Raspberry"
```

### Wrong Hostname or IP

**Symptom:** SSH works but hostname or IP is incorrect

**Solution:**

1. Verify cloud-init files were copied correctly to boot partition
2. Check cloud-init logs on Raspberry Pi:

   ```bash
   ssh homelab@10.0.0.201
   sudo cat /var/log/cloud-init.log
   sudo cat /var/log/cloud-init-output.log
   ```

### Password Not Working

**Symptom:** SSH key authentication fails

**Possible causes:**

1. SSH key not deployed correctly in user-data
2. Wrong user (should be `homelab`, not `pi`)

**Solution:**

1. Update `user-data` file with correct SSH public key from `ssh/id_homelab.pub`
2. Re-flash SD card with updated cloud-init files
3. Verify SSH key is correct:

   ```bash
   cat ssh/id_homelab.pub
   ```

## Updating Configuration

To change the configuration (e.g., password, SSH key):

1. Edit the cloud-init files in `pxe/http/raspios/cloud-init/`
2. Re-flash the SD card (steps above)
3. First boot will apply new configuration

## Password Hash Generation

The default password hash in `user-data` is **insecure** (changeme123).

Generate a secure password hash:

```bash
# On WSL/Linux
mkpasswd --method=SHA-512 'your_secure_password'

# On macOS
brew install mkpasswd
mkpasswd --method=SHA-512 'your_secure_password'
```

Replace the `passwd:` field in `user-data` with your generated hash.

## Next Steps

After Raspberry Pi is ready (ONE-TIME setup complete):

1. **Deploy PXE server software to Raspberry Pi**:

   ```bash
   # Back on your dev machine
   cd /path/to/pxe_server
   ./pxe/scripts/deploy-pxe-to-rpi.sh
   ```

2. **Ready to use PXE for x86 machines:**
   - See [`pxe/README.md`](../../README.md) for PXE workflow
   - The Raspberry Pi will remain stable and serve PXE requests
   - Only reinstall the Raspberry Pi if hardware fails or major OS upgrade needed

## References

- [Raspberry Pi Documentation - Cloud-init](https://www.raspberrypi.com/documentation/computers/configuration.html#cloud-init)
- [Cloud-init Documentation](https://cloudinit.readthedocs.io/en/latest/)
- [Raspberry Pi OS Download](https://www.raspberrypi.com/software/operating-systems/)
