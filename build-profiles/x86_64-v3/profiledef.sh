#!/usr/bin/env bash
# Archiso profile definition for Synapse Linux x86_64-v3 (AVX2/BMI2 Optimized)

iso_name="Synapse-Linux-$(date +%Y.%m)-x86_64-v3"
iso_label="SYNAPSE_V3_$(date +%Y%m)"
iso_publisher="Synapse Linux <http://gisrocket.github.io/Synapse-Linux/>"
iso_application="Synapse Linux Live Installer & Rescue Environment (x86_64-v3)"
iso_version="$(date +%Y.%m.%d)"
install_dir="arch"
buildmodes=('iso')
bootmodes=('bios.syslinux' 'uefi.grub')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-processors' "${BUILD_JOBS:-$(nproc)}" '-b' '1M' '-comp' 'zstd' '-Xcompression-level' '15')
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/root"]="0:0:750"
  ["/root/customize_airootfs.sh"]="0:0:755"
  ["/usr/local/bin/synapse-installer"]="0:0:755"
  ["/usr/local/bin/synapse-run"]="0:0:755"
  ["/usr/local/bin/choose-mirror"]="0:0:755"
  ["/usr/local/bin/synapse-select-cachyos-repo"]="0:0:755"
  ["/usr/local/sbin/synapse-zram-pressure"]="0:0:755"
  ["/usr/local/sbin/synapse-secureboot"]="0:0:755"
  ["/usr/local/bin/synapse-control-center"]="0:0:755"
)
