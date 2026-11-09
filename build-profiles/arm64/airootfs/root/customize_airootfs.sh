#!/usr/bin/env bash
set -euo pipefail

# Arch Linux ARM installs its EFI-stubbed generic kernel as /boot/Image.
# mkarchiso copies vmlinuz-* files, so expose a stable name for the ISO build.
if [ -e /boot/Image ] && [ ! -e /boot/vmlinuz-linux-aarch64 ]; then
    ln -s Image /boot/vmlinuz-linux-aarch64
fi

# Older Arch Linux ARM mkinitcpio presets use the generic initramfs name.
if [ -e /boot/initramfs-linux.img ] && [ ! -e /boot/initramfs-linux-aarch64.img ]; then
    ln -s initramfs-linux.img /boot/initramfs-linux-aarch64.img
fi

# Ensure the initramfs contains the archiso hook so the live environment
# can locate and mount the squashfs root filesystem during boot.
if [ -f /etc/mkinitcpio.conf ]; then
    if ! grep -qE '^[[:space:]]*HOOKS=\([^)]*\barchiso\b' /etc/mkinitcpio.conf; then
        if grep -q 'block filesystems' /etc/mkinitcpio.conf; then
            sed -i 's/block filesystems/block archiso filesystems/' /etc/mkinitcpio.conf
        else
            sed -i '/^HOOKS=(/ s/)/ archiso)/' /etc/mkinitcpio.conf
        fi
    fi
fi

if command -v mkinitcpio >/dev/null 2>&1; then
    mkinitcpio -P
fi
