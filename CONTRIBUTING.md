# Contributing to Synapse Linux

This guide is a map of the repository and explains where to make common changes. For build prerequisites and installation details, see [README.md](README.md) and [INSTALL.md](INSTALL.md).

## Repository map

### Project overview and instructions

- `README.md` — project overview, supported ISO targets, downloads, and a quick build guide.
- `INSTALL.md` — build prerequisites, hardware requirements, USB creation, installation, dual boot, Secure Boot, and known limitations.
- `build-profiles/README.md` — architecture profiles and their boot requirements.
- `HANDOFF.md` — maintainer handoff notes and historical implementation details. Confirm current behavior in the active scripts and configuration before relying on older notes.
- `WEBSITE_BRIEF.md` — self-contained product and design brief for the Synapse Linux website.
- `LICENSE` — project license.

### ISO build system

- `build-iso.sh` — main build entry point. It validates arguments and host CPU support, prepares repositories and dependencies, creates a working copy of the chosen Archiso profile, adds Synapse files and AUR-built packages, runs `mkarchiso`, and checks x86 ISO boot entries.
- `build-profiles/` — the active profiles used by `build-iso.sh`:
  - `x86_64-v2/` — broad-compatibility x86-64 image using the v2 CPU feature level.
  - `x86_64-v3/` — x86-64 image requiring v3 features, including AVX2.
  - `arm64/` — AArch64 image; uses its own package sources and UEFI/GRUB boot flow.
- Inside each profile, `packages.x86_64` or `packages.aarch64` lists packages for that target; `pacman.conf` configures its package repositories; `profiledef.sh` defines Archiso image metadata and file permissions; `airootfs/` contains files installed into the live image; and `grub/`, `syslinux/`, and `efiboot/` contain boot configuration where supported.
- `archiso-profile/` and the root-level `packages.x86_64` are additional/base Archiso profile material. The multi-target build script selects its active ISO profiles from `build-profiles/`.
- `packages/calamares-libs/{x86_64,arm64}/` contains architecture-specific compatibility libraries bundled for Calamares.

Build outputs and caches are generated locally:

- `out/` — finished ISO images.
- `work/` — temporary Archiso build trees.
- `.cache/` — downloaded and built package caches used by the build script.

These directories are ignored by Git. Do not add ISO images, temporary work trees, or local package caches to a change.

### Installer and first-boot setup

- `settings.conf` — top-level Calamares installer configuration, including the module sequence and branding selection.
- `modules/` — Calamares module configuration such as partitioning, locale, users, bootloader, package selection, and post-install commands. `netinstall.yaml` describes online software groups; `packages_offline.conf` describes the offline package set.
- `branding/synapse/` — Calamares branding: product name and links, logo assets, installer stylesheet, wallpaper, and slideshow.
- `installer-assets/airootfs/` — files overlaid into the live system. The path below `airootfs/` mirrors the destination path in the image, for example `etc/`, `usr/local/bin/`, `usr/share/`, and `etc/systemd/` locations.
- `scripts/` — installer and installed-system helpers, including post-install setup, Snapper setup, recovery setup, audio configuration, and biometric settings.
- `oobe/` — first-boot setup application, its desktop entry, and its systemd service.
- `skel-config/` — default user configuration copied into the new user's home directory.

The build script assembles these pieces into the ISO. Calamares settings belong in `settings.conf` and `modules/`; live-system files belong under `installer-assets/airootfs/`; Calamares branding belongs in `branding/synapse/`.

### Desktop tools and appearance

- `Synapse-Run/` — standalone KDE Plasma command launcher, including its source, desktop entry, package recipe, install helper, and project metadata.
- `synapse-shutdown/` — Synapse Shutdown application and its KWin integration.
- `build-profiles/*/airootfs/etc/skel/` — target-specific default desktop settings and look-and-feel assets shipped in each profile. When changing defaults, check whether the same change must be applied to all three architecture profiles.
- `branding/synapse/` — installer-only visual branding. Desktop wallpapers and desktop themes may instead be under `installer-assets/airootfs/` or a profile's `airootfs/etc/skel/`.

### Root-level configuration and maintenance

