# Synapse Linux Build & Installation Guide

This document covers building the ISO images from source, hardware requirements, firmware preparation, USB creation, clean installation, and Dual Boot setup alongside Windows or another Linux distribution.

## 1. Building the ISO from Source

Synapse Linux ISOs are not stored in Git (`out/` and `work/` are excluded in `.gitignore`). Build them locally on an Arch Linux / CachyOS `x86_64` system (native or WSL2):

1. **Prerequisites:** Install `archiso`, `xorriso`, `git`, `python`, `base-devel` and `devtools` on your build host,
   and the AUR helper `paru` (for example from the AUR package `paru-bin`). The `x86_64-v2` build compiles
   `libpamac-aur` and `pamac-aur` in a clean chroot with `paru` and stops with
   `[ERROR] За Pamac chroot build са необходими paru и devtools` when one of them is missing.
2. **User account:** Run `build-iso.sh` as a **regular user with `sudo` access**, **not** directly as `root` (and without prefixing the whole script with `sudo`), because AUR package builds (`makepkg`) refuse root execution. `build-iso.sh` automatically elevates only the required steps via `sudo`:
   ```bash
   useradd -m -G wheel builder
   echo 'builder ALL=(ALL) NOPASSWD: ALL' | sudo tee /etc/sudoers.d/builder
   ```
3. **Build commands** (from the repository root):
   ```bash
   # Build x86_64-v2 (older 64-bit CPUs, SSE4.2)
   ./build-iso.sh v2

   # Build x86_64-v3 (modern 64-bit CPUs, AVX2; default target)
   ./build-iso.sh v3

   # Optional: limit parallel build jobs
   ./build-iso.sh v2 --jobs 8
   ```
   - `build-iso.sh` checks host CPU ISA flags (`v2` requires SSE4.2; `v3` requires AVX2), sets up CachyOS/Chaotic-AUR keyrings & mirrorlists if needed, compiles/caches AUR packages (`paru`, `libpamac-aur`, `pamac-aur`), stages `[local-repo]`, and writes the bootable ISO to `out/Synapse-Linux-*.iso`.
   - When running from a Windows NTFS/9p mount (such as `/mnt/c/...` in WSL), the script automatically stages a Linux-filesystem working copy before running `mkarchiso`.

## 2. Choose the Right ISO Image

Synapse Linux provides two x86-64 builds (see `build-iso.sh` for exact ISA flag checks):

| Build | Kernel & Repositories | Target Hardware |
| :--- | :--- | :--- |
| **`x86_64-v2`** | `linux-zen` + Arch Linux & Chaotic-AUR | Older 64-bit CPUs (2009+) supporting SSE4.2 (`cx16`, `lahf_lm`, `popcnt`, `sse3`, `ssse3`, `sse4_1`, `sse4_2`). |
| **`x86_64-v3`** | `linux-cachyos` + CachyOS `x86_64-v3`, Arch & Chaotic-AUR | Modern 64-bit CPUs (~2013+, Intel Haswell / AMD Excavator and newer) supporting AVX2 (`avx`, `avx2`, `bmi1`, `bmi2`, `f16c`, `fma`, `movbe`, `xsave`, `abm`/`lzcnt`). |

> If you are unsure which CPU tier your machine supports, use `x86_64-v2` (compatible with both older and newer CPUs).

## 3. Minimum Requirements

- **Architecture:** 64-bit x86-64 (`x86_64-v2` or `x86_64-v3`).
- **Memory (RAM):** Minimum 2 GiB (4 GiB+ recommended). Compressed zram swap (`zram-generator`) and `earlyoom` are preconfigured to prevent freezes under memory pressure.
- **Storage:** Minimum 20 GiB free space (30 GiB+ recommended for automatic partitioning, which includes a 6 GiB `SYNAPSE_RECOVERY` partition).
- **Internet connection:** Optional for base offline installation; required if installing extra online packages in the Software Selection step or building the XFCE Recovery Environment (`SYNAPSE_RECOVERY`).

## 4. Pre-Installation BIOS / UEFI Preparation

Before booting from USB on physical hardware:

1. **Disable Secure Boot** in UEFI/BIOS settings. Standard Arch/Zen/CachyOS kernels and GRUB are not signed with Microsoft Secure Boot keys.
2. **Use UEFI mode** (GPT partition table) on modern systems. Legacy BIOS boot is also supported via Syslinux.
3. **SATA / NVMe Controller Mode:** Prefer **AHCI** (avoid Intel RST/RAID-on mode when possible, as Linux may not detect NVMe drives under RST).

### Additional Preparation for Dual Boot (Windows or Another Linux OS)

If installing alongside an existing operating system:

1. **Windows only — Disable Fast Startup** (*Control Panel -> Power Options -> Choose what the power buttons do -> Uncheck "Turn on fast startup"*). Leaving Fast Startup enabled locks Windows NTFS partitions and can interfere with boot detection.
2. **Disk encryption (BitLocker / LUKS):**
   - Linux/Calamares **cannot shrink a BitLocker-encrypted Windows partition** (`Resize/move failed`). Always shrink an encrypted Windows drive (`C:` or `D:`) from inside Windows first (**`Win + X` -> Disk Management -> Shrink Volume...**, e.g., `60000`–`74000` MB), leaving the new space **Unallocated** (do not format it in Windows).
   - Keep your **BitLocker Recovery Key** handy (from your Microsoft account) before modifying boot entries or disabling Secure Boot, or suspend BitLocker for one reboot before booting Windows from GRUB for the first time.
   - Alternatively, if you have a spare/empty secondary partition (such as an unused `D:` partition with no needed data), you can **Delete** it inside Calamares Manual Partitioning instead of shrinking `C:` (be sure to click **Revert All Changes** first if an unsuccessful shrink was previously queued).
