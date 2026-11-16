#!/bin/bash
# Setup Btrfs Snapper Snapshots & GRUB-Btrfs integration for Synapse Linux
set -e

echo "[Synapse Installer] Configuring Snapper for Btrfs root..."

# Handle existing /.snapshots directory created during subvolume partitioning
if [ -d /.snapshots ]; then
    umount /.snapshots 2>/dev/null || true
    rmdir /.snapshots 2>/dev/null || true
fi

# Ensure root snapper config exists
if [ ! -f /etc/snapper/configs/root ]; then
    snapper --no-dbus -c root create-config / || true
fi

# Re-create /.snapshots directory and remount if needed
mkdir -p /.snapshots
mount -a 2>/dev/null || mount /.snapshots 2>/dev/null || true
chmod 750 /.snapshots 2>/dev/null || true

# Enable systemd timers for automatic snapshots and cleanup
systemctl enable snapper-timeline.timer || true
systemctl enable snapper-cleanup.timer || true

# Enable GRUB-btrfs daemon to automatically add snapshots to GRUB boot menu
if command -v grub-btrfsd >/dev/null 2>&1; then
    systemctl enable grub-btrfsd.service || true
fi

echo "[Synapse Installer] Snapper configuration complete."
