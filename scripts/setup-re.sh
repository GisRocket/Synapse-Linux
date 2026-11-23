#!/usr/bin/env bash
# Builds the independently bootable Synapse recovery system.
# Runs inside the installed-system chroot after unpackfs and before final GRUB.
set -euo pipefail

readonly RECOVERY_LABEL="SYNAPSE_RECOVERY"
readonly RECOVERY_MOUNT="/RECOVERY"
readonly RECOVERY_LOG="/var/log/synapse-recovery.log"

# Keep a full log in the installed system: Calamares shows only the last lines of a failed command.
install -d -m 0755 /var/log
exec > >(tee -a "$RECOVERY_LOG") 2>&1

log() { printf '[Synapse Recovery] %s\n' "$*"; }
fail() { log "ERROR: $*"; log "Full log: $RECOVERY_LOG"; exit 1; }
trap 'rc=$?; log "ERROR: command failed (exit $rc) at line $LINENO: $BASH_COMMAND"; log "Full log: $RECOVERY_LOG"' ERR

if ! mountpoint -q "$RECOVERY_MOUNT"; then
    log "No recovery partition mounted at $RECOVERY_MOUNT (manual/alongside layout); skipping recovery install."
    exit 0
fi

recovery_device="$(findmnt -n -o SOURCE --target "$RECOVERY_MOUNT")"
recovery_uuid="$(blkid -s UUID -o value "$recovery_device" 2>/dev/null || true)"
[ -n "$recovery_uuid" ] || fail "Cannot determine the UUID for the mounted recovery partition."
[ "$(blkid -s LABEL -o value "$recovery_device" 2>/dev/null || true)" = "$RECOVERY_LABEL" ] || \
    fail "The filesystem mounted at $RECOVERY_MOUNT is not labeled $RECOVERY_LABEL."
log "Installing recovery system to $recovery_device"

command -v pacstrap >/dev/null || fail "pacstrap is required on the installer ISO"

install -d -m 0755 "$RECOVERY_MOUNT/etc/pacman.d"
# The recovery system only uses the official Arch repositories (core, extra, multilib). Third-party
# repositories (chaotic-aur, cachyos, local-repo) are dropped: their packages are signed with keys the
# recovery system does not trust, which made pacstrap fail with "signature ... is unknown trust".
awk '/^\[/ { keep = ($0 == "[options]" || $0 == "[core]" || $0 == "[extra]" || $0 == "[community]" || $0 == "[alarm]" || $0 == "[multilib]") } keep' \
    /etc/pacman.conf > "$RECOVERY_MOUNT/etc/pacman.conf"
grep -q '^\[extra\]' "$RECOVERY_MOUNT/etc/pacman.conf" || fail "No [extra] repository found in /etc/pacman.conf."
chmod 0644 "$RECOVERY_MOUNT/etc/pacman.conf"
cp -a /etc/pacman.d/. "$RECOVERY_MOUNT/etc/pacman.d/"

# Check the network before pacstrap. Without it pacman tries every mirror with its own timeout,
# which looks like a hang in the installer. Only a real network failure is reported as "no internet".
mirror_urls="$(sed -n 's/^[[:space:]]*Server[[:space:]]*=[[:space:]]*//p' /etc/pacman.d/mirrorlist 2>/dev/null \
    | sed 's/\$repo/core/; s/\$arch/'"$(uname -m)"'/' | head -n 3)"
mirror_urls="${mirror_urls}
https://geo.mirror.pkgbuild.com/core/os/x86_64/"
online=0
while IFS= read -r url; do
    [ -n "$url" ] || continue
    if curl -fsS -o /dev/null --connect-timeout 8 --max-time 15 "${url%/}/core.db"; then
        log "Mirror reachable: $url"
        online=1
        break
    fi
    log "Mirror not reachable: $url"
