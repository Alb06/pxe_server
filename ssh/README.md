# SSH Keys Directory

## Purpose

This directory contains SSH keys used for passwordless authentication to all homelab machines.

## Contents

- `id_homelab` - Private key (ED25519) - **GITIGNORED, NEVER COMMIT**
- `id_homelab.pub` - Public key (ED25519) - **GITIGNORED, NEVER COMMIT**
- `setup-keys.sh` - Script to generate and deploy keys

## Security Notes

⚠️ **IMPORTANT**: All keys in this directory are automatically gitignored for security.

- The private key (`id_homelab`) should NEVER be shared or committed to version control
- Keep backups of your keys in a secure location (encrypted USB drive, password manager, etc.)
- If the private key is compromised, regenerate immediately using `setup-keys.sh`

## Usage

### Initial Setup

Run the setup script to generate and deploy keys:

```bash
./ssh/setup-keys.sh
```

This will:

1. Generate a new ED25519 key pair
2. Deploy the public key to all homelab machines
3. Test the connections
4. Display usage instructions

### Connect to Machines

After setup, connect using:

```bash
# Node-01 (GitLab, Traefik, Shared DB)
ssh -i ssh/id_homelab homelab@10.0.0.202

# Node-02 (Nextcloud, BookStack)
ssh -i ssh/id_homelab homelab@10.0.0.203

# Node-03 (K3s, N8N, Wekan)
ssh -i ssh/id_homelab homelab@10.0.0.204

# Raspberry Pi (Monitoring)
ssh -i ssh/id_homelab homelab@10.0.0.201
```

### SSH Config (Optional)

Add to your `~/.ssh/config` for easier access:

```text
Host homelab-beelink
    HostName 10.0.0.202
    User homelab
    IdentityFile /path/to/homelab/ssh/id_homelab

Host homelab-nipogi
    HostName 10.0.0.203
    User homelab
    IdentityFile /path/to/homelab/ssh/id_homelab

Host homelab-ace
    HostName 10.0.0.204
    User homelab
    IdentityFile /path/to/homelab/ssh/id_homelab

Host homelab-rpi
    HostName 10.0.0.201
    User homelab
    IdentityFile /path/to/homelab/ssh/id_homelab
```

Then connect with:

```bash
ssh homelab-beelink
```

## Key Regeneration

If you need to regenerate keys (e.g., after compromise):

1. Run `./ssh/setup-keys.sh` - it will prompt to overwrite existing keys
2. The old keys will be backed up with timestamp
3. New keys will be generated and deployed

## Backup Recommendations

**Backup the private key to:**

- Encrypted USB drive (store securely offsite)
- Password manager with secure notes
- Encrypted cloud storage (if company policy allows)

**DO NOT backup to:**

- Git repository
- Unencrypted storage
- Shared drives
- Email

## Troubleshooting

### Permission Denied

If you get "Permission denied (publickey)" errors:

1. Check key permissions:

   ```bash
   chmod 600 ssh/id_homelab
   chmod 644 ssh/id_homelab.pub
   ```

2. Verify key is deployed to remote host:

   ```bash
   ssh-copy-id -i ssh/id_homelab.pub homelab@10.0.0.202
   ```

3. Check remote authorized_keys:

   ```bash
   ssh homelab@10.0.0.202 "cat ~/.ssh/authorized_keys"
   ```

### Connection Timeout

If connections time out:

1. Verify host is reachable:

   ```bash
   ping 10.0.0.202
   ```

2. Check SSH service is running:

   ```bash
   ssh homelab@10.0.0.202 "systemctl status ssh"
   ```

## See Also

- [docs/SSH_SETUP.md](../docs/SSH_SETUP.md) - Detailed SSH setup documentation
- [docs/DEPLOYMENT.md](../docs/DEPLOYMENT.md) - Deployment guide
- [inventory.sh](../inventory.sh) - Host configuration
