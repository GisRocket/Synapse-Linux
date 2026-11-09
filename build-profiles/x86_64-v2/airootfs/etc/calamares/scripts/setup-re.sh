#!/usr/bin/env bash
# Builds the independently bootable Synapse recovery system.
# Runs inside the installed-system chroot after unpackfs and before final GRUB.
set -euo pipefail

readonly RECOVERY_LABEL="SYNAPSE_RECOVERY"
readonly RECOVERY_MOUNT="/mnt/synapse-recovery"

log() { printf '[Synapse Recovery] %s\n' "$*"; }
fail() { log "ERROR: $*"; exit 1; }
cleanup() { mountpoint -q "$RECOVERY_MOUNT" && umount -R "$RECOVERY_MOUNT" || true; }
trap cleanup EXIT

recovery_device="$(blkid -L "$RECOVERY_LABEL" 2>/dev/null || true)"
[ -n "$recovery_device" ] || { log "No $RECOVERY_LABEL partition (manual layout); skipping recovery install."; exit 0; }

mkdir -p "$RECOVERY_MOUNT"
mount "$recovery_device" "$RECOVERY_MOUNT"
log "Installing recovery system to $recovery_device"

command -v pacstrap >/dev/null || fail "pacstrap is required on the installer ISO"

install -d -m 0755 "$RECOVERY_MOUNT/etc/pacman.d"
install -m 0644 /etc/pacman.conf "$RECOVERY_MOUNT/etc/pacman.conf"
cp -a /etc/pacman.d/. "$RECOVERY_MOUNT/etc/pacman.d/"

# Complete small OS, not a copy of the main root.
pacstrap -K "$RECOVERY_MOUNT" \
    base linux linux-firmware mkinitcpio \
    archlinux-keyring pacman-mirrorlist \
    networkmanager \
    xorg-server xorg-xinit xfce4 xfce4-goodies xfce4-terminal \
    lightdm lightdm-gtk-greeter firefox \
    pipewire pipewire-alsa pipewire-pulse wireplumber pavucontrol \
    alsa-utils alsa-ucm-conf alsa-firmware sof-firmware \
    mesa xf86-video-amdgpu xf86-video-intel xf86-video-nouveau xf86-video-fbdev \
    gparted parted gptfdisk btrfs-progs btrfs-assistant \
    testdisk ddrescue fsarchiver ntfs-3g exfatprogs dosfstools \
    lvm2 nvme-cli smartmontools nmap chntpw nano vim sudo

recovery_uuid="$(blkid -s UUID -o value "$recovery_device")"

cat > "$RECOVERY_MOUNT/etc/fstab" <<EOF_FSTAB
UUID=$recovery_uuid / ext4 defaults,noatime 0 1
proc /proc proc defaults 0 0
sysfs /sys sysfs defaults 0 0
devtmpfs /dev devtmpfs mode=0755,nosuid 0 0
tmpfs /tmp tmpfs mode=1777,nosuid,nodev 0 0
EOF_FSTAB

cat > "$RECOVERY_MOUNT/etc/os-release" <<'EOF_OS_RELEASE'
NAME="Synapse Linux Recovery"
PRETTY_NAME="Synapse Linux Recovery Environment"
ID=synapse-recovery
VERSION="1.0"
EOF_OS_RELEASE

printf 'synapse-recovery\n' > "$RECOVERY_MOUNT/etc/hostname"

# This policy applies only to the isolated recovery partition.
sed -i 's/^root:[^:]*:/root::/' "$RECOVERY_MOUNT/etc/shadow"

install -d -m 0755 "$RECOVERY_MOUNT/etc/lightdm/lightdm.conf.d" "$RECOVERY_MOUNT/etc/pam.d"
cat > "$RECOVERY_MOUNT/etc/lightdm/lightdm.conf.d/10-synapse-recovery.conf" <<'EOF_LIGHTDM'
[Seat:*]
autologin-user=root
autologin-user-timeout=0
autologin-session=xfce
user-session=xfce
greeter-session=lightdm-gtk-greeter
EOF_LIGHTDM

cat > "$RECOVERY_MOUNT/etc/pam.d/lightdm-autologin" <<'EOF_PAM'
auth      sufficient pam_succeed_if.so user = root
auth      include    system-login
account   include    system-login
session   include    system-login
password  include    system-login
EOF_PAM

install -d -m 0755 "$RECOVERY_MOUNT/root/Desktop" "$RECOVERY_MOUNT/usr/local/bin"
cat > "$RECOVERY_MOUNT/usr/local/bin/synapse-recovery-tools" <<'EOF_TOOLS'
#!/usr/bin/env bash
set -eu
PS3='Recovery tool: '
select tool in gparted btrfs-assistant testdisk ddrescue nmtui shell; do
    case "$tool" in
        gparted|btrfs-assistant|testdisk|ddrescue|nmtui) exec "$tool" ;;
        shell) exec "${SHELL:-/bin/bash}" ;;
        *) echo "Choose a listed tool." ;;
    esac
done
EOF_TOOLS
chmod 0755 "$RECOVERY_MOUNT/usr/local/bin/synapse-recovery-tools"

cat > "$RECOVERY_MOUNT/root/Desktop/recovery-tools.desktop" <<'EOF_DESKTOP'
[Desktop Entry]
Type=Application
Name=Synapse Recovery Tools
Comment=Disk repair and recovery tools
Exec=xfce4-terminal --command=/usr/local/bin/synapse-recovery-tools
Icon=utilities-terminal
Terminal=false
Categories=System;
EOF_DESKTOP

cat > "$RECOVERY_MOUNT/root/Desktop/firefox.desktop" <<'EOF_FIREFOX'
[Desktop Entry]
Type=Application
Name=Firefox
Exec=firefox
Icon=firefox
Terminal=false
Categories=Network;WebBrowser;
EOF_FIREFOX
chmod 0755 "$RECOVERY_MOUNT/root/Desktop/"*.desktop

systemctl --root="$RECOVERY_MOUNT" enable NetworkManager.service lightdm.service

mkdir -p /RECOVERY
if ! grep -q "$RECOVERY_LABEL" /etc/fstab; then
    printf '\n# Synapse independent recovery environment\nUUID=%s /RECOVERY ext4 defaults,noatime,nofail 0 2\n' "$recovery_uuid" >> /etc/fstab
fi

grub_custom=/etc/grub.d/40_custom
install -d -m 0755 /etc/grub.d
touch "$grub_custom"
sed -i '/# BEGIN SYNAPSE RECOVERY/,/# END SYNAPSE RECOVERY/d' "$grub_custom"
cat >> "$grub_custom" <<EOF_GRUB

# BEGIN SYNAPSE RECOVERY
menuentry 'Synapse Linux Recovery (XFCE)' --class synapse --class gnu-linux --class os {
    insmod part_gpt
    insmod ext2
    search --no-floppy --label $RECOVERY_LABEL --set=root
    linux /boot/vmlinuz-linux root=LABEL=$RECOVERY_LABEL rw quiet systemd.unit=graphical.target
    initrd /boot/initramfs-linux.img
}
# END SYNAPSE RECOVERY
EOF_GRUB

if command -v grub-mkconfig >/dev/null 2>&1 && [ -d /boot/grub ]; then
    grub-mkconfig -o /boot/grub/grub.cfg 2>/dev/null || true
fi

log "Independent recovery system installed successfully."