- `packages.x86_64` — root-level package list associated with the base Archiso material; target ISO package lists live in their respective `build-profiles/<target>/` directories.
- `.gitattributes` — Git line-ending and binary-file rules. Keep shell scripts and system configuration files in the expected Unix format.
- `.gitignore` — generated build output, caches, and local-only files excluded from version control.

## Where to make common changes

| Change | Start here |
| --- | --- |
| Add or remove a package from one ISO | `build-profiles/<target>/packages.x86_64` or `packages.aarch64`. Check whether the package is available in that profile's configured repositories. |
| Add an AUR package or custom package build | `build-iso.sh`. Follow the existing local-repository and architecture-specific build handling; do not assume an AUR package name can be installed directly from `packages.*`. |
| Change package repositories or mirrors | The target profile's `pacman.conf`; host-side mirror/key setup is in `build-iso.sh`. |
| Change boot menu, kernel, or boot assets | The relevant target profile's `grub/`, `syslinux/`, `efiboot/`, and `profiledef.sh`; also check `build-iso.sh` where it adjusts kernel paths. |
| Change Calamares steps or installer behavior | `settings.conf` and the relevant file in `modules/`. |
| Change what Calamares installs offline or online | `modules/packages_offline.conf`, `modules/netinstall.yaml`, and the corresponding target package list if the package must also exist in the live image. |
| Change installer branding or slideshow | `branding/synapse/branding.desc`, `style.qss`, `slideshow.qml`, and the assets in that directory. |
| Add a live-system configuration or service | Add the file under the matching destination path in `installer-assets/airootfs/`; update the appropriate profile or installer step if it needs enabling or installation. |
| Change post-install setup | `scripts/post-install.sh` and the specific helper it invokes, often in `scripts/` or `installer-assets/airootfs/usr/local/bin/`. |
| Change first-boot questions or behavior | `oobe/synapse-oobe.py`, with its desktop entry and service in `oobe/`. |
| Change the default Plasma desktop for new users | `skel-config/` for shared settings, or `build-profiles/<target>/airootfs/etc/skel/` for profile-specific settings. Keep architecture profiles in sync when intended. |
| Change Synapse Run | `Synapse-Run/`; update its package metadata or desktop file when install behavior or app metadata changes. |
| Change Synapse Shutdown | `synapse-shutdown/`; check the build script's payload-copy step and the post-install integration when changing deployed files. |
| Change supported CPU targets or build flow | `build-iso.sh`, `build-profiles/README.md`, `README.md`, and the target-specific profile. Keep documentation consistent with actual checks and configuration. |
| Change end-user installation instructions | `INSTALL.md`; update `README.md` if the quick-start path changes. |

## Build workflow

Builds should run on an up-to-date Arch Linux or CachyOS system as a regular user with `sudo` access. Do not run `build-iso.sh` as root. The build may download packages and compile AUR packages, so it needs an internet connection, substantial free disk space, and time.

```bash
./build-iso.sh v3
./build-iso.sh v2 --jobs 8
./build-iso.sh arm64
./build-iso.sh all
```

The x86-64 targets check CPU features available to the build host, including a virtual machine. ARM64 can be built natively on AArch64 or from x86-64 with QEMU user-mode and AArch64 binfmt support. See `README.md` and `INSTALL.md` for the current prerequisites and detailed limitations.

When changing `build-iso.sh`, keep its comments and user-facing messages in English, preserve quoting and failure handling, and avoid changing build behavior as part of a documentation-only edit. The script can stage a working copy to an ext4 directory when invoked from a 9p mount; make sure newly required source paths are included in that staging list when needed.

## Before submitting a change

1. Keep the change focused and update the relevant documentation when behavior, supported hardware, package selection, or installation steps change.
2. Check that changes to shared desktop or installer settings are applied to every architecture profile that should receive them.
3. Do not commit generated ISO files, build workspaces, caches, temporary logs, or local credentials.
4. Run the checks relevant to the files changed. At minimum, use `bash -n build-iso.sh` after editing the main shell build script. For a full build, follow the host requirements in `README.md` and the relevant target limitations in `INSTALL.md`.
5. For user-facing changes, summarize what changed and how it was checked.

Contributions are subject to the project license in [`LICENSE`](LICENSE). Keep third-party assets and code under their original licenses and preserve any required notices.
