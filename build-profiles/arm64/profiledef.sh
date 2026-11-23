#!/usr/bin/env bash
# Archiso profile definition for Synapse Linux ARM64 (aarch64)

iso_name="Synapse-Linux-$(date +%Y.%m)-arm64"
iso_label="SYNAPSE_ARM64_$(date +%Y%m)"
iso_publisher="Synapse Linux <http://gisrocket.github.io/Synapse-Linux/>"
iso_application="Synapse Linux Live Installer & Rescue Environment (ARM64)"
iso_version="$(date +%Y.%m.%d)"
install_dir="arch"
buildmodes=('iso')
bootmodes=('uefi.grub')
arch="aarch64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
# The Arch Linux ARM kernel is built without CONFIG_SQUASHFS_ZSTD (it supports zlib, lz4, lzo and xz),
# so a zstd image cannot be mounted at boot ("Filesystem uses zstd compression. This is not supported").
airootfs_image_tool_options=('-processors' "${BUILD_JOBS:-$(nproc)}" '-b' '1M' '-comp' 'gzip' '-Xcompression-level' '9')
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/root"]="0:0:750"
  ["/root/customize_airootfs.sh"]="0:0:755"
  ["/usr/local/bin/synapse-installer"]="0:0:755"
  ["/usr/local/bin/synapse-run"]="0:0:755"
  ["/usr/local/bin/choose-mirror"]="0:0:755"
  ["/usr/local/bin/synapse-select-cachyos-repo"]="0:0:755"
  ["/usr/local/sbin/synapse-zram-pressure"]="0:0:755"
  ["/usr/local/bin/synapse-control-center"]="0:0:755"
)
