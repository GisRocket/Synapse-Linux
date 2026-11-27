# Synapse Linux Build Profiles

This directory contains the Archiso profiles used by [`build-iso.sh`](../build-iso.sh). Each profile defines the target architecture, package repositories, package list, boot configuration, and live image compression.

## Architecture targets

| Script target | Profile directory | Package architecture | CPU requirements | Kernel and package sources | Boot modes |
| --- | --- | --- | --- | --- | --- |
| `v2` | [`x86_64-v2/`](x86_64-v2/) | `x86_64` | x86-64-v2: `cx16`, `lahf_lm`, `popcnt`, `sse3`/`pni`, `ssse3`, `sse4_1`, `sse4_2` | `linux-zen`; Arch Linux and Chaotic-AUR | BIOS via Syslinux; UEFI via GRUB |
| `v3` | [`x86_64-v3/`](x86_64-v3/) | `x86_64` | x86-64-v3: v2 plus `avx`, `avx2`, `bmi1`, `bmi2`, `f16c`, `fma`, `movbe`, `xsave`, `abm`/`lzcnt` | `linux-cachyos`; CachyOS v3, Arch Linux, and Chaotic-AUR | BIOS via Syslinux; UEFI via GRUB |
| `arm64` | [`arm64/`](arm64/) | `aarch64` | 64-bit ARM CPU | `linux-aarch64`; Arch Linux ARM and configured ARM package sources | 64-bit UEFI via GRUB |

The x86-64 feature check examines the build host, including CPU features exposed to a virtual machine. A v3 ISO also needs a target CPU/VM that exposes AVX2. `v2` is the broader-compatibility x86-64 option.

ARM64 is a supported target. Build it natively on an aarch64 host or from x86_64 using QEMU user-mode emulation with aarch64 binfmt configured. Cross-building is slower. The ARM64 profile uses gzip compression for its SquashFS image because the Arch Linux ARM kernel used by the profile cannot mount zstd-compressed SquashFS. Its boot flow requires UEFI and GRUB; BIOS/Syslinux and Secure Boot are not provided by this profile.

## Build commands

From the repository root, run:

```bash
./build-iso.sh v2
./build-iso.sh v3
./build-iso.sh arm64
```

Use `./build-iso.sh --help` to see the supported aliases and job limit options. Build prerequisites and installation instructions are in the [main README](../README.md); hardware preparation and installation guidance are in [INSTALL.md](../INSTALL.md).
