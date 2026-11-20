#!/usr/bin/env bash
# Point the target pacman configuration at the local AUR repository before
# Calamares installs any of the software selected on its package page.
set -Eeuo pipefail

pacman_conf=/etc/pacman.conf
local_repo=/opt/synapse-pkgs
[ -f "$pacman_conf" ] || exit 0

if ! grep -qE '^[[:space:]]*CacheDir[[:space:]]*=.*synapse-pkgs' "$pacman_conf"; then
    sed -i '/^\[options\]/a CacheDir = /var/cache/pacman/pkg\nCacheDir = /opt/synapse-pkgs' "$pacman_conf"
fi

if [ -f "$local_repo/local-repo.db" ]; then
    install -d -m 0755 /var/lib/pacman/sync
    install -m 0644 "$local_repo/local-repo.db" /var/lib/pacman/sync/local-repo.db
    if grep -q '^\[local-repo\]' "$pacman_conf"; then
        awk '
            /^\[local-repo\]/ { in_repo=1; print; next }
            /^\[/ { if (in_repo) { print "SigLevel = Optional TrustAll"; print "Server = file:///opt/synapse-pkgs"; in_repo=0 } }
            !in_repo { print }
            END { if (in_repo) { print "SigLevel = Optional TrustAll"; print "Server = file:///opt/synapse-pkgs" } }
        ' "$pacman_conf" > "${pacman_conf}.synapse"
        mv "${pacman_conf}.synapse" "$pacman_conf"
    else
        cat >> "$pacman_conf" <<'EOF_REPO'

[local-repo]
SigLevel = Optional TrustAll
Server = file:///opt/synapse-pkgs
EOF_REPO
    fi
fi
