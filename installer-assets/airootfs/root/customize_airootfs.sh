#!/usr/bin/env bash
set -euo pipefail

# Ensure /usr/lib/os-release symlink to /etc/os-release
if [ -f /etc/os-release ]; then
    ln -sfn /etc/os-release /usr/lib/os-release 2>/dev/null || true
fi

# Set computer name / hostname for live ISO
echo "synapse-linux" > /etc/hostname
hostnamectl set-hostname synapse-linux 2>/dev/null || true

# 1. Create the passwordless live user with passwordless sudo.
for grp in autologin wheel audio video storage power optical network tss; do
    groupadd -f "$grp" 2>/dev/null || true
done

if ! id -u synapse >/dev/null 2>&1; then
    echo "[customize_airootfs] Creating live user 'synapse'..."
    useradd -m -g users -G wheel,autologin,audio,video,storage,power,optical,network,input -s /bin/bash synapse || true
fi

# Calamares writes its log under the live user's cache. Ensure the directory
# is writable even when the home skeleton was copied by a root-owned step.
install -d -m 0700 -o synapse -g users /home/synapse/.cache/calamares

# Put the installer in autostart & desktop directories for the live session
mkdir -p /home/synapse/.config/autostart /etc/xdg/autostart /home/synapse/Desktop /etc/skel/Desktop
# calamares-git owns /usr/share/applications/calamares.desktop. Do not ship a
# competing copy in airootfs; replace its desktop entry after pacstrap with
# the Synapse launcher entry.
if [ -f /usr/share/applications/synapse-installer.desktop ]; then
    cp -f /usr/share/applications/synapse-installer.desktop \
        /usr/share/applications/calamares.desktop
fi
if [ -f /usr/share/applications/calamares.desktop ]; then
    cp -f /usr/share/applications/calamares.desktop /home/synapse/.config/autostart/
    cp -f /usr/share/applications/calamares.desktop /etc/xdg/autostart/
    cp -f /usr/share/applications/calamares.desktop /home/synapse/Desktop/
    cp -f /usr/share/applications/calamares.desktop /etc/skel/Desktop/
    chmod +x /home/synapse/Desktop/calamares.desktop /etc/skel/Desktop/calamares.desktop 2>/dev/null || true
    chown -R synapse:users /home/synapse/.config/autostart /home/synapse/Desktop 2>/dev/null || true
fi

# Unlock the live account and remove only its password.
passwd -u synapse 2>/dev/null || true
passwd -d synapse 2>/dev/null || true
[ -f /etc/shadow ] && sed -i 's/^synapse:[^:]*:/synapse::/' /etc/shadow 2>/dev/null || true

# Configure sudoers for passwordless root, synapse user, and wheel group access
mkdir -p /etc/sudoers.d
cat << 'EOF' > /etc/sudoers.d/10-liveuser
synapse ALL=(ALL) NOPASSWD: ALL
root ALL=(ALL) NOPASSWD: ALL
%wheel ALL=(ALL) NOPASSWD: ALL
EOF
chmod 0440 /etc/sudoers.d/10-liveuser
chmod 0750 /etc/sudoers.d

# 2. Synchronize custom Calamares configuration to /etc/calamares
source=/usr/local/share/synapse-installer/calamares
destination=/etc/calamares
install -d -m 0755 "$destination"
if [ -d "$source" ]; then
    cp -a "$source/." "$destination/" 2>/dev/null || true
fi

# Update Calamares branding version to the ISO build month (YYYY.MM)
build_ym="$(date +%Y.%m)"
for bdesc in "$destination/branding/synapse/branding.desc" "$source/branding/synapse/branding.desc"; do
    if [ -f "$bdesc" ]; then
        sed -i -E \
            -e "s|^([[:space:]]*version:[[:space:]]*)[0-9]{4}\.[0-9]{2}(.*)$|\1${build_ym}\2|" \
            -e "s|^([[:space:]]*shortVersion:[[:space:]]*)[0-9]{4}\.[0-9]{2}(.*)$|\1${build_ym}\2|" \
            -e "s|^([[:space:]]*versionedName:[[:space:]]*Synapse Linux )[0-9]{4}\.[0-9]{2}(.*)$|\1${build_ym}\2|" \
            -e "s|^([[:space:]]*shortVersionedName:[[:space:]]*Synapse )[0-9]{4}\.[0-9]{2}(.*)$|\1${build_ym}\2|" \
            "$bdesc"
    fi
