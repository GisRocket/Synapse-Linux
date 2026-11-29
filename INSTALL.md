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

   # Reuse cached AUR packages without compiling them
   ./build-iso.sh v3 --no-compile

   # Clean old versions from pacman and AUR package caches before building
   ./build-iso.sh v3 --clean-old-packages

   # Remove the project AUR cache without starting a build
   ./build-iso.sh --clean-aur-cache
   ```
   - `--no-compile` reuses cached AUR packages and exits with an error when a required package is not cached.
   - `--clean-old-packages` removes older versions from the system pacman cache, ISO package cache, and cached AUR packages, keeping the newest version of each package before building.
   - `--clean-aur-cache` removes `.cache/synapse-aur` and exits; run it by itself.
   - `build-iso.sh` checks host CPU ISA flags (`v2` requires SSE4.2; `v3` requires AVX2), sets up CachyOS/Chaotic-AUR keyrings & mirrorlists if needed, compiles/caches AUR packages (`paru`, `libpamac-aur`, `pamac-aur`), stages `[local-repo]`, and writes the bootable ISO to `out/Synapse-Linux-*.iso`.
   - When running from a Windows NTFS/9p mount (such as `/mnt/c/...` in WSL), the script automatically stages a Linux-filesystem working copy before running `mkarchiso`.

## 2. Choose the Right ISO Image

Synapse Linux provides three supported architecture targets (see `build-iso.sh` for exact x86-64 ISA checks):

| Build | Kernel & Repositories | Target Hardware |
| :--- | :--- | :--- |
| **`x86_64-v2`** | `linux-zen` + Arch Linux & Chaotic-AUR | Older 64-bit CPUs (2009+) supporting SSE4.2 (`cx16`, `lahf_lm`, `popcnt`, `sse3`, `ssse3`, `sse4_1`, `sse4_2`). |
| **`x86_64-v3`** | `linux-cachyos` + CachyOS `x86_64-v3`, Arch & Chaotic-AUR | Modern 64-bit CPUs (~2013+, Intel Haswell / AMD Excavator and newer) supporting AVX2 (`avx`, `avx2`, `bmi1`, `bmi2`, `f16c`, `fma`, `movbe`, `xsave`, `abm`/`lzcnt`). |
| **`arm64` (`aarch64`)** | `linux-aarch64` + Arch Linux ARM repositories | 64-bit ARM systems with UEFI and GRUB support. See [ARM64 notes](#arm64-image). |

> If you are unsure which CPU tier your machine supports, use `x86_64-v2` (compatible with both older and newer CPUs).

> **Virtual machines:** `x86_64-v3` needs the guest to see AVX2. It was tested in QEMU/KVM (`-cpu host`). VirtualBox
> on a Windows host with Hyper-V active (for example with WSL2 or Windows Sandbox enabled) does not pass AVX2 to the
> guest, and `x86_64-v3` stops with a kernel panic (`Attempted to kill init! exitcode=0x00000004`) right after boot.
> In VirtualBox use `x86_64-v2`; test `x86_64-v3` in QEMU/KVM or on real hardware.

## 3. Minimum Requirements

- **Architecture:** 64-bit x86-64 (`x86_64-v2` or `x86_64-v3`) or 64-bit ARM (`aarch64`), depending on the device and ISO image.
- **Memory (RAM):** Minimum 2 GiB (4 GiB+ recommended). Compressed zram swap (`zram-generator`) and `earlyoom` are preconfigured to prevent freezes under memory pressure.
- **Storage:** Minimum 20 GiB free space (30 GiB+ recommended for automatic partitioning, which includes a 6 GiB `SYNAPSE_RECOVERY` partition).
- **Internet connection:** Optional for base offline installation; required if installing extra online packages in the Software Selection step or building the XFCE Recovery Environment (`SYNAPSE_RECOVERY`).

## 4. Pre-Installation BIOS / UEFI Preparation

Before booting from USB on physical hardware:

1. **Disable Secure Boot** in UEFI/BIOS settings **for the installer**. The live ISO is not signed with Microsoft Secure Boot keys. After installation you can turn Secure Boot back on (see *Secure Boot after installation* below).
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

## Secure Boot after installation (optional)

Synapse can boot with Secure Boot **on** through the Microsoft-signed `shim` (package `shim-signed`) and a
**machine-local MOK key**. The key is created on your computer during installation
(`/var/lib/synapse/mok/MOK.key`, root only) and is never part of the ISO or the repository.

1. Boot the installed system (Secure Boot still off) and run:
   ```
   sudo synapse-secureboot enable
   ```
   It signs GRUB and the kernel, copies `shim` to the EFI partition (Windows Boot Manager is not touched),
   creates a UEFI entry **Synapse Linux (Secure Boot)** and queues your MOK key (you choose a one-time password).
2. Reboot. In the blue **MokManager** screen choose **Enroll MOK -> Continue -> Yes**, type the password.
   If you only see "Security Violation", choose **Enroll key from disk** and pick `SYNAPSE-ENROLL-THIS-KEY.cer`.
3. When the system starts through the new entry, make it the permanent first boot entry with
   `sudo synapse-secureboot default`. Only after that enable Secure Boot in the UEFI settings.
4. After kernel or GRUB updates a pacman hook signs them again. `synapse-secureboot status` shows the state,
   `synapse-secureboot disable` removes the entry.

This needs a UEFI that trusts the Microsoft UEFI CA (most PCs). Back up your BitLocker recovery key before
changing Secure Boot settings on a Windows dual-boot machine.

### Secure Boot: important notes

- **BitLocker (Windows on the same disk):** changing the Secure Boot state changes the measurements BitLocker
  relies on, and Windows will ask for the recovery key. Before turning Secure Boot on or off, run in Windows
  (as administrator): `manage-bde -protectors -disable C: -RebootCount 3`. Keep your recovery key at hand.
- **Firmware:** only 64-bit UEFI is supported. Some Atom tablets have a 32-bit UEFI on a 64-bit CPU: the script
  refuses to continue there. MokManager (the blue key-enrollment screen) does not accept touch input: use a keyboard.
- **Order:** run `sudo synapse-secureboot enable`, reboot once through the new "Synapse Linux (Secure Boot)" entry
  and enroll the key, run `sudo synapse-secureboot default`, and only then turn Secure Boot on in the firmware.
  Turning it on first makes the firmware start the ordinary entry, whose GRUB is signed with your own key only
  ("Security Violation").
- **Recovery (RE) partition:** `enable` and `resign` also sign the RE kernel (`/RECOVERY/boot/vmlinuz-linux`), so the
  RE starts with Secure Boot on. If you update the RE from inside the RE, run `sudo synapse-secureboot resign` from the
  main system afterwards. The first 2026.11.21 images did not sign it; there, sign it once by hand:
  `sudo sbsign --key /var/lib/synapse/mok/MOK.key --cert /var/lib/synapse/mok/MOK.crt --output /RECOVERY/boot/vmlinuz-linux.signed /RECOVERY/boot/vmlinuz-linux && sudo mv /RECOVERY/boot/vmlinuz-linux.signed /RECOVERY/boot/vmlinuz-linux`
- **Not covered:** kernels inside Btrfs snapshots made before `enable` are not signed; with Secure Boot on they will
  not start. The installer image itself starts with Secure Boot turned off.
- **ARM64:** Secure Boot is not provided for the ARM64 image.
- **Mobile broadband:** ModemManager, usb_modeswitch, libqmi and libmbim are installed (4G/5G modems).

### Known limitations and defaults

- **Swap:** the installer creates no disk swap by default (`none`): memory pressure is handled by compressed RAM
  (zram) and `earlyoom`. A swap file can still be chosen manually on the Partitions page.
- **Fallback EFI loader:** the installer no longer writes `EFI/BOOT/BOOTX64.EFI`, so the fallback loader that Windows
  keeps there is never overwritten. On machines without Windows (no `EFI/Microsoft`), the post-install step adds it
  for firmware that ignores NVRAM boot entries. With Secure Boot, that fallback GRUB is not trusted: boot through
  the "Synapse Linux (Secure Boot)" entry.
- **Snapshots in the GRUB menu:** `grub-btrfsd` adds new snapshots to GRUB and needs `inotify-tools`. The first
  2026.11.21 images did not include it (the service fails at every boot); there, run
  `sudo pacman -S inotify-tools && sudo systemctl restart grub-btrfsd`.
- **GRUB updates with Secure Boot:** when `synapse-secureboot enable` was used, a pacman hook rebuilds and re-signs
  the GRUB on the EFI partition after the `grub` package is updated.
- **Recovery (RE) partition:** it starts as root without a password (and without a login screen). It protects against
  accidental use only: anyone with physical access to an unencrypted disk can read it anyway. Use disk encryption
  if that matters.

### ARM64 image (`aarch64`)

- ARM64 (`aarch64`) is a supported Synapse Linux build target. It uses the Arch Linux ARM repositories and the
  `linux-aarch64` kernel package. This target boots with 64-bit UEFI and GRUB; legacy BIOS/Syslinux boot is not
  provided for ARM64.
- The live ISO uses gzip-compressed SquashFS because the Arch Linux ARM kernel does not support mounting a
  zstd-compressed SquashFS image.
- Secure Boot is not supported by the ARM64 image. Mobile broadband packages (ModemManager, `usb_modeswitch`,
  `libqmi`, and `libmbim`) are included.
- ARM device firmware and hardware support can vary by board. Confirm that the device has 64-bit UEFI firmware and
  test the live environment before installing. On devices whose firmware does not retain UEFI boot entries, the
  fallback loader at `EFI/BOOT/BOOTAA64.EFI` may be needed. Recent builds provide a fallback loader when there is no
  `EFI/Microsoft` directory. If an older image lacks it, mount the EFI partition and check the actual folder name
  with `ls EFI` (the installer normally uses `Synapse_Linux`), then run:
  `mkdir -p EFI/BOOT && cp EFI/Synapse_Linux/grubaa64.efi EFI/BOOT/BOOTAA64.EFI`

For build-host requirements and architecture profile details, see [the build profiles guide](build-profiles/README.md).
