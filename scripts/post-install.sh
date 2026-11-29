#!/bin/bash
# Post-Installation script for Synapse Linux
set -e

echo "[Synapse Installer] Running post-installation configuration..."

# 0. Deploy os-release identification
if [ -f /etc/calamares/installer-assets/airootfs/etc/os-release ]; then
    cp -f /etc/calamares/installer-assets/airootfs/etc/os-release /etc/os-release
    ln -sfn /etc/os-release /usr/lib/os-release 2>/dev/null || true
elif [ -f /usr/local/share/synapse-installer/calamares/installer-assets/airootfs/etc/os-release ]; then
    cp -f /usr/local/share/synapse-installer/calamares/installer-assets/airootfs/etc/os-release /etc/os-release
    ln -sfn /etc/os-release /usr/lib/os-release 2>/dev/null || true
fi

# Run CachyOS hardware detection if available
if command -v chwd >/dev/null 2>&1; then
    echo "[Synapse Installer] Running CachyOS Hardware Detection (chwd)..."
    chwd -a || true
fi

# 1. Deploy OOBE first-boot wizard
CALAMARES_PAYLOAD=/usr/local/share/synapse-installer/calamares
SHUTDOWN_SOURCE="$CALAMARES_PAYLOAD/synapse-shutdown"
# The live account "synapse" is copied from the ISO into the target, so pick the first
# regular user that is NOT the live user (or fall back to synapse if chosen as the username).
FIRST_USER=$(getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 && $1 != "synapse" {print $1; exit}' || true)
[ -n "$FIRST_USER" ] || FIRST_USER=$(getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 {print $1; exit}' || true)
if [ -f "$SHUTDOWN_SOURCE/main.py" ]; then
    install -d -m 0755 /usr/lib/synapse-shutdown /usr/bin /usr/share/applications
    install -m 0755 "$SHUTDOWN_SOURCE/main.py" /usr/lib/synapse-shutdown/main.py
    if [ -d "$SHUTDOWN_SOURCE/kwin-script" ]; then
        rm -rf /usr/lib/synapse-shutdown/kwin-script
        cp -a "$SHUTDOWN_SOURCE/kwin-script" /usr/lib/synapse-shutdown/
    fi
    cat > /usr/bin/synapse-shutdown <<'EOF'
#!/bin/sh
exec /usr/bin/python3 /usr/lib/synapse-shutdown/main.py "$@"
EOF
    chmod 0755 /usr/bin/synapse-shutdown
    cat > /usr/share/applications/synapse-shutdown.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Synapse Shutdown
Name[bg]=Synapse Shutdown
Comment=Choose a system power action
Comment[bg]=Избор на действие за захранването
Exec=synapse-shutdown
Icon=system-shutdown
Terminal=false
Categories=System;
Keywords=shutdown;power;restart;sleep;hibernate;
EOF
fi

# Install bundled Plasma widgets and activate Synapse Shutdown via KWin and D-Bus.
if [ -d "$CALAMARES_PAYLOAD/plasmoids" ]; then
    install -d -m 0755 /usr/share/plasma/plasmoids
    cp -a "$CALAMARES_PAYLOAD/plasmoids/." /usr/share/plasma/plasmoids/
fi
if [ -d "$SHUTDOWN_SOURCE/kwin-script" ]; then
    install -d -m 0755 /usr/share/kwin/scripts/synapse-shutdown
    cp -a "$SHUTDOWN_SOURCE/kwin-script/." /usr/share/kwin/scripts/synapse-shutdown/
    install -d -m 0755 /etc/xdg/autostart
    cat > /etc/xdg/autostart/synapse-shutdown.desktop <<'EOF_SHUTDOWN'
[Desktop Entry]
Type=Application
Name=Synapse Shutdown Service
Exec=/usr/bin/synapse-shutdown --dbus-service
OnlyShowIn=KDE;
X-KDE-autostart-phase=2
NoDisplay=true
EOF_SHUTDOWN
    for config in /etc/skel/.config/kwinrc /etc/xdg/kwinrc; do
        if grep -q '^\[Plugins\]' "$config"; then
            sed -i '/^\[Plugins\]/a synapse-shutdownEnabled=true' "$config"
        else
            printf '\n[Plugins]\nsynapse-shutdownEnabled=true\n' >> "$config"
        fi
    done
    if [ -n "$FIRST_USER" ] && [ -f "/home/$FIRST_USER/.config/kwinrc" ]; then
        if grep -q '^\[Plugins\]' "/home/$FIRST_USER/.config/kwinrc"; then
            sed -i '/^\[Plugins\]/a synapse-shutdownEnabled=true' "/home/$FIRST_USER/.config/kwinrc"
        else
            printf '\n[Plugins]\nsynapse-shutdownEnabled=true\n' >> "/home/$FIRST_USER/.config/kwinrc"
        fi
    fi
fi
OOBE_SOURCE=/etc/calamares/oobe
[ -f "$OOBE_SOURCE/synapse-oobe.py" ] || OOBE_SOURCE="$CALAMARES_PAYLOAD/oobe"
[ -f "$OOBE_SOURCE/synapse-oobe.py" ] || OOBE_SOURCE=/usr/local/share/synapse-installer/oobe
SKEL_SOURCE=/etc/calamares/skel-config
[ -d "$SKEL_SOURCE" ] || SKEL_SOURCE="$CALAMARES_PAYLOAD/skel-config"

if [ -f "$OOBE_SOURCE/synapse-oobe.py" ] && [ -f "$OOBE_SOURCE/synapse-oobe.desktop" ]; then
    install -d -m 0755 /usr/share/synapse/oobe
    cp -a "$OOBE_SOURCE/." /usr/share/synapse/oobe/
    cp "$OOBE_SOURCE/synapse-oobe.py" /usr/bin/synapse-oobe
    chmod +x /usr/bin/synapse-oobe
    mkdir -p /etc/skel/.config/autostart
    cp "$OOBE_SOURCE/synapse-oobe.desktop" /etc/skel/.config/autostart/
    if [ -f "$OOBE_SOURCE/synapse-oobe.service" ]; then
        cp "$OOBE_SOURCE/synapse-oobe.service" /etc/systemd/system/
        chmod 0644 /etc/systemd/system/synapse-oobe.service
    fi
    if [ -f "$OOBE_SOURCE/synapse-oobe-cleanup" ] && [ -f "$OOBE_SOURCE/synapse-oobe-expire.service" ]; then
        install -m 0755 "$OOBE_SOURCE/synapse-oobe-cleanup" /usr/local/sbin/synapse-oobe-cleanup
        install -m 0644 "$OOBE_SOURCE/synapse-oobe-expire.service" /etc/systemd/system/synapse-oobe-expire.service
        systemctl enable synapse-oobe-expire.service
    fi
    touch /etc/synapse-installed
fi

# 2. Deploy user configurations to /etc/skel
if [ -d "$SKEL_SOURCE" ]; then
    # The account is created before this script runs; overwrite only its
    # factory defaults so every fresh install receives the Synapse panel,
    # wallpaper, logo and Meta+R binding.
    cp -a "$SKEL_SOURCE/." /etc/skel/
fi

# KZones is supplied by the repository package. Only install the user's
# layouts/settings; never overwrite the package files with a bundled copy.
if [ -f /etc/skel/.config/kwinrc ]; then
    install -d -m 0755 /etc/xdg
    cp -a /etc/skel/.config/kwinrc /etc/xdg/kwinrc
fi

# Ensure OS logo icons are present in hicolor icon theme for taskbar start menu and os-release
install -d -m 0755 /usr/share/pixmaps \
                    /usr/share/icons/hicolor/scalable/apps \
                    /usr/share/icons/hicolor/256x256/apps

for branding_dir in "/etc/calamares/branding/synapse" "/usr/local/share/synapse-installer/calamares/branding/synapse"; do
    if [ -f "$branding_dir/synapse-logo.svg" ]; then
        cp -af "$branding_dir/synapse-logo.svg" /usr/share/pixmaps/synapse-logo.svg
        cp -af "$branding_dir/synapse-logo.svg" /usr/share/pixmaps/synapse-run.svg
        cp -af "$branding_dir/synapse-logo.svg" /usr/share/icons/hicolor/scalable/apps/synapse-logo.svg
        cp -af "$branding_dir/synapse-logo.svg" /usr/share/icons/hicolor/scalable/apps/synapse-run.svg
        cp -af "$branding_dir/synapse-logo.svg" /usr/share/icons/hicolor/scalable/apps/start-here.svg
        cp -af "$branding_dir/synapse-logo.svg" /usr/share/icons/hicolor/scalable/apps/distributor-logo.svg
        cp -af "$branding_dir/synapse-logo.svg" /usr/share/icons/hicolor/scalable/apps/distributor-logo-synapse.svg
    fi
    if [ -f "$branding_dir/synapse-logo.png" ]; then
        cp -af "$branding_dir/synapse-logo.png" /usr/share/pixmaps/synapse-logo.png
        cp -af "$branding_dir/synapse-logo.png" /usr/share/pixmaps/synapse-run.png
        cp -af "$branding_dir/synapse-logo.png" /usr/share/icons/hicolor/256x256/apps/synapse-logo.png
        cp -af "$branding_dir/synapse-logo.png" /usr/share/icons/hicolor/256x256/apps/start-here.png
        cp -af "$branding_dir/synapse-logo.png" /usr/share/icons/hicolor/256x256/apps/distributor-logo.png
        cp -af "$branding_dir/synapse-logo.png" /usr/share/icons/hicolor/256x256/apps/distributor-logo-synapse.png
    fi
done

# Copy user dotfiles to existing user home if user was created
# The live account "synapse" is copied from the ISO into the target, so pick the first
# regular user that is NOT the live user (or fall back to synapse if chosen as the username).
FIRST_USER=$(getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 && $1 != "synapse" {print $1; exit}' || true)
[ -n "$FIRST_USER" ] || FIRST_USER=$(getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 {print $1; exit}' || true)
if [ -n "$FIRST_USER" ] && [ -d "/home/$FIRST_USER" ]; then
    install -d -m 0700 -o "$FIRST_USER" "/home/$FIRST_USER/.cache/calamares"
    cp -a /etc/skel/. "/home/$FIRST_USER/"
    if [ -f "$OOBE_SOURCE/synapse-oobe.desktop" ]; then
        install -d -m 0755 "/home/$FIRST_USER/.config/autostart"
        cp -f "$OOBE_SOURCE/synapse-oobe.desktop" "/home/$FIRST_USER/.config/autostart/"
    fi
    chown -R "$FIRST_USER:$FIRST_USER" "/home/$FIRST_USER" 2>/dev/null || true
    usermod -a -G input "$FIRST_USER" 2>/dev/null || true
fi

# 2b. The installed system uses normal sudo rules: wheel members must enter their
# password. Remove the passwordless rules that exist only for the live session.
mkdir -p /etc/sudoers.d
rm -f /etc/sudoers.d/10-live* /etc/sudoers.d/10-synapse-nopasswd
# Safety net: no passwordless rule may survive on the installed system.
grep -lsE 'NOPASSWD' /etc/sudoers.d/* 2>/dev/null | xargs -r rm -f
rm -f /etc/polkit-1/rules.d/49-synapse-calamares.rules
# Calamares' users module normally adds the wheel rule; make sure one exists.
if ! grep -qs '^%wheel' /etc/sudoers /etc/sudoers.d/* 2>/dev/null; then
    printf '%%wheel ALL=(ALL:ALL) ALL\n' > /etc/sudoers.d/10-wheel
    chmod 0440 /etc/sudoers.d/10-wheel
fi
# Stop the live-session setup service and delete the passwordless live account.
systemctl disable synapse-live-setup.service 2>/dev/null || true
rm -f /etc/systemd/system/graphical.target.wants/synapse-live-setup.service
if [ -n "$FIRST_USER" ] && [ "$FIRST_USER" != "synapse" ] && id synapse >/dev/null 2>&1; then
    userdel -r synapse 2>/dev/null || true
fi

# Do not alter passwords here. The live account is passwordless by design,
# but the installed account's password is chosen in Calamares and must remain
# intact. Root remains locked unless the user explicitly configures it.

# 3. Remove live-session Calamares autostart, desktop shortcut, and live-theme hook.
rm -f /root/.config/autostart/calamares.desktop 2>/dev/null || true
rm -f /etc/xdg/autostart/calamares.desktop /etc/xdg/autostart/synapse-live-theme.desktop 2>/dev/null || true
rm -f /etc/skel/Desktop/calamares.desktop /etc/skel/Desktop/synapse-installer.desktop 2>/dev/null || true
if [ -n "$FIRST_USER" ]; then
    rm -f "/home/$FIRST_USER/Desktop/calamares.desktop" "/home/$FIRST_USER/Desktop/synapse-installer.desktop" 2>/dev/null || true
fi

# 3a. Install the KDE GUI for fingerprint and IR face enrollment.
BIOMETRIC_PAYLOAD="/usr/local/share/synapse-installer/calamares/scripts"
if [ -f "$BIOMETRIC_PAYLOAD/synapse-biometric-settings" ]; then
    install -m 0755 "$BIOMETRIC_PAYLOAD/synapse-biometric-settings" \
        /usr/local/bin/synapse-biometric-settings
fi
if [ -f "$BIOMETRIC_PAYLOAD/synapse-biometric-settings.desktop" ]; then
    install -m 0644 "$BIOMETRIC_PAYLOAD/synapse-biometric-settings.desktop" \
        /usr/share/applications/synapse-biometric-settings.desktop
fi
if [ -f "$BIOMETRIC_PAYLOAD/synapse-audio-autoconfig" ]; then
    install -m 0755 "$BIOMETRIC_PAYLOAD/synapse-audio-autoconfig" \
        /usr/local/bin/synapse-audio-autoconfig
fi
if [ -f "$BIOMETRIC_PAYLOAD/synapse-audio-autoconfig.service" ]; then
    install -d -m 0755 /etc/systemd/user /etc/systemd/user/default.target.wants
    install -m 0644 "$BIOMETRIC_PAYLOAD/synapse-audio-autoconfig.service" \
        /etc/systemd/user/synapse-audio-autoconfig.service
    ln -sfn /etc/systemd/user/synapse-audio-autoconfig.service \
        /etc/systemd/user/default.target.wants/synapse-audio-autoconfig.service
fi

# 3b. OOBE is intentionally a per-user Plasma autostart entry. Do not enable
# the legacy root/display system service: it cannot reliably access Wayland.
systemctl disable --now synapse-oobe.service 2>/dev/null || true

# 4. Configure Plymouth: Synapse build logo over the UEFI BGRT OEM logo.
if [ -x /usr/local/sbin/synapse-fix-boost-python ]; then
    /usr/local/sbin/synapse-fix-boost-python || true
fi
# Rewrite kernel images non-sparsely so Btrfs trailing zero holes do not trigger
# GRUB "premature end of file" errors on EFI boot.
cp --sparse=never -f /usr/lib/modules/*cachyos*/vmlinuz /boot/vmlinuz-linux-cachyos 2>/dev/null || true
cp --sparse=never -f /usr/lib/modules/*zen*/vmlinuz /boot/vmlinuz-linux-zen 2>/dev/null || true
cp --sparse=never -f /usr/lib/modules/*arch*/vmlinuz /boot/vmlinuz-linux 2>/dev/null || true
for kimg in /boot/vmlinuz-* /boot/Image; do
    [ -f "$kimg" ] || continue
    cp --sparse=never -f "$kimg" "${kimg}.tmp" && mv -f "${kimg}.tmp" "$kimg" || true
done

if [ -f /etc/mkinitcpio.conf ]; then
    # The live ISO needs these hooks, but an installed system does not.
    sed -i '/^HOOKS=/s/\<archiso_loop_mnt\>//g; /^HOOKS=/s/\<archiso\>//g' /etc/mkinitcpio.conf
fi
if command -v plymouth-set-default-theme > /dev/null 2>&1; then
    # Ensure the plymouth hook is in mkinitcpio.conf
    if ! grep -qE '^[[:space:]]*HOOKS=\([^)]*\bplymouth\b' /etc/mkinitcpio.conf 2>/dev/null; then
        # Insert after kms if present, otherwise after udev
        if grep -q ' kms ' /etc/mkinitcpio.conf; then
            sed -i 's/ kms / kms plymouth /' /etc/mkinitcpio.conf
        else
            sed -i 's/\budev\b/udev plymouth/' /etc/mkinitcpio.conf
        fi
    fi
    # Remove any conflicting sd-plymouth hook
    sed -i 's/ sd-plymouth / plymouth /g' /etc/mkinitcpio.conf 2>/dev/null || true
    # Set the Synapse theme and rebuild the initramfs
    plymouth-set-default-theme synapse-bgrt -R 2>/dev/null || \
    plymouth-set-default-theme synapse-bgrt 2>/dev/null || true
    # Rebuild initramfs to embed the plymouth hook (critical for boot splash)
    if command -v mkinitcpio > /dev/null 2>&1; then
        echo "[Synapse Installer] Rebuilding initramfs with Plymouth hook..."
        mkinitcpio -P
    fi
fi

# 5. Install and configure the packaged SDDM with the official Breeze theme.
mkdir -p /etc/sddm.conf.d

cat << EOF > /etc/sddm.conf.d/kde_settings.conf
[Theme]
Current=breeze
Background=/usr/share/backgrounds/synapse-linux-dark.png
CursorTheme=Breeze_Light
Font=Noto Sans,10,-1,0,400,0,0,0,0,0,0,0,0,0,0,1,,0,0

[General]
HideUsers=false
EOF

# Hand the graphical boot to SDDM and automatically start the account created
# by Calamares.
if [ -n "$FIRST_USER" ]; then
    cat > /etc/sddm.conf.d/autologin.conf <<EOF
[Autologin]
User=$FIRST_USER
Session=plasma.desktop
Relogin=false
EOF
fi

# Wait for Plymouth and graphics device discovery before SDDM claims the first
# VT. Some drivers finish registering their DRM devices after SDDM would start.
mkdir -p /etc/systemd/system/sddm.service.d
cat > /etc/systemd/system/sddm.service.d/graphics-handoff.conf <<'EOF'
[Unit]
Wants=plymouth-quit.service
After=systemd-user-sessions.service systemd-logind.service plymouth-quit.service
EOF
systemctl daemon-reload 2>/dev/null || true
install -d -m 0755 /etc/systemd/system/graphical.target.wants
if [ -f /usr/lib/systemd/system/sddm.service ]; then
    ln -sfn /usr/lib/systemd/system/sddm.service \
        /etc/systemd/system/graphical.target.wants/sddm.service
    ln -sfn /usr/lib/systemd/system/sddm.service \
        /etc/systemd/system/display-manager.service
else
    echo "[Synapse Installer] ERROR: sddm.service is not installed in the target system." >&2
    exit 1
fi
systemctl enable sddm.service 2>/dev/null || true
ln -sfn /usr/lib/systemd/system/graphical.target /etc/systemd/system/default.target

# 6. Deploy wallpapers to system locations
mkdir -p /usr/share/backgrounds
if [ -f /etc/skel/.local/share/wallpapers/synapse-linux-dark.png ]; then
    cp -n /etc/skel/.local/share/wallpapers/synapse-linux-dark.png /usr/share/backgrounds/synapse-linux-dark.png 2>/dev/null || true
fi
if [ -f /etc/skel/.local/share/wallpapers/synapse-linux-light.png ]; then
    cp -n /etc/skel/.local/share/wallpapers/synapse-linux-light.png /usr/share/backgrounds/synapse-linux-light.png 2>/dev/null || true
fi
if [ -f /etc/skel/.local/share/wallpapers/SynapseLinux.png ]; then
    cp -n /etc/skel/.local/share/wallpapers/SynapseLinux.png /usr/share/backgrounds/SynapseLinux.png 2>/dev/null || true
fi
if [ -d /etc/skel/.local/share/wallpapers/Synapse ]; then
    install -d -m 0755 /usr/share/wallpapers/Synapse
    cp -rn /etc/skel/.local/share/wallpapers/Synapse/. /usr/share/wallpapers/Synapse/ 2>/dev/null || true
fi
for wallpaper in /etc/skel/.local/share/wallpapers/*.{jpg,jpeg,png}; do
    [ -f "$wallpaper" ] && cp -n "$wallpaper" /usr/share/backgrounds/ 2>/dev/null || true
done

# 7. Deploy color schemes to system locations
mkdir -p /usr/share/color-schemes
if [ -f /etc/skel/.local/share/color-schemes/SynapseDark.colors ]; then
        cp -f /etc/skel/.local/share/color-schemes/SynapseDark.colors /usr/share/color-schemes/SynapseDark.colors
fi
if [ -f /etc/skel/.local/share/color-schemes/SynapseLight.colors ]; then
    cp -n /usr/share/color-schemes/BreezeLight.colors /usr/share/color-schemes/SynapseLight.colors 2>/dev/null || true
fi

# 8. Deploy Plasma look-and-feel themes globally.  Plasma deliberately does
# not run first-start layout scripts from a user's home directory, so Synapse
# Dark must exist in the global package path before the first login.
mkdir -p /usr/share/plasma/look-and-feel /usr/share/plasma/desktoptheme /usr/share/icons /usr/share/wallpapers /etc/X11/xorg.conf.d /etc/xdg
for theme in Synapse-Dark Synapse-Light synapse synapse-light Gnome-Dark Gnome-Light Glassy\ Dark Glassy\ Light Glassy_Dark Glassy_Light Glassy-dark Glassy-Light \
    "Longhorn - Slate Blue" "Longhorn - Slate Light" Ubuntu-Light Ubuntu-Dark \
    "WinXP-Luna (Light)" "WinXP-Zune (Dark)" WinXP-Homestead; do
    if [ -d "/etc/skel/.local/share/plasma/look-and-feel/$theme" ]; then
        cp -a "/etc/skel/.local/share/plasma/look-and-feel/$theme" /usr/share/plasma/look-and-feel/
    fi
done
if [ -d /usr/share/plasma/look-and-feel/Synapse-Dark ]; then
    ln -sfn Synapse-Dark /usr/share/plasma/look-and-feel/synapse-dark
elif [ -d /usr/share/plasma/look-and-feel/synapse ]; then
    ln -sfn synapse /usr/share/plasma/look-and-feel/synapse-dark
fi

# Deploy Plasma desktop themes globally (WhiteSur, Blur-Glassy, etc.)
if [ -d "/etc/skel/.local/share/plasma/desktoptheme" ]; then
    cp -rn /etc/skel/.local/share/plasma/desktoptheme/. /usr/share/plasma/desktoptheme/ 2>/dev/null || true
fi

# Deploy wallpapers bundled with the legacy Look-and-Feel themes.
if [ -d "/etc/skel/.local/share/wallpapers/Synapse-Legacy" ]; then
    cp -rn /etc/skel/.local/share/wallpapers/Synapse-Legacy /usr/share/wallpapers/ 2>/dev/null || true
fi

# GNOME look-and-feel dependencies bundled with the installer.
if [ -d "/etc/skel/.local/share/plasma/plasmoids" ]; then
    mkdir -p /usr/share/plasma/plasmoids
    cp -rn /etc/skel/.local/share/plasma/plasmoids/. /usr/share/plasma/plasmoids/ 2>/dev/null || true
fi
if [ -d "/etc/skel/.config/Kvantum" ]; then
    mkdir -p /usr/share/Kvantum
    cp -rn /etc/skel/.config/Kvantum/. /usr/share/Kvantum/ 2>/dev/null || true
fi
if [ -d "/etc/skel/.local/share/color-schemes" ]; then
    mkdir -p /usr/share/color-schemes
    cp -n /etc/skel/.local/share/color-schemes/KvGnome*.colors /usr/share/color-schemes/ 2>/dev/null || true
fi
if [ -d "/etc/skel/.local/share/wallpapers/Gnome" ]; then
    mkdir -p /usr/share/wallpapers/Gnome
    cp -n /etc/skel/.local/share/wallpapers/Gnome/* /usr/share/wallpapers/Gnome/ 2>/dev/null || true
fi

# Deploy Klassy and Klassy-dark icon themes globally
if [ -d "/etc/skel/.local/share/icons" ]; then
    cp -rn /etc/skel/.local/share/icons/. /usr/share/icons/ 2>/dev/null || true
fi

# Deploy touchpad tap-to-click & natural scroll X11 configuration
cat << 'EOF' > /etc/X11/xorg.conf.d/40-touchpad.conf
Section "InputClass"
    Identifier "touchpad"
    Driver "libinput"
    MatchIsTouchpad "on"
    Option "Tapping" "on"
    Option "NaturalScrolling" "true"
    Option "ClickMethod" "clickfinger"
    Option "TappingButtonMap" "lrm"
    Option "DisableWhileTyping" "true"
    Option "HorizontalScrolling" "true"
EndSection
EOF

# 9. Deploy Klassy windeco presets
mkdir -p /usr/share/klassy/windecopresets /etc/xdg/klassy
if [ -f /etc/skel/.config/klassy/windecopresetsrc ]; then
    cp -f /etc/skel/.config/klassy/windecopresetsrc /usr/share/klassy/windecopresets/SynapsePresets.rc 2>/dev/null || true
    cp -f /etc/skel/.config/klassy/windecopresetsrc /etc/xdg/klassy/windecopresetsrc 2>/dev/null || true
fi
if [ -f /etc/skel/.config/klassy/klassyrc ]; then
    cp -f /etc/skel/.config/klassy/klassyrc /etc/xdg/klassy/klassyrc 2>/dev/null || true
fi

# 10. Set Klassy as default widget style and apply Synapse Dark theme defaults
mkdir -p /etc/skel/.config /etc/skel/.config/autostart /etc/xdg
cat << 'EOF' > /etc/skel/.config/kdeglobals
[General]
ColorScheme=BreezeDark
Name=Synapse Dark
widgetStyle=klassy
LookAndFeelPackage=Synapse-Dark

[Icons]
Theme=breeze-dark

[KDE]
LookAndFeelPackage=Synapse-Dark
widgetStyle=klassy
AnimateMenu=true
Font=Noto Sans,10,-1,0,400,0,0,0,0,0,0,0,0,0,0,1,,0,0
Fixed=Noto Sans Mono,10,-1,0,400,0,0,0,0,0,0,0,0,0,0,1,,0,0
FontChooser=modern
SmallFont=Noto Sans,8,-1,0,400,0,0,0,0,0,0,0,0,0,0,1,,0,0

[Keyboard]
AutoRepeatRate=16
AutoRepeatSustain=33
RepeatRate=16
RepeatSustain=33

[Mouse]
wheelScrollLines=3

[WM]
activeBackground=54,56,62
inactiveBackground=44,46,52
EOF

cat << 'EOF' > /etc/skel/.config/plasmarc
[Theme]
name=breeze-dark
wallpaper=/usr/share/backgrounds/synapse-linux-dark.png

[Colors]
Colors=BreezeDark
EOF

cat << 'EOF' > /etc/skel/.config/baloofilerc
[Basic Settings]
Indexing-Enabled=false
EOF

if [ -n "$FIRST_USER" ] && [ -d "/home/$FIRST_USER/.config" ]; then
    cp -af /etc/skel/.config/kdeglobals "/home/$FIRST_USER/.config/"
    cp -af /etc/skel/.config/plasmarc "/home/$FIRST_USER/.config/"
    cp -af /etc/skel/.config/baloofilerc "/home/$FIRST_USER/.config/"
    mkdir -p "/home/$FIRST_USER/.config/autostart"
    cp -af /etc/skel/.config/autostart/. "/home/$FIRST_USER/.config/autostart/"
    chown -R "$FIRST_USER:$FIRST_USER" "/home/$FIRST_USER/.config" 2>/dev/null || true
fi

cat << 'EOF' > /etc/skel/.config/klassy/klassyrc
[Global]
LookAndFeelSet=synapse
RefreshedConfig=6.5.3

[Style]
FrameCustomCornerRadius=8
MenuOpacity=41

[TitleBarOpacity]
ActiveTitleBarOpacity=65
InactiveTitleBarOpacity=60

[Windeco]
AnimationsSpeedRelativeSystem=4
ButtonIconStyle=StyleTraditional
WindowCornerRadius=7
EOF

# 11. Keep the shipped KWin profile intact. It includes the user's KZones
# layouts and bindings; replacing this file here would silently remove them.
if [ ! -f /etc/skel/.config/kwinrc ]; then
cat << 'EOF' > /etc/skel/.config/kwinrc
[Compositing]
GLTextureFilter=1
MaxFPS=60
RenderRate=60
RenderingBackend=OpenGL
# Animation speed: step 6/7 (0.5 = half speed, just before "instant" at 0)
AnimationDurationFactor=0.5

[Desktops]
Id_1=ddfa92d5-62ba-4320-8858-63199720484b
Number=1
Rows=1

[Effect-better-blur-dx]
BlurStrength=9
NoiseStrength=17
RefractionCornerRadius=33
RefractionMode=1
RefractionNormalPow=4
RefractionStrength=19

[Effect-blur]
BlurStrength=6
NoiseStrength=4
Saturation=175

[Effect-trackmouse]
Meta=false

[Plugins]
better_blur_dxEnabled=false
blurEnabled=true
fadedesktopEnabled=false
kzonesEnabled=true
mousetilerEnabled=false
slideEnabled=false
touchpointsEnabled=true

[Xwayland]
Scale=1.3

[Gestures]
TouchpadPinch=true
TouchpadSwipe=true

[Touchscreen]
TouchscreenPinch=true
TouchscreenSwipe=true
EOF
fi

# 12. Enable System Services
systemctl enable sddm.service || true
systemctl enable NetworkManager.service || true
systemctl enable NetworkManager-wait-online.service || true
systemctl enable ModemManager.service || true
systemctl enable bluetooth.service || true
systemctl enable upower.service || true
systemctl enable power-profiles-daemon.service || true
systemctl enable synapse-zram-pressure.timer || true
# Kill memory hogs early (browsers first) instead of freezing under pressure.
systemctl enable earlyoom.service || true
# InputActions handles gestures inside KWin on Wayland. Do not start Touchégg
# as a system service, since its X11 gesture recognizer conflicts with KWin.
systemctl disable --now touchegg.service 2>/dev/null || true

# Printing and scanning support (CUPS + SANE)
systemctl enable cups.service 2>/dev/null || systemctl enable cups.socket 2>/dev/null || true
systemctl enable cups-browsed.service 2>/dev/null || true
systemctl enable saned.socket 2>/dev/null || true

# Fingerprint reader daemon
systemctl enable fprintd.service || true

# TPM2 resource manager / Pluton-compatible TPM interface. Pluton devices
# expose the standard TPM2 kernel interface, so the normal tpm2 stack is used.
systemctl enable tpm2-abrmd.service 2>/dev/null || true

# Firmware update daemon (UEFI, touchpad, thunderbolt, audio DSP)
systemctl enable fwupd.service || true

# IIO sensor proxy (auto-rotation, ambient light sensor)
systemctl enable iio-sensor-proxy.service || true

# Ensure tss group exists for TPM2 access (tpm2-tss)
getent group tss >/dev/null 2>&1 || groupadd --system tss || true
# Add first user to tss group for unprivileged TPM2 access
if [ -n "$FIRST_USER" ]; then
    usermod -a -G tss "$FIRST_USER" 2>/dev/null || true
fi

# 13. Deploy and enable kpatch only on systems that have the kpatch utility.
# The utility is not available on every supported architecture (notably ARM).
KPATCH_SVC_SRC=""
for svc_src in "/etc/calamares/installer-assets/airootfs/etc/systemd/system/kpatch.service" \
               "/usr/local/share/synapse-installer/calamares/installer-assets/airootfs/etc/systemd/system/kpatch.service"; do
    if [ -f "$svc_src" ]; then
        KPATCH_SVC_SRC="$svc_src"
        break
    fi
done
if command -v kpatch >/dev/null 2>&1; then
    if [ ! -f "/etc/systemd/system/kpatch.service" ] && [ -n "$KPATCH_SVC_SRC" ]; then
        install -m 0644 "$KPATCH_SVC_SRC" /etc/systemd/system/kpatch.service
    fi
    if [ -f "/etc/systemd/system/kpatch.service" ] || [ -f "/usr/lib/systemd/system/kpatch.service" ]; then
        systemctl enable kpatch.service 2>/dev/null || true
    fi
fi

# 14. Deploy Touchégg configuration and control-center helper
mkdir -p /etc/touchegg /usr/local/bin
if [ -f /etc/skel/.config/touchegg/touchegg.conf ]; then
    cp -f /etc/skel/.config/touchegg/touchegg.conf /etc/touchegg/touchegg.conf 2>/dev/null || true
fi
for src in "/usr/local/share/synapse-installer/calamares/bin/synapse-control-center" "/usr/local/bin/synapse-control-center"; do
    if [ -f "$src" ]; then
        [ "$src" = /usr/local/bin/synapse-control-center ] || cp -f "$src" /usr/local/bin/synapse-control-center
        chmod 0755 /usr/local/bin/synapse-control-center
        break
    fi
done

# 15. Try to install Flex Hub (AUR) for Plasma panel integration
if command -v yay >/dev/null 2>&1; then
    yay -S --noconfirm flex-hub >/dev/null 2>&1 || true
elif command -v paru >/dev/null 2>&1; then
    paru -S --noconfirm flex-hub >/dev/null 2>&1 || true
fi

# Copy global Plasma defaults to /etc/xdg
cp -f /etc/skel/.config/kdeglobals /etc/xdg/kdeglobals 2>/dev/null || true
cp -f /etc/skel/.config/plasmarc /etc/xdg/plasmarc 2>/dev/null || true
cp -f /etc/skel/.config/kglobalshortcutsrc /etc/xdg/kglobalshortcutsrc 2>/dev/null || true
printf 'synapse-dark\n' > /etc/xdg/plasma-lookandfeeltheme

# 16. Configure GRUB splash screen and OS Prober for dual-boot
if [ -f /etc/default/grub ]; then
    echo "[Synapse Installer] Setting GRUB splash screen and enabling OS prober for dual boot..."
    sed -i '/^GRUB_BACKGROUND=/d' /etc/default/grub
    sed -i '/^GRUB_GFXMODE=/d' /etc/default/grub
    sed -i '/^GRUB_GFXPAYLOAD_LINUX=/d' /etc/default/grub
    sed -i '/^GRUB_DISABLE_OS_PROBER=/d' /etc/default/grub
    GRUB_OS_PROBER="true"
    if command -v os-prober >/dev/null 2>&1; then
        GRUB_OS_PROBER="false"
    fi
    cat << EOF >> /etc/default/grub
GRUB_BACKGROUND="/usr/share/backgrounds/synapse-linux-dark.png"
GRUB_GFXMODE="auto"
GRUB_GFXPAYLOAD_LINUX="keep"
GRUB_DISABLE_OS_PROBER="$GRUB_OS_PROBER"
EOF
    # ARM64: linux-aarch64 installs /boot/Image and mkinitcpio writes /boot/initramfs-linux.img. GRUB only
    # looks for initramfs-<kernel file name>.img, so without this the entry has no initrd and the system
    # cannot mount its root file system. The setting survives kernel updates.
    if [ "$(uname -m)" = "aarch64" ] && [ -e /boot/Image ]; then
        sed -i '/^GRUB_EARLY_INITRD_LINUX_CUSTOM=/d' /etc/default/grub
        echo 'GRUB_EARLY_INITRD_LINUX_CUSTOM="initramfs-linux.img"' >> /etc/default/grub
    fi
    if command -v grub-mkconfig >/dev/null 2>&1 && [ -d /boot/grub ]; then
        echo "[Synapse Installer] Regenerating GRUB menu with splash screen and dual-boot OS detection..."
        grub-mkconfig -o /boot/grub/grub.cfg 2>/dev/null || true
    fi
fi

# 17. Deploy PipeWire / WirePlumber multi-channel audio configuration
echo "[Synapse Installer] Deploying Synapse audio configuration (Dolby Vision, DTS, multi-speaker, multi-mic)..."
for AUDIO_SRC_BASE in "/etc/calamares/installer-assets/airootfs" \
                      "/usr/local/share/synapse-installer/calamares/installer-assets/airootfs"; do
    if [ -d "$AUDIO_SRC_BASE/etc/pipewire/pipewire.conf.d" ]; then
        mkdir -p /etc/pipewire/pipewire.conf.d
        cp -f "$AUDIO_SRC_BASE"/etc/pipewire/pipewire.conf.d/*.conf /etc/pipewire/pipewire.conf.d/ 2>/dev/null || true
    fi
    if [ -d "$AUDIO_SRC_BASE/etc/wireplumber/wireplumber.conf.d" ]; then
        mkdir -p /etc/wireplumber/wireplumber.conf.d
        cp -f "$AUDIO_SRC_BASE"/etc/wireplumber/wireplumber.conf.d/*.conf /etc/wireplumber/wireplumber.conf.d/ 2>/dev/null || true
    fi
done

# 17b. AMD ACP multi-speaker initialisation
# Detect whether an AMD ACP / SOF-AMD ALSA card is present.
# acp3x / acp5x / acp6x / acp7x cover the full Ryzen ACP family.
# sof-amd covers Sound Open Firmware managed AMD cards.
AMD_ACP_CARD=""
for card_dir in /proc/asound/card*/; do
    if [ -f "${card_dir}id" ]; then
        card_id=$(cat "${card_dir}id" 2>/dev/null || true)
        if echo "$card_id" | grep -qiE "acp[3567]x|sof.amd|sof_amd|acp_acp"; then
            AMD_ACP_CARD="$card_id"
            break
        fi
    fi
done

if [ -n "$AMD_ACP_CARD" ]; then
    echo "[Synapse Installer] AMD ACP audio card detected: $AMD_ACP_CARD — applying multi-speaker initialisation..."

    # Restore ALSA mixer state so the smart-amp firmware handshake completes
    # and UCM can enumerate the full multi-speaker profile list on first boot.
    # alsactl restore is safe in a chroot (it will just set the mixer state;
    # no actual audio is produced).
    if command -v alsactl >/dev/null 2>&1; then
        alsactl restore 2>/dev/null || true
    fi

    # Ensure the AMD-specific WirePlumber config is in place.
    # (Already copied above; this is a targeted fallback in case the wildcard
    # glob missed the file due to naming differences in future installer versions.)
    for AUDIO_SRC_BASE in "/etc/calamares/installer-assets/airootfs" \
                          "/usr/local/share/synapse-installer/calamares/installer-assets/airootfs"; do
        AMD_WP_SRC="$AUDIO_SRC_BASE/etc/wireplumber/wireplumber.conf.d/30-synapse-amd-audio.conf"
        if [ -f "$AMD_WP_SRC" ]; then
            mkdir -p /etc/wireplumber/wireplumber.conf.d
            cp -f "$AMD_WP_SRC" /etc/wireplumber/wireplumber.conf.d/30-synapse-amd-audio.conf 2>/dev/null || true
            echo "[Synapse Installer] Deployed AMD WirePlumber config: 30-synapse-amd-audio.conf"
            break
        fi
    done
else
    echo "[Synapse Installer] No AMD ACP audio card detected — skipping AMD multi-speaker initialisation."
fi

# 18. Deploy udev rules for fingerprint readers, IR cameras, TPM2, IIO sensors
for UDEV_SRC_BASE in "/etc/calamares/installer-assets/airootfs" \
                     "/usr/local/share/synapse-installer/calamares/installer-assets/airootfs"; do
    if [ -d "$UDEV_SRC_BASE/etc/udev/rules.d" ]; then
        mkdir -p /etc/udev/rules.d
        cp -f "$UDEV_SRC_BASE"/etc/udev/rules.d/70-synapse-biometric.rules /etc/udev/rules.d/ 2>/dev/null || true
    fi
done
# Reload udev rules if running in a real system (not archiso chroot)
if [ -d /sys/class ]; then
    udevadm control --reload-rules 2>/dev/null || true
    udevadm trigger --subsystem-match=usb --subsystem-match=hid --subsystem-match=tpm 2>/dev/null || true
fi

# 19. Deploy polkit rules for biometric / TPM / fwupd / sensor access
for POLKIT_SRC_BASE in "/etc/calamares/installer-assets/airootfs" \
                       "/usr/local/share/synapse-installer/calamares/installer-assets/airootfs"; do
    if [ -d "$POLKIT_SRC_BASE/etc/polkit-1/rules.d" ]; then
        mkdir -p /etc/polkit-1/rules.d
        cp -f "$POLKIT_SRC_BASE"/etc/polkit-1/rules.d/50-synapse-biometric.rules /etc/polkit-1/rules.d/ 2>/dev/null || true
    fi
done

# 20. Deploy PAM configurations (system-local-login, sddm, sddm-autologin, kde, sudo)
for PAM_SRC_BASE in "/etc/calamares/installer-assets/airootfs" \
                    "/usr/local/share/synapse-installer/calamares/installer-assets/airootfs"; do
    if [ -d "$PAM_SRC_BASE/etc/pam.d" ]; then
        for f in "$PAM_SRC_BASE"/etc/pam.d/*; do
            [ -f "$f" ] && cp -f "$f" /etc/pam.d/ 2>/dev/null || true
        done
    fi
done

# 21. Dual-boot configuration: enable GRUB os-prober and regenerate grub.cfg
if [ -f /etc/default/grub ]; then
    echo "[Synapse Installer] Configuring dual-boot os-prober support in /etc/default/grub..."
    GRUB_OS_PROBER="true"
    if command -v os-prober >/dev/null 2>&1; then
        GRUB_OS_PROBER="false"
    fi
    if grep -q "^GRUB_DISABLE_OS_PROBER=" /etc/default/grub; then
        sed -i "s/^GRUB_DISABLE_OS_PROBER=.*/GRUB_DISABLE_OS_PROBER=$GRUB_OS_PROBER/" /etc/default/grub
    else
        echo "GRUB_DISABLE_OS_PROBER=$GRUB_OS_PROBER" >> /etc/default/grub
    fi
    if grep -q "^GRUB_TIMEOUT=" /etc/default/grub; then
        sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=5/' /etc/default/grub
    else
        echo "GRUB_TIMEOUT=5" >> /etc/default/grub
    fi
    if grep -q "^GRUB_TIMEOUT_STYLE=" /etc/default/grub; then
        sed -i 's/^GRUB_TIMEOUT_STYLE=.*/GRUB_TIMEOUT_STYLE=menu/' /etc/default/grub
    else
        echo "GRUB_TIMEOUT_STYLE=menu" >> /etc/default/grub
    fi
    if command -v os-prober >/dev/null 2>&1 && command -v grub-mkconfig >/dev/null 2>&1 && [ -d /boot/grub ]; then
        grub-mkconfig -o /boot/grub/grub.cfg 2>/dev/null || true
    fi
fi

# 21b. Fallback EFI loader (EFI/BOOT/BOOTX64.EFI, BOOTAA64.EFI on ARM64) for firmware that ignores
# NVRAM boot entries. Calamares does not write it any more (installEFIFallback: false): on a dual-boot
# machine it would overwrite the fallback loader that Windows keeps there. Install it only when that is safe.
case "$(uname -m)" in
    aarch64) GRUB_EFI_NAME=grubaa64.efi; FALLBACK_EFI_NAME=BOOTAA64.EFI ;;
    *)       GRUB_EFI_NAME=grubx64.efi;  FALLBACK_EFI_NAME=BOOTX64.EFI ;;
esac
if [ -d /boot/efi/EFI ] && [ ! -d /boot/efi/EFI/Microsoft ] && [ ! -e "/boot/efi/EFI/BOOT/$FALLBACK_EFI_NAME" ]; then
    for GRUB_EFI in /boot/efi/EFI/*/"$GRUB_EFI_NAME"; do
        [ -f "$GRUB_EFI" ] || continue
        mkdir -p /boot/efi/EFI/BOOT
        cp -f "$GRUB_EFI" "/boot/efi/EFI/BOOT/$FALLBACK_EFI_NAME" || true
        break
    done
fi

# 22. Secure Boot & DKMS module signing configuration
echo "[Synapse Installer] Configuring Secure Boot DKMS framework and MOK support..."

# 22.1 Setup MOK key storage directory
MOK_DIR="/var/lib/synapse/mok"
mkdir -p "$MOK_DIR"
chmod 700 "$MOK_DIR"

# Copy distribution public MOK certificate if present from installer payload
for MOK_SRC in "/etc/calamares/installer-assets/airootfs/etc/ssl/certs/synapse-mok.cer" \
               "/usr/local/share/synapse-installer/calamares/installer-assets/airootfs/etc/ssl/certs/synapse-mok.cer" \
               "/etc/ssl/certs/synapse-mok.cer" \
               "/boot/MOK.cer"; do
    if [ -f "$MOK_SRC" ]; then
        cp -f "$MOK_SRC" /etc/ssl/certs/synapse-mok.cer 2>/dev/null || true
        cp -f "$MOK_SRC" "$MOK_DIR/synapse-mok.cer" 2>/dev/null || true
        break
    fi
done

# If machine doesn't have a local MOK keypair for DKMS signing, generate one automatically
if [ ! -f "$MOK_DIR/MOK.key" ] || [ ! -f "$MOK_DIR/MOK.crt" ]; then
    echo "[Synapse Installer] Generating host-local MOK keypair for DKMS module signing..."
    openssl req -new -x509 -newkey rsa:2048 \
        -keyout "$MOK_DIR/MOK.key" \
        -out "$MOK_DIR/MOK.crt" \
        -nodes -days 3650 \
        -subj "/CN=Synapse Local Host DKMS Key/" 2>/dev/null || true
    if [ -f "$MOK_DIR/MOK.crt" ]; then
        openssl x509 -in "$MOK_DIR/MOK.crt" -outform DER -out "$MOK_DIR/MOK.cer" 2>/dev/null || true
        chmod 600 "$MOK_DIR/MOK.key" 2>/dev/null || true
        chmod 644 "$MOK_DIR/MOK.crt" "$MOK_DIR/MOK.cer" 2>/dev/null || true
    fi
fi

# 22.2 Configure /etc/dkms/framework.conf for automatic module signing
if [ -f "$MOK_DIR/MOK.key" ] && [ -f "$MOK_DIR/MOK.crt" ]; then
    mkdir -p /etc/dkms
    DKMS_CONF="/etc/dkms/framework.conf"
    touch "$DKMS_CONF"
    
    # Update or append signing directives in dkms framework configuration
    grep -q "^sign_file=" "$DKMS_CONF" 2>/dev/null && \
        sed -i 's#^sign_file=.*#sign_file="/usr/lib/modules/$kernelver/build/scripts/sign-file"#' "$DKMS_CONF" || \
        echo 'sign_file="/usr/lib/modules/$kernelver/build/scripts/sign-file"' >> "$DKMS_CONF"

    grep -q "^mok_signing_key=" "$DKMS_CONF" 2>/dev/null && \
        sed -i 's#^mok_signing_key=.*#mok_signing_key="/var/lib/synapse/mok/MOK.key"#' "$DKMS_CONF" || \
        echo 'mok_signing_key="/var/lib/synapse/mok/MOK.key"' >> "$DKMS_CONF"

    grep -q "^mok_certificate=" "$DKMS_CONF" 2>/dev/null && \
        sed -i 's#^mok_certificate=.*#mok_certificate="/var/lib/synapse/mok/MOK.crt"#' "$DKMS_CONF" || \
        echo 'mok_certificate="/var/lib/synapse/mok/MOK.crt"' >> "$DKMS_CONF"

    echo "[Synapse Installer] DKMS module auto-signing successfully configured."
fi

# 22.3 Install systemd service to offer MOK enrollment if needed
cat > /usr/local/bin/synapse-mok-notify <<'EOF_MOK'
#!/bin/bash
# Prompt user to enroll MOK key if Secure Boot is active and key is not enrolled
if command -v mokutil >/dev/null 2>&1; then
    if mokutil --sb-state 2>&1 | grep -q "SecureBoot enabled"; then
        if [ -f /var/lib/synapse/mok/MOK.cer ]; then
            if ! mokutil --test-key /var/lib/synapse/mok/MOK.cer 2>&1 | grep -q "is already enrolled"; then
                echo "[Synapse SecureBoot] System MOK is not yet enrolled in UEFI MOK list."
            fi
        fi
    fi
fi
EOF_MOK
chmod +x /usr/local/bin/synapse-mok-notify 2>/dev/null || true

echo "[Synapse Installer] Post-installation script completed successfully."