3. **Check EFI System Partition (ESP) size:** Calamares requires an EFI System Partition of **at least `512 MiB`**.
   - Many OEM Windows laptops ship with a `100 MiB` or `200 MiB` Windows EFI partition (`Windows Boot Manager`).
   - Do **not** shrink or format the existing Windows EFI partition. Instead, leave it untouched (**Keep**, with **no** Mount Point), and create a dedicated **`512 MiB` `FAT32`** EFI partition for Synapse Linux inside your unallocated space (see Option B below). UEFI GPT supports multiple EFI partitions cleanly.

## 5. Create a Bootable USB Drive

- **Rufus (Windows):** Select the `.iso` file and your USB drive. When prompted, choose **Write in DD Image mode** (recommended for Arch-based hybrid ISOs so the boot volume label matches).
- **Ventoy / balenaEtcher:** Copy the `.iso` to a Ventoy USB drive or flash directly with balenaEtcher.
- **Linux `dd`:**
  ```bash
  sudo dd bs=4M if=Synapse-Linux-2026.08-x86_64-v3-*.iso of=/dev/sdX status=progress oflag=sync
  ```

## 6. Verify Hardware in Live Mode First

Boot from the USB drive into the Live Plasma session before modifying your disk:

1. Select the default boot entry in GRUB / Syslinux.
2. The live session logs in automatically as `synapse` (passwordless).
3. Test Wi-Fi/Ethernet, audio output, display resolution/brightness, touchpad gestures, and keyboard layout (`bg`/`us`).
4. When ready, launch **Install Synapse Linux** from the desktop or application menu.

## 7. Installation Steps (Calamares)

### Option A: Clean Installation (Formatted / Full Disk)

1. **Welcome & Locale:** Select installer language, region, and time zone.
2. **Keyboard:** Choose your keyboard layout (e.g., Bulgarian phonetic / English US).
3. **Partitions:**
   - Select **Erase disk** to format the target drive cleanly.
   - Default filesystem is **Btrfs** with subvolumes (`/@`, `/@home`, `/@snapshots`, `/@log`, `/@cache`).
   - Automated partitioning creates a 512 MiB `EFI` partition (on UEFI), a 6 GiB `SYNAPSE_RECOVERY` (ext4) partition, and the `root` Btrfs partition.
   - Optional: enable disk encryption (LUKS) or choose an alternative filesystem (`ext4`, `xfs`, `f2fs`) and swap mode (`Swap (file)` by default).
4. **Software Selection:**
   - Mandatory (`🔒`) groups keep Plasma 6, system services, and Btrfs Snapper protection intact.
   - Select or deselect optional apps (browsers, office, multimedia, gaming, dev tools, system utilities).
5. **Users:** Enter your name, username, hostname, and account password.
6. **Summary & Install:** Review the disk layout and click **Install**.
7. **Finish:** Check **Restart now**, click **Done**, and remove the USB drive when prompted.

### Option B: Dual Boot Alongside Windows or Another Linux Distribution

1. In the **Partitions** step, choose **Install alongside** (only if Windows partitions are unencrypted) or **Manual partitioning** (required when Windows uses **BitLocker** or when separating the EFI partition).
2. **Important for Manual Partitioning:**
   - **Never click `New Partition Table`** and never format/delete existing Windows (`NTFS` / `BitLocker` / `Recovery`) partitions unless you intentionally cleared an empty secondary partition (e.g., an unused `D:` partition) for Linux.
   - **EFI System Partition (`/boot/efi`):**
     - If an existing EFI System Partition is **`>= 512 MiB`**, edit it, set Content to **`Keep`** (**do NOT format**), and mount it at **`/boot/efi`** with the `boot` flag.
     - If Windows's EFI System Partition is **smaller than `512 MiB`** (commonly `100 MiB` or `200 MiB`), leave it **completely untouched** (no Mount Point) so Calamares does not warn about size. Instead, from your unallocated space, **Create** a **`512 MiB`** **`fat32`** partition mounted at **`/boot/efi`** with flag **`boot`**.
   - **Root Partition (`/`):** From the remaining unallocated space (`>= 20–30 GiB`), **Create** a **`btrfs`** (or `ext4`) partition and set its Mount Point to **`/`** *(do **not** mount it as `/boot`)*.
   - **Dual Boot Note:** Remember that the automatic 6 GiB `SYNAPSE_RECOVERY` partition is only created in full-disk Erase Disk installs; alongside/manual installs skip it automatically.
3. In **Software Selection**, ensure **`🪟 Поддръжка за Dual Boot (GRUB)` (`os-prober`)** remains checked so GRUB detects Windows Boot Manager across EFI partitions and adds it to the boot menu (`GRUB_TIMEOUT=5`).
4. On reboot, if your laptop firmware still boots directly into Windows, enter BIOS/UEFI Boot Order and move **Synapse Linux** above **Windows Boot Manager**.

## 8. Post-Install & First Boot

- On first boot, the **Synapse Linux First-Boot Setup (OOBE)** wizard lets you review locale, keyboard, network, theme (`Synapse Dark`, `Glassy Dark`, `Synapse Light`, `Glassy Light`), updates, and Btrfs Snapper settings.
- System updates automatically create pre/post Btrfs snapshots via `snap-pac`, bootable directly from GRUB via `grub-btrfs`.
- On automated full-disk installs with network access during installation, GRUB also includes a **Synapse Linux Recovery (XFCE)** boot entry backed by the isolated 6 GiB `SYNAPSE_RECOVERY` partition.