done <<< "$mirror_urls"
if [ "$online" -ne 1 ]; then
    log "No internet connection (no mirror reachable): the recovery partition stays empty."
    log "Connect to the network and run 'sudo bash /usr/local/share/synapse-installer/calamares/scripts/setup-re.sh' later, or reinstall."
    exit 0
fi

# Complete small OS, not a copy of the main root. Tools follow SystemRescue: repair (chroot, GRUB,
# EFI, LUKS, RAID, all common filesystems), backup/cloning, disk health, network, browser.
# Kernel package and image name differ on Arch Linux ARM (linux-aarch64 installs /boot/Image).
case "$(uname -m)" in
    aarch64) recovery_kernel_pkg=linux-aarch64; recovery_kernel_image=/boot/Image ;;
    *)       recovery_kernel_pkg=linux;         recovery_kernel_image=/boot/vmlinuz-linux ;;
esac
recovery_packages=(
    base "$recovery_kernel_pkg" linux-firmware mkinitcpio
    archlinux-keyring pacman-mirrorlist arch-install-scripts rate-mirrors
    networkmanager network-manager-applet openssh rsync wget curl
    xorg-server xorg-xinit xf86-input-libinput xfce4 xfce4-goodies xfce4-terminal
    lightdm lightdm-gtk-greeter firefox
    pipewire pipewire-alsa pipewire-pulse wireplumber pavucontrol
    alsa-utils alsa-ucm-conf alsa-firmware sof-firmware
    mesa xf86-video-amdgpu xf86-video-nouveau xf86-video-fbdev
    grub efibootmgr os-prober
    gparted parted gptfdisk btrfs-progs btrfs-assistant
    e2fsprogs xfsprogs f2fs-tools ntfs-3g exfatprogs dosfstools mtools
    cryptsetup lvm2 mdadm
    testdisk ddrescue fsarchiver partclone
    nvme-cli smartmontools gsmartcontrol hdparm
    pciutils usbutils dmidecode
    nmap htop fastfetch mc tmux nano vim sudo
)
# x86-only packages (not in the Arch Linux ARM repositories).
if [ "$(uname -m)" = "x86_64" ]; then
    recovery_packages+=(xf86-video-intel intel-ucode amd-ucode memtest86+ memtest86+-efi clonezilla chntpw)
fi
# Arch Linux ARM signs its own packages: the recovery system needs this keyring to update itself.
if [ "$(uname -m)" = "aarch64" ]; then
    recovery_packages+=(archlinuxarm-keyring)
fi

log "Installing ${#recovery_packages[@]} recovery packages (pacstrap)"
pacstrap -C "$RECOVERY_MOUNT/etc/pacman.conf" -c "$RECOVERY_MOUNT" "${recovery_packages[@]}"

cat > "$RECOVERY_MOUNT/etc/fstab" <<EOF_FSTAB
UUID=$recovery_uuid / ext4 defaults,noatime 0 1
proc /proc proc defaults 0 0
sysfs /sys sysfs defaults 0 0
devtmpfs /dev devtmpfs mode=0755,nosuid 0 0
tmpfs /tmp tmpfs mode=1777,nosuid,nodev 0 0
EOF_FSTAB

# Identify the recovery system as Synapse, not Arch (fastfetch, hostnamectl, /etc/issue). In Arch
# /etc/os-release is a link to /usr/lib/os-release, owned by the "filesystem" package: write the
# real file there and keep it on package updates with NoUpgrade (pacman writes a .pacnew instead).
rm -f "$RECOVERY_MOUNT/etc/os-release"
cat > "$RECOVERY_MOUNT/usr/lib/os-release" <<'EOF_OS_RELEASE'
NAME="Synapse Linux Recovery"
PRETTY_NAME="Synapse Linux Recovery Environment"
ID=synapse
ID_LIKE="arch"
VARIANT="Recovery Environment"
VARIANT_ID=recovery
BUILD_ID=rolling
ANSI_COLOR="38;2;23;147;209"
HOME_URL="https://gisrocket.github.io/Synapse-Linux/"
SUPPORT_URL="https://gisrocket.github.io/Synapse-Linux/"
BUG_REPORT_URL="https://github.com/GisRocket/Synapse-Linux/issues"
LOGO=synapse-logo
EOF_OS_RELEASE
ln -s ../usr/lib/os-release "$RECOVERY_MOUNT/etc/os-release"
printf 'Synapse Linux Recovery Environment \\r (\\l)\n\n' > "$RECOVERY_MOUNT/etc/issue"
if grep -q '^#\?NoUpgrade' "$RECOVERY_MOUNT/etc/pacman.conf"; then
    sed -i 's|^#\?NoUpgrade.*|NoUpgrade = usr/lib/os-release etc/issue|' "$RECOVERY_MOUNT/etc/pacman.conf"
