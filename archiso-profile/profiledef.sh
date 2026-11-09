#!/usr/bin/env bash
# Archiso profile definition for Synapse Linux Live & Rescue ISO
# System name, boot parameters, and image details

iso_name="Synapse-Linux-Live-Rescue"
iso_label="SYNAPSE_$(date +%Y%m)"
iso_publisher="Synapse Linux <http://gisrocket.github.io/Synapse-Linux/>"
iso_application="Synapse Linux Live Installer & Rescue Environment"
iso_version="$(date +%Y.%m.%d)"
install_dir="arch"
buildmodes=('iso')
bootmodes=('bios.syslinux.mbr' 'bios.syslinux.eltorito' 'uefi-x86_64.grub.esp' 'uefi-x86_64.grub.eltorito')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-b' '1M' '-comp' 'zstd' '-Xcompression-level' '15')
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/root"]="0:0:750"
  ["/usr/local/bin/choose-mirror"]="0:0:755"
  ["/usr/local/bin/Installation_guide"]="0:0:755"
  ["/usr/local/bin/livecd-sound"]="0:0:755"
)
