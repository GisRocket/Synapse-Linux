# Synapse Linux

[![Download Synapse-Linux](https://a.fsdn.com/con/app/sf-download-button)](https://sourceforge.net/projects/synapse-linux/files/latest/download)

[![Download from SourceForge](https://img.shields.io/badge/download-SourceForge-orange?logo=sourceforge)](https://sourceforge.net/p/synapse-linux)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Based on Arch Linux](https://img.shields.io/badge/based%20on-Arch%20Linux-1793D1?logo=arch-linux&logoColor=white)](https://archlinux.org/)
[![Architectures](https://img.shields.io/badge/architecture-x86__64%20%7C%20ARM64-informational)](#supported-builds)

Synapse Linux is an Arch-based desktop distribution featuring KDE Plasma, a Calamares installer, Btrfs snapshots, and an optional recovery environment. Its desktop and keyboard shortcuts are designed to feel familiar to Windows users.

Site: [https://gisrocket.github.io/Synapse-Linux-site/](https://gisrocket.github.io/Synapse-Linux-site/)

Ads and logos: [https://nhsms-my.sharepoint.com/:f:/g/personal/mihailtl_students_npmg_org/IgDx8AnnW0uDT7XBhPxj4IjtAR4BxUu0-sdbqKMatVZqL_c?e=G4liE3](https://nhsms-my.sharepoint.com/:f:/g/personal/mihailtl_students_npmg_org/IgDx8AnnW0uDT7XBhPxj4IjtAR4BxUu0-sdbqKMatVZqL_c?e=G4liE3)

Experimental Arch repository for pacman for kpatch auto building patches and other tweaks: [https://github.com/GisRocket/SUR](https://github.com/GisRocket/SUR)

> **Note:** This repository contains only the ISO build profiles and source assets. ISO images are not committed to Git. Use the SourceForge link below for published images, or build one locally using the instructions below.

## Download

**SourceForge downloads:** [Project files](SOURCEFORGE_PROJECT_URL)

Choose the ISO that matches your device architecture. If checksum files are published with an ISO, verify the download before writing it to a USB drive. Source code is available from this Git repository; clone it with:

```bash
git clone https://github.com/GisRocket/Synapse-Linux.git
cd Synapse-Linux
```

## Supported builds

| Build target | CPU architecture and requirements | Kernel and repositories | Boot support |
| --- | --- | --- | --- |
| `v2` (`x86_64-v2`) | 64-bit x86-64. Requires `cx16`, `lahf_lm`, `popcnt`, `sse3`/`pni`, `ssse3`, `sse4_1`, and `sse4_2`. | `linux-zen`; Arch Linux and Chaotic-AUR packages. | BIOS (Syslinux) and UEFI (GRUB). |
| `v3` (`x86_64-v3`) | 64-bit x86-64. Requires `avx`, `avx2`, `bmi1`, `bmi2`, `f16c`, `fma`, `movbe`, `xsave`, and `abm`/`lzcnt`, as well as the v2 features. | `linux-cachyos`; CachyOS v3, Arch Linux, and Chaotic-AUR packages. | BIOS (Syslinux) and UEFI (GRUB). |
| `arm64` (`aarch64`) | 64-bit ARM processors and devices. | Arch Linux ARM AArch64 repositories; ARM-specific kernel and package builds. | UEFI (GRUB). |

All three are supported build targets. The x86_64 build script checks that its build host exposes the required ISA features, including when running in a VM. For the v3 ISO, the target device or VM must also expose AVX2. ARM64 is a native target for aarch64 build hosts and can also be built from x86_64 using QEMU user-mode emulation and aarch64 binfmt support. ARM hardware varies in UEFI firmware and device support; see [ARM64 notes in INSTALL.md](INSTALL.md#arm64-image) for known image requirements and limitations.

## Build an ISO

### Build host

Use an up-to-date Arch Linux or CachyOS system with an internet connection, several gigabytes of free disk space for downloads, and additional space for the build workspace and ISO. The build script requires a regular user account with `sudo` access; **do not run it as root or with `sudo`**.

Install the main build dependencies:

```bash
sudo pacman -Syu
sudo pacman -S --needed archiso xorriso git python base-devel devtools
```

Install the AUR helper `paru` as well (for example, the [`paru-bin` AUR package](https://aur.archlinux.org/packages/paru-bin)). It is used by the package build steps; the `v2` build also builds Pamac packages in a clean chroot and requires `devtools`.

For an ARM64 build on an x86_64 host, install and configure QEMU user-mode emulation with `aarch64` binfmt support. Alternatively, build on an aarch64 Arch Linux host. ARM64 cross-builds are significantly slower.

### Run the build

Run one of the following commands from the repository root:

```bash
# Modern x86_64 CPUs with AVX2 (default target)
./build-iso.sh v3

# Older/more widely compatible x86_64 CPUs with SSE4.2
./build-iso.sh v2

# ARM64 image
./build-iso.sh arm64

# Build all targets supported by the host/build setup
./build-iso.sh all
```

You can limit parallel build jobs to reduce CPU or memory use:

```bash
./build-iso.sh v2 --jobs 8
```

Build options:

- `--no-compile` reuses cached AUR packages and skips compiling them. The build stops with an error if a required AUR package is missing from the cache.
- `--clean-old-packages` cleans the system pacman cache, ISO package cache, and cached AUR package versions before the build, keeping the newest version of each package.
- `./build-iso.sh --clean-aur-cache` removes `.cache/synapse-aur` and exits without building an ISO.

These options can be combined with a target and `--jobs`. The script configures the required package repositories, downloads and builds packages, and creates the ISO under `out/`. Build files and package caches are kept under `work/` and `.cache/`; these directories are excluded from Git. The first build may take a long time and use substantial disk space.

The script can stage a working copy on a Linux filesystem when the repository is located on a Windows NTFS/WSL mount. Further build details and installation instructions are in [INSTALL.md](INSTALL.md).

## Write the ISO to a USB drive

Use Rufus in **DD Image mode**, balenaEtcher, or Ventoy. On Linux, you can also use `dd` (replace the ISO filename and device with the correct values):

```bash
sudo dd bs=4M if=out/Synapse-Linux-<version>-x86_64-v3.iso of=/dev/sdX status=progress oflag=sync
```

Writing an image erases the selected USB device. Double-check the target device before running the command. For boot options, Secure Boot notes, dual-boot preparation, and the installation walkthrough, see [INSTALL.md](INSTALL.md).

## Project contents

- `build-iso.sh` — multi-target ISO build script.
- `build-profiles/` — Archiso profiles for x86_64-v2, x86_64-v3, and ARM64, with a [profile and architecture guide](build-profiles/README.md).
- `installer-assets/`, `modules/`, `oobe/`, and `scripts/` — installer configuration and Synapse system components.
- `INSTALL.md` — build, download, hardware, USB, and installation guide.

## License

This project is licensed under the [GNU General Public License v3.0](LICENSE).

## Trademark notice

Linux® is the registered trademark of Linus Torvalds in the U.S. and other countries. See the [Linux Foundation trademark information](https://www.linuxfoundation.org/legal/the-linux-mark) for details. Synapse Linux is an independent project.