else
    sed -i '/^\[options\]/a NoUpgrade = usr/lib/os-release etc/issue' "$RECOVERY_MOUNT/etc/pacman.conf"
fi

printf 'synapse-recovery\n' > "$RECOVERY_MOUNT/etc/hostname"

# Same time zone as the main system (Calamares sets it before this step); without it the
# recovery desktop shows UTC.
if [ -L /etc/localtime ]; then
    ln -sf "$(readlink /etc/localtime)" "$RECOVERY_MOUNT/etc/localtime"
fi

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

fstab_tmp="$(mktemp /etc/fstab.synapse.XXXXXX)"
awk -v uuid="$recovery_uuid" '
    $1 == "UUID=" uuid && $2 == "/RECOVERY" {
        found=1
        if ($4 !~ /(^|,)nofail(,|$)/) $4 = $4 ",nofail"
    }
    { print }
    END {
        if (!found) printf "UUID=%s /RECOVERY ext4 defaults,noatime,nofail 0 2\n", uuid
    }
' /etc/fstab > "$fstab_tmp"
mv "$fstab_tmp" /etc/fstab

grub_custom=/etc/grub.d/40_custom
install -d -m 0755 /etc/grub.d
touch "$grub_custom"
sed -i '/# BEGIN SYNAPSE RECOVERY/,/# END SYNAPSE RECOVERY/d' "$grub_custom"
cat >> "$grub_custom" <<EOF_GRUB

# BEGIN SYNAPSE RECOVERY
menuentry 'Synapse Linux Recovery (XFCE)' --class synapse --class gnu-linux --class os {
    insmod part_gpt
    insmod ext2
    search --no-floppy --fs-uuid --set=root $recovery_uuid
    linux $recovery_kernel_image root=UUID=$recovery_uuid rw quiet systemd.unit=graphical.target
    initrd /boot/initramfs-linux.img
}
# END SYNAPSE RECOVERY
EOF_GRUB

# os-prober finds the recovery system as another Linux installation and adds two more entries
# ("Synapse Linux Recovery Environment (on /dev/...)" and its submenu) next to the entry above.
# Skip it by UUID; post-install.sh keeps this line when it rewrites the GRUB defaults.
if [ -f /etc/default/grub ]; then
    skip_list="$(sed -n 's/^GRUB_OS_PROBER_SKIP_LIST="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' /etc/default/grub | tail -n 1)"
    case " $skip_list " in
        *" ${recovery_uuid}@"*) ;;
        *) skip_list="${skip_list:+$skip_list }${recovery_uuid}@${recovery_device}" ;;
    esac
    sed -i '/^GRUB_OS_PROBER_SKIP_LIST=/d' /etc/default/grub
    printf 'GRUB_OS_PROBER_SKIP_LIST="%s"\n' "$skip_list" >> /etc/default/grub
fi

command -v grub-mkconfig >/dev/null 2>&1 || fail "grub-mkconfig is required to add the recovery boot entry."
[ -d /boot/grub ] || fail "The GRUB configuration directory /boot/grub does not exist."
grub-mkconfig -o /boot/grub/grub.cfg

log "Independent recovery system installed successfully."
