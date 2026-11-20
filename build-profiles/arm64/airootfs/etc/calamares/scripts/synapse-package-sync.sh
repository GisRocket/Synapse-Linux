#!/usr/bin/env bash
# Finish package installation using the ISO's bundled repo when possible.
set -Eeuo pipefail

TARGET_ROOT="${1:-/}"
PACMAN_CONF="${TARGET_ROOT%/}/etc/pacman.conf"
MODE_FILE="${TARGET_ROOT%/}/etc/calamares/install-mode"
INSTALL_MODE="online"
[ ! -r "$MODE_FILE" ] || INSTALL_MODE="$(<"$MODE_FILE")"
[[ "$INSTALL_MODE" == offline ]] || INSTALL_MODE=online

run_target_pacman() {
    if [ "${TARGET_ROOT%/}" = "" ]; then
        pacman "$@"
    else
        arch-chroot "$TARGET_ROOT" pacman "$@"
    fi
}

echo "[synapse-package-sync] mode=$INSTALL_MODE target=$TARGET_ROOT"

if [ -f "$PACMAN_CONF" ]; then
    if ! grep -qE '^[[:space:]]*CacheDir[[:space:]]*=.*synapse-pkgs' "$PACMAN_CONF"; then
        sed -i '/^\[options\]/a CacheDir = /var/cache/pacman/pkg\nCacheDir = /opt/synapse-pkgs' "$PACMAN_CONF"
    fi

    if [ -d "${TARGET_ROOT%/}/opt/synapse-pkgs" ]; then
        # Replace the build workspace's temporary file:// URL with the copy
        # carried inside the ISO and unpacked into the installed root.
        if grep -q '^\[local-repo\]' "$PACMAN_CONF"; then
            awk '
                /^\[local-repo\]/ { in_repo=1; print; next }
                /^\[/ { if (in_repo) { print "SigLevel = Optional TrustAll"; print "Server = file:///opt/synapse-pkgs"; in_repo=0 } }
                !in_repo { print }
                END { if (in_repo) { print "SigLevel = Optional TrustAll"; print "Server = file:///opt/synapse-pkgs" } }
            ' "$PACMAN_CONF" > "${PACMAN_CONF}.synapse"
            mv "${PACMAN_CONF}.synapse" "$PACMAN_CONF"
        elif [ -f "${TARGET_ROOT%/}/opt/synapse-pkgs/local-repo.db" ]; then
            cat >> "$PACMAN_CONF" <<'EOF_REPO'

[local-repo]
SigLevel = Optional TrustAll
Server = file:///opt/synapse-pkgs
EOF_REPO
        fi
    fi
fi

shopt -s nullglob
local_pkgs=("${TARGET_ROOT%/}"/opt/synapse-pkgs/*.pkg.tar.*)
shopt -u nullglob
filtered_pkgs=()
for pkg_file in "${local_pkgs[@]}"; do
    [[ "$pkg_file" == *.sig ]] || filtered_pkgs+=("$pkg_file")
done

if ((${#filtered_pkgs[@]})); then
    if [[ "$INSTALL_MODE" == offline ]]; then
        echo "[synapse-package-sync] Installing bundled packages from the ISO."
        run_target_pacman -U --needed --noconfirm /opt/synapse-pkgs/*.pkg.tar.*
    elif ping -c 1 -W 2 archlinux.org >/dev/null 2>&1 || ping -c 1 -W 2 mirror.archlinuxarm.org >/dev/null 2>&1; then
        echo "[synapse-package-sync] Refreshing repository databases to compare ISO packages."
        run_target_pacman -Sy --noconfirm
        remote_updates=()
        for pkg_file in "${filtered_pkgs[@]}"; do
            pkg_info="$(pacman -Qip "$pkg_file" 2>/dev/null || true)"
            pkg_name="$(awk '$1 == "Name" {print $3; exit}' <<<"$pkg_info")"
            local_ver="$(awk '$1 == "Version" {print $3; exit}' <<<"$pkg_info")"
            [ -n "$pkg_name" ] && [ -n "$local_ver" ] || continue

            remote_ver="$(run_target_pacman -Sl 2>/dev/null \
                | awk -v name="$pkg_name" '$2 == name {print $3}' \
                | sort -uV | tail -n1)"
            if [ -z "$remote_ver" ]; then
                run_target_pacman -U --needed --noconfirm "/opt/synapse-pkgs/$(basename "$pkg_file")"
            elif [ "$(vercmp "$local_ver" "$remote_ver")" -ge 0 ]; then
                echo "[synapse-package-sync] $pkg_name $local_ver matches newest repo version $remote_ver; using ISO copy."
                run_target_pacman -U --needed --noconfirm "/opt/synapse-pkgs/$(basename "$pkg_file")"
            else
                echo "[synapse-package-sync] $pkg_name is newer in repositories ($remote_ver); queueing online upgrade."
                remote_updates+=("$pkg_name")
            fi
        done
        # -Su completes a full upgrade using the refreshed databases, avoiding
        # an unsupported partial upgrade while replacing stale ISO packages.
        run_target_pacman -Su --needed --noconfirm "${remote_updates[@]}"
    else
        echo "[synapse-package-sync] Network unavailable; using bundled packages."
        run_target_pacman -U --needed --noconfirm /opt/synapse-pkgs/*.pkg.tar.*
    fi
fi

echo "[synapse-package-sync] Package sync complete."