done

# Scripts copied from the payload may lose their executable bit (git on Windows); restore it.
chmod 0755 /etc/calamares/scripts/* 2>/dev/null || true

# Deploy the profile-specific pacman.conf after pacstrap so the upstream pacman
# package cannot overwrite the configured repositories ([chaotic-aur], [multilib],
# [cachyos-*], and [local-repo]).
if [ -f /usr/local/share/synapse-installer/pacman.conf ]; then
    install -m 0644 /usr/local/share/synapse-installer/pacman.conf /etc/pacman.conf
fi

# Re-apply all /etc distribution settings from installer-assets payload
if [ -d "$source/installer-assets/airootfs/etc" ]; then
    echo "[customize_airootfs] Applying /etc distribution settings from installer-assets payload..."
    cp -af "$source/installer-assets/airootfs/etc/." /etc/ 2>/dev/null || true
fi

# Ensure OOBE executable permissions
if [ -f "/usr/bin/synapse-oobe" ]; then
    chmod 0755 /usr/bin/synapse-oobe
    ln -sf /usr/bin/synapse-oobe /usr/local/bin/synapse-oobe 2>/dev/null || true
fi
if [ -f "/usr/local/bin/synapse-oobe" ]; then
    chmod 0755 /usr/local/bin/synapse-oobe
    [ -f "/usr/bin/synapse-oobe" ] || ln -sf /usr/local/bin/synapse-oobe /usr/bin/synapse-oobe 2>/dev/null || true
fi
if [ -f "/usr/local/bin/synapse-live-setup" ]; then
    chmod 0755 /usr/local/bin/synapse-live-setup
fi

# Install the KDE GUI for biometric enrollment. It keeps fprintd/Howdy setup
# out of the terminal while retaining the normal password fallback.
if [ -f "$source/scripts/synapse-biometric-settings" ]; then
    install -m 0755 "$source/scripts/synapse-biometric-settings" \
        /usr/local/bin/synapse-biometric-settings
fi
if [ -f "$source/scripts/synapse-biometric-settings.desktop" ]; then
    install -m 0644 "$source/scripts/synapse-biometric-settings.desktop" \
        /usr/share/applications/synapse-biometric-settings.desktop
fi
if [ -f "$source/scripts/synapse-audio-autoconfig" ]; then
    install -m 0755 "$source/scripts/synapse-audio-autoconfig" \
        /usr/local/bin/synapse-audio-autoconfig
fi
if [ -f "$source/scripts/synapse-audio-autoconfig.service" ]; then
    install -d -m 0755 /etc/systemd/user /etc/systemd/user/default.target.wants
    install -m 0644 "$source/scripts/synapse-audio-autoconfig.service" \
        /etc/systemd/user/synapse-audio-autoconfig.service
    ln -sfn /etc/systemd/user/synapse-audio-autoconfig.service \
        /etc/systemd/user/default.target.wants/synapse-audio-autoconfig.service
fi

# Initialize/populate both keyrings while the live root is assembled. This
# keeps pacman usable immediately and avoids empty-keyring failures.
if command -v pacman-key >/dev/null 2>&1; then
    pacman-key --init 2>/dev/null || true
    pacman_keyrings=()
    for kr in archlinux archlinuxarm cachyos arch4edu; do
        if [ -f "/usr/share/pacman/keyrings/${kr}.gpg" ]; then
            pacman_keyrings+=("${kr}")
        fi
    done
    if [ "${#pacman_keyrings[@]}" -gt 0 ]; then
        pacman-key --populate "${pacman_keyrings[@]}" 2>/dev/null || true
    fi
fi

# Redirect calamares command to isolated wrapper script
ln -sf /usr/local/bin/synapse-installer /usr/local/bin/calamares 2>/dev/null || true
if [ -d "$source/oobe" ]; then
    install -d -m 0755 /usr/local/share/synapse-installer/oobe
    cp -a "$source/oobe/." /usr/local/share/synapse-installer/oobe/
    chmod -R 0755 /usr/local/share/synapse-installer/oobe 2>/dev/null || true
fi

# 3. SDDM autologin setup for the normal live user.
# Use the packaged Plasma Breeze theme; the live ISO must not ship a custom
# login screen or a second display-manager implementation.
install -d -m 0755 /etc/systemd/system/graphical.target.wants
ln -sfn /usr/lib/systemd/system/graphical.target \
  /etc/systemd/system/default.target
ln -sfn /usr/lib/systemd/system/sddm.service \
  /etc/systemd/system/graphical.target.wants/sddm.service
if [ -f /etc/systemd/system/synapse-live-setup.service ]; then
    ln -sfn ../synapse-live-setup.service \
      /etc/systemd/system/graphical.target.wants/synapse-live-setup.service
fi

# Configurable Windows 11-style touchpad gestures run as a KWin effect via
# InputActions. Touchégg remains available only for X11 user sessions.

# Keep the TPM2 resource manager available in the live environment as well.
if [ -f /usr/lib/systemd/system/tpm2-abrmd.service ]; then
    ln -sfn /usr/lib/systemd/system/tpm2-abrmd.service \
      /etc/systemd/system/multi-user.target.wants/tpm2-abrmd.service
fi

mkdir -p /etc/sddm.conf.d
cat << 'EOF' > /etc/sddm.conf.d/autologin.conf
[Theme]
Current=breeze
CursorTheme=Breeze_Light

[Autologin]
User=synapse
Session=plasma.desktop
Relogin=false
EOF

# Wait for Plymouth and graphics device discovery before SDDM claims the first
# VT. Some drivers finish registering their DRM devices after SDDM would start.
install -d -m 0755 /etc/systemd/system/sddm.service.d
cat > /etc/systemd/system/sddm.service.d/graphics-handoff.conf <<'EOF'
[Unit]
Wants=plymouth-quit.service
After=systemd-user-sessions.service systemd-logind.service plymouth-quit.service
EOF

# 4. Enable CPU-specific CachyOS repository selector service
install -d -m 0755 /etc/systemd/system/multi-user.target.wants
if [ -f /etc/systemd/system/synapse-select-cachyos-repo.service ]; then
    ln -sfn ../synapse-select-cachyos-repo.service \
      /etc/systemd/system/multi-user.target.wants/synapse-select-cachyos-repo.service
fi

# 5. Deploy Synapse theme, Klassy presets, and desktop configs to synapse home & /etc/skel & /root
skel_dir="/etc/calamares/skel-config"
if [ ! -d "$skel_dir" ]; then
    skel_dir="/usr/local/share/synapse-installer/calamares/skel-config"
fi

if [ -d "$skel_dir" ]; then
    echo "[customize_airootfs] Copying skel-config to /home/synapse/, /etc/skel/ and /root/..."
    mkdir -p /home/synapse /etc/skel /root
    cp -a "$skel_dir/." /home/synapse/ 2>/dev/null || true
    cp -a "$skel_dir/." /etc/skel/ 2>/dev/null || true
    cp -a "$skel_dir/." /root/ 2>/dev/null || true
    chown -R synapse:users /home/synapse
    chown -R root:root /root /etc/skel
fi
if [ -f "$skel_dir/.config/kglobalshortcutsrc" ]; then
    install -D -m 0644 "$skel_dir/.config/kglobalshortcutsrc" \
        /etc/xdg/kglobalshortcutsrc
fi

# Install the bundled Plasma widgets system-wide for the live session.
if [ -d "/usr/local/share/synapse-installer/calamares/plasmoids" ]; then
    install -d -m 0755 /usr/share/plasma/plasmoids
    cp -a /usr/local/share/synapse-installer/calamares/plasmoids/. \
        /usr/share/plasma/plasmoids/
fi

# Activate Synapse Shutdown in the live session through its KWin script and
# per-session D-Bus service.
if [ -d "/usr/local/share/synapse-installer/calamares/synapse-shutdown/kwin-script" ]; then
    install -d -m 0755 /usr/share/kwin/scripts/synapse-shutdown
    cp -a /usr/local/share/synapse-installer/calamares/synapse-shutdown/kwin-script/. \
        /usr/share/kwin/scripts/synapse-shutdown/
    install -d -m 0755 /etc/xdg/autostart
    cat > /etc/xdg/autostart/synapse-shutdown.desktop <<'EOF_SHUTDOWN'
[Desktop Entry]
Type=Application
Name=Synapse Shutdown Service
Exec=/usr/bin/python3 /usr/local/share/synapse-installer/calamares/synapse-shutdown/main.py --dbus-service
OnlyShowIn=KDE;
X-KDE-autostart-phase=2
NoDisplay=true
EOF_SHUTDOWN
    if grep -q '^\[Plugins\]' /etc/xdg/kwinrc; then
        sed -i '/^\[Plugins\]/a synapse-shutdownEnabled=true' /etc/xdg/kwinrc
    else
        printf '\n[Plugins]\nsynapse-shutdownEnabled=true\n' >> /etc/xdg/kwinrc
    fi
fi

# Apply the Synapse Dark global theme when the live Plasma session starts.
install -d -m 0755 /etc/xdg/autostart
cat > /etc/xdg/autostart/synapse-live-theme.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Synapse Live Theme
Exec=plasma-apply-lookandfeel --apply Synapse-Dark
OnlyShowIn=KDE;
X-KDE-autostart-phase=1
NoDisplay=true
EOF

# Copy themes globally so KDE Plasma defaults to Synapse theme and includes Glassy
install -d -m 0755 /usr/share/plasma/look-and-feel /usr/share/plasma/desktoptheme /usr/share/icons
for theme in Synapse-Dark Synapse-Light synapse synapse-light Gnome-Dark Gnome-Light "Glassy Dark" "Glassy Light" Glassy_Dark Glassy_Light Glassy-dark Glassy-Light; do
    for t_path in "$skel_dir/.local/share/plasma/look-and-feel/$theme" "$source/skel-config/.local/share/plasma/look-and-feel/$theme"; do
        if [ -d "$t_path" ]; then
            cp -a "$t_path" /usr/share/plasma/look-and-feel/
        fi
    done
done
# The packaged Synapse Dark look-and-feel has the canonical KDE plugin id
# "synapse". Keep the requested lowercase alias available as well.
if [ -d /usr/share/plasma/look-and-feel/Synapse-Dark ]; then
    ln -sfn Synapse-Dark /usr/share/plasma/look-and-feel/synapse-dark
elif [ -d /usr/share/plasma/look-and-feel/synapse ]; then
    ln -sfn synapse /usr/share/plasma/look-and-feel/synapse-dark
fi

# Copy Plasma desktop themes globally (WhiteSur, Blur-Glassy, etc.)
for dt_dir in "$skel_dir/.local/share/plasma/desktoptheme" "$source/skel-config/.local/share/plasma/desktoptheme"; do
    if [ -d "$dt_dir" ]; then
        cp -rn "$dt_dir/." /usr/share/plasma/desktoptheme/ 2>/dev/null || true
    fi
done

# Copy Klassy and Klassy-dark icon themes globally
for icon_dir in "$skel_dir/.local/share/icons" "$source/skel-config/.local/share/icons"; do
    if [ -d "$icon_dir" ]; then
        cp -rn "$icon_dir/." /usr/share/icons/ 2>/dev/null || true
    fi
done

# Deploy the GNOME look-and-feel dependencies: Zephyr desktop theme, GNOME
# pager and other bundled plasmoids, Klassy-dark icons, Kvantum themes and
# matching color schemes.
for dt_dir in "$skel_dir/.local/share/plasma/desktoptheme" "$source/skel-config/.local/share/plasma/desktoptheme"; do
    [ -d "$dt_dir/Zephyr" ] && cp -rn "$dt_dir/Zephyr" /usr/share/plasma/desktoptheme/ 2>/dev/null || true
done
install -d -m 0755 /usr/share/plasma/plasmoids
for plasmoid_dir in "$skel_dir/.local/share/plasma/plasmoids" "$source/skel-config/.local/share/plasma/plasmoids"; do
    [ -d "$plasmoid_dir" ] && cp -rn "$plasmoid_dir/." /usr/share/plasma/plasmoids/ 2>/dev/null || true
done
install -d -m 0755 /usr/share/Kvantum /usr/share/color-schemes
for kv_dir in "$skel_dir/.config/Kvantum" "$source/skel-config/.config/Kvantum"; do
    [ -d "$kv_dir" ] && cp -rn "$kv_dir/." /usr/share/Kvantum/ 2>/dev/null || true
done
for color_dir in "$skel_dir/.local/share/color-schemes" "$source/skel-config/.local/share/color-schemes"; do
    for color_file in "$color_dir"/KvGnome*.colors; do
        [ -f "$color_file" ] && cp -n "$color_file" /usr/share/color-schemes/ 2>/dev/null || true
    done
done

# 6. Copy Synapse wallpapers to system wallpapers and backgrounds dirs
install -d -m 0755 /usr/share/backgrounds /usr/share/wallpapers/Synapse /usr/share/pixmaps
SKEL_WALLS="/usr/local/share/synapse-installer/calamares/skel-config/.local/share/wallpapers/Synapse"
if [ -d "${SKEL_WALLS}" ]; then
    cp -a "${SKEL_WALLS}/." /usr/share/wallpapers/Synapse/
    # Also expose as /usr/share/backgrounds/ for compatibility
    [ -f "${SKEL_WALLS}/synapse_dark.png" ] && \
        cp -a "${SKEL_WALLS}/synapse_dark.png" /usr/share/backgrounds/synapse-linux-dark.png
    [ -f "${SKEL_WALLS}/synapse_bright.jpg" ] && \
        cp -a "${SKEL_WALLS}/synapse_bright.jpg" /usr/share/backgrounds/synapse-linux-bright.jpg
fi
install -d -m 0755 /usr/share/wallpapers/Gnome
for gnome_wall in "$skel_dir/.local/share/wallpapers/Gnome"/* "$source/skel-config/.local/share/wallpapers/Gnome"/*; do
    [ -f "$gnome_wall" ] && cp -n "$gnome_wall" /usr/share/wallpapers/Gnome/ 2>/dev/null || true
done

# Expose standalone look-and-feel wallpapers under their /usr/share/backgrounds
# paths as well as in the user's wallpaper directory.
for wallpaper_dir in "$skel_dir/.local/share/wallpapers" "$source/skel-config/.local/share/wallpapers"; do
    for wallpaper in "$wallpaper_dir"/*.{jpg,jpeg,png}; do
        [ -f "$wallpaper" ] && cp -n "$wallpaper" /usr/share/backgrounds/ 2>/dev/null || true
    done
done

# Use the supplied asset for the panel launcher, start menu, os-release and system branding
install -d -m 0755 /usr/share/pixmaps \
                    /usr/share/icons/hicolor/scalable/apps \
                    /usr/share/icons/hicolor/48x48/apps \
                    /usr/share/icons/hicolor/128x128/apps \
                    /usr/share/icons/hicolor/256x256/apps

for src_dir in "$source/branding/synapse" "/etc/calamares/branding/synapse" "/usr/local/share/synapse-installer/calamares/branding/synapse"; do
    if [ -f "$src_dir/synapse-logo.svg" ]; then
        cp -af "$src_dir/synapse-logo.svg" /usr/share/pixmaps/synapse-logo.svg
        cp -af "$src_dir/synapse-logo.svg" /usr/share/pixmaps/synapse-run.svg
        cp -af "$src_dir/synapse-logo.svg" /usr/share/icons/hicolor/scalable/apps/synapse-logo.svg
        cp -af "$src_dir/synapse-logo.svg" /usr/share/icons/hicolor/scalable/apps/synapse-run.svg
        cp -af "$src_dir/synapse-logo.svg" /usr/share/icons/hicolor/scalable/apps/start-here.svg
        cp -af "$src_dir/synapse-logo.svg" /usr/share/icons/hicolor/scalable/apps/distributor-logo.svg
        cp -af "$src_dir/synapse-logo.svg" /usr/share/icons/hicolor/scalable/apps/distributor-logo-synapse.svg
    fi
    if [ -f "$src_dir/synapse-logo.png" ]; then
        cp -af "$src_dir/synapse-logo.png" /usr/share/pixmaps/synapse-logo.png
        cp -af "$src_dir/synapse-logo.png" /usr/share/pixmaps/synapse-run.png
        cp -af "$src_dir/synapse-logo.png" /usr/share/icons/hicolor/256x256/apps/synapse-logo.png
        cp -af "$src_dir/synapse-logo.png" /usr/share/icons/hicolor/256x256/apps/start-here.png
        cp -af "$src_dir/synapse-logo.png" /usr/share/icons/hicolor/256x256/apps/distributor-logo.png
        cp -af "$src_dir/synapse-logo.png" /usr/share/icons/hicolor/256x256/apps/distributor-logo-synapse.png
    fi
done

# 7. Plymouth boot screen: Synapse build logo plus UEFI BGRT OEM logo.
# The two-step theme preserves the firmware-provided OEM logo as its background
# and loads Synapse's branding as watermark.png.
# Write config AFTER plymouth package is installed (don't pre-bundle plymouthd.defaults - it conflicts)
mkdir -p /etc/plymouth
cat > /etc/plymouth/plymouthd.conf << 'PLYMOUTHEOF'
[Daemon]
Theme=synapse-bgrt
ShowDelay=0
DeviceTimeout=8
PLYMOUTHEOF

# Ensure Plymouth default Arch logos (arch-logo.png, watermark.png, logo.png) are replaced with Synapse logo
logo_src="/usr/share/plymouth/themes/synapse-bgrt/arch-logo.png"
if [ -f "$logo_src" ]; then
    for dest_dir in /usr/share/plymouth /usr/share/plymouth/themes/bgrt /usr/share/plymouth/themes/spinner /usr/share/plymouth/themes/arch-bgrt /usr/share/plymouth/themes/synapse /usr/share/plymouth/themes/synapse-bgrt; do
        if [ -d "$dest_dir" ]; then
            cp -af "$logo_src" "$dest_dir/arch-logo.png" 2>/dev/null || true
            cp -af "$logo_src" "$dest_dir/watermark.png" 2>/dev/null || true
            cp -af "$logo_src" "$dest_dir/logo.png" 2>/dev/null || true
            cp -af "$logo_src" "$dest_dir/plymouth-logo.png" 2>/dev/null || true
        fi
    done
fi

if command -v plymouth-set-default-theme >/dev/null 2>&1; then
    plymouth-set-default-theme synapse-bgrt -R 2>/dev/null || \
    plymouth-set-default-theme synapse-bgrt 2>/dev/null || true
fi

# 9. Put Plymouth in the live initramfs. The hook must precede archiso so the
# splash starts while the ISO root is being mounted.
if [ -f /etc/mkinitcpio.conf ] && ! grep -qE '^[[:space:]]*HOOKS=\([^)]*\bplymouth\b' /etc/mkinitcpio.conf; then
    sed -i 's/ kms / kms plymouth /' /etc/mkinitcpio.conf
fi

# 10. Configure PipeWire audio for live session & root session fallback
mkdir -p /etc/pipewire/pipewire.conf.d
cat << 'EOF' > /etc/pipewire/pipewire.conf.d/10-root-audio.conf
# Allow PipeWire audio in live environment & root session
context.properties = {
    core.daemon = true
}
EOF

# 11. Ensure mkinitcpio archiso hook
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

# Arch Linux ARM's linux-aarch64 installs /boot/Image and /boot/initramfs-linux.img,
# whereas mkarchiso copies /boot/vmlinuz-* and arm64/grub/grub.cfg boots
# vmlinuz-linux-aarch64 + initramfs-linux-aarch64.img.
if [ "$(uname -m)" = "aarch64" ]; then
    if [ -e /boot/Image ]; then
        cp -fL /boot/Image /boot/vmlinuz-linux-aarch64
    fi
    if [ -e /boot/initramfs-linux.img ]; then
        cp -fL /boot/initramfs-linux.img /boot/initramfs-linux-aarch64.img
    fi
fi

# The live image has an uninitialized machine-id, so systemd would run systemd-firstboot and
# wait for timezone/locale/root-password input on a muted console (shows as a black screen).
# Mask it; the installed system gets a real machine-id from Calamares.
ln -sfn /dev/null /etc/systemd/system/systemd-firstboot.service

# The Arch mirrorlist package ships with every server commented out, so `pacman -Sy` fails with
# "no servers configured for repository" in the live and in the installed system.
# Enable the official geo-redirecting mirror plus one fallback at the top of the list.
if [ -f /etc/pacman.d/mirrorlist ] && ! grep -q '^Server' /etc/pacman.d/mirrorlist; then
    if [ "$(uname -m)" = "aarch64" ]; then
        { printf '%s\n' 'Server = http://mirror.archlinuxarm.org/$arch/$repo' ''; cat /etc/pacman.d/mirrorlist; } > /etc/pacman.d/mirrorlist.new && mv /etc/pacman.d/mirrorlist.new /etc/pacman.d/mirrorlist
    else
        { printf '%s\n' 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch' 'Server = https://mirror.rackspace.com/archlinux/$repo/os/$arch' ''; cat /etc/pacman.d/mirrorlist; } > /etc/pacman.d/mirrorlist.new && mv /etc/pacman.d/mirrorlist.new /etc/pacman.d/mirrorlist
    fi
fi

# 12. Enable desktop services that are meaningful in a live Plasma system.
# Hardware-specific and one-shot units remain disabled deliberately.
install -d -m 0755 /etc/systemd/system/multi-user.target.wants \
                    /etc/systemd/system/graphical.target.wants \
                    /etc/systemd/system/bluetooth.target.wants \
                    /etc/systemd/system/network-online.target.wants
for unit in NetworkManager.service; do
    [ -f "/usr/lib/systemd/system/$unit" ] && ln -sfn "/usr/lib/systemd/system/$unit" "/etc/systemd/system/multi-user.target.wants/$unit"
done
for unit in NetworkManager-wait-online.service; do
    [ -f "/usr/lib/systemd/system/$unit" ] && ln -sfn "/usr/lib/systemd/system/$unit" "/etc/systemd/system/network-online.target.wants/$unit"
done
for unit in bluetooth.service; do
    [ -f "/usr/lib/systemd/system/$unit" ] && ln -sfn "/usr/lib/systemd/system/$unit" "/etc/systemd/system/bluetooth.target.wants/$unit"
done
for unit in upower.service power-profiles-daemon.service; do
    [ -f "/usr/lib/systemd/system/$unit" ] && ln -sfn "/usr/lib/systemd/system/$unit" "/etc/systemd/system/graphical.target.wants/$unit"
done
# Memory protection for low-RAM machines: earlyoom kills hogs before a freeze.
# (zram swap itself is created at boot by zram-generator from zram-generator.conf.)
for unit in earlyoom.service; do
    [ -f "/usr/lib/systemd/system/$unit" ] && ln -sfn "/usr/lib/systemd/system/$unit" "/etc/systemd/system/multi-user.target.wants/$unit"
done
