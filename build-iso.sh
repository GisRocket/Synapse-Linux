#!/bin/bash
# Synapse Linux Multi-Architecture ISO Builder (Bind-Mount Safe & Local)
# Usage: ./build-iso.sh [v3|v2|arm64|all] [-j N|--jobs N] [--no-compile] [--clean-old-packages]
#        ./build-iso.sh --clean-aur-cache
# Build flow: validate the host, prepare repositories and build tools, stage an
# Archiso profile, add Synapse payloads, then create and verify the ISO.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
REAL_BASE_DIR="$SCRIPT_DIR"
MOUNT_POINT=""
AUR_CACHE_DIR="${REAL_BASE_DIR}/.cache/synapse-aur"
SUDO_KEEPALIVE_PID=""
BUILD_JOBS="${BUILD_JOBS:-$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}"
TARGET="v3"
TARGET_SET=0
JOBS_SET=0
NO_COMPILE=0
CLEAN_OLD_PACKAGES=0
CLEAN_AUR_CACHE=0
# MOK certificate search paths can be overridden for CI and custom builds.
MOK_KEYS_DIR="${MOK_KEYS_DIR:-${HOME}/.synapse-keys}"
MOK_BASE_DIR="${MOK_BASE_DIR:-${REAL_BASE_DIR}}"
MOK_CRT_FILE="${MOK_CRT_FILE:-MOK.crt}"
MOK_CER_FILE="${MOK_CER_FILE:-MOK.cer}"

ensure_symlink() {
    local target="$1" link="$2"
    if [ -L "$link" ] && [ "$(readlink -- "$link")" = "$target" ]; then
        return 0
    fi
    if [ -e "$link" ] && [ ! -L "$link" ]; then
        echo "[ERROR] Cannot create symlink: the target path already exists and is not a symlink: $link" >&2
        return 1
    fi
    ln -sfn -- "$target" "$link"
}

require_commands() {
    local missing=() command_name
    for command_name in "$@"; do
        command -v "$command_name" >/dev/null 2>&1 || missing+=("$command_name")
    done
    if ((${#missing[@]})); then
        printf '[ERROR] Required commands are missing: %s\n' "${missing[*]}" >&2
        return 1
    fi
}

# Detect the highest x86-64 ISA level exposed by the running kernel. This checks
# what the host or VM can actually use, rather than the physical CPU model.
detect_x86_64_isa_level() {
    local flags
    if [ "$(uname -m)" != "x86_64" ]; then
        printf 'n/a\n'
        return 0
    fi
    flags="$(awk '/^flags[[:space:]]*:/ { sub(/^[^:]*:[[:space:]]*/, ""); print; exit }' /proc/cpuinfo 2>/dev/null || true)"
    local has_v2=1 has_v3=1 has_v4=1 flag
    for flag in cx16 lahf_lm popcnt ssse3 sse4_1 sse4_2; do
        [[ " ${flags} " == *" ${flag} "* ]] || has_v2=0
    done
    [[ " ${flags} " == *" pni "* || " ${flags} " == *" sse3 "* ]] || has_v2=0
    for flag in avx avx2 bmi1 bmi2 f16c fma movbe xsave; do
        [[ " ${flags} " == *" ${flag} "* ]] || has_v3=0
    done
    [[ " ${flags} " == *" abm "* || " ${flags} " == *" lzcnt "* ]] || has_v3=0
    for flag in avx512f avx512bw avx512cd avx512dq avx512vl; do
        [[ " ${flags} " == *" ${flag} "* ]] || has_v4=0
    done
    if ((has_v2 && has_v3 && has_v4)); then
        printf 'v4\n'
    elif ((has_v2 && has_v3)); then
        printf 'v3\n'
    elif ((has_v2)); then
        printf 'v2\n'
    else
        printf 'baseline\n'
    fi
}

report_host_isa_level() {
    local level v2=no v3=no v4=no
    level="$(detect_x86_64_isa_level)"
    if [ "${level}" = "n/a" ]; then
        echo "[INFO] Host x86-64 ISA: not applicable ($(uname -m))."
    else
        [[ "${level}" =~ ^v[234]$ ]] && v2=yes
        [[ "${level}" =~ ^v[34]$ ]] && v3=yes
        [ "${level}" = "v4" ] && v4=yes
        echo "[INFO] x86-64 ISA check: v2=${v2}, v3=${v3}, v4=${v4}; highest level: ${level}."
    fi
}

require_host_isa_level() {
    local target_level="$1" detected
    detected="$(detect_x86_64_isa_level)"
    if [ "${detected}" = "n/a" ]; then
        echo "[ERROR] Target ${target_level} requires an x86_64 build host." >&2
        return 1
    fi
    if [[ "${target_level}" = "v3" && ! "${detected}" =~ ^v[34]$ ]] || \
       [[ "${target_level}" = "v2" && ! "${detected}" =~ ^v[234]$ ]]; then
        echo "[ERROR] Target x86-64-${target_level} requires a compatible host; detected x86-64-${detected}." >&2
        return 1
    fi
}

show_usage() {
    printf 'Usage: %s [v3|v2|arm64|all] [-j N|--jobs N] [options]\n' "${0##*/}"
    printf '       %s --clean-aur-cache\n' "${0##*/}"
    printf '       Default jobs: %s (override with --jobs or BUILD_JOBS)\n' "$BUILD_JOBS"
    printf '       --no-compile          Reuse cached AUR packages; fail if any required package is missing\n'
    printf '       --clean-old-packages  Clean old versions from pacman and AUR package caches before building\n'
    printf '       --clean-aur-cache     Remove the project AUR cache and exit\n'
}

# Parse the requested target and optional parallel job count before doing any
# privileged setup or downloads.
while (($#)); do
    case "$1" in
        -j|--jobs)
            if (($# < 2)); then
                echo "[ERROR] Option $1 requires a thread count." >&2
                show_usage >&2
                exit 2
            fi
            BUILD_JOBS="$2"
            JOBS_SET=1
            shift 2
            ;;
        --jobs=*)
            BUILD_JOBS="${1#*=}"
            JOBS_SET=1
            shift
            ;;
        --no-compile)
            NO_COMPILE=1
            shift
            ;;
        --clean-old-packages)
            CLEAN_OLD_PACKAGES=1
            shift
            ;;
        --clean-aur-cache)
            CLEAN_AUR_CACHE=1
            shift
            ;;
        -h|--help)
            show_usage
            exit 0
            ;;
        v3|v2|arm64|all|x86_64-v3|x86_64-v2|aarch64)
            if ((TARGET_SET)); then
                echo "[ERROR] More than one build target was specified: $1" >&2
                show_usage >&2
                exit 2
            fi
            TARGET="$1"
            TARGET_SET=1
            shift
            ;;
        *)
            echo "[ERROR] Unknown argument: $1" >&2
            show_usage >&2
            exit 2
            ;;
    esac
done

if [[ ! "$BUILD_JOBS" =~ ^[1-9][0-9]*$ ]]; then
    echo "[ERROR] Thread count must be a positive integer: ${BUILD_JOBS}" >&2
    exit 2
fi

if ((CLEAN_AUR_CACHE)); then
    if ((TARGET_SET || JOBS_SET || NO_COMPILE || CLEAN_OLD_PACKAGES)); then
        echo "[ERROR] --clean-aur-cache must be used by itself." >&2
        show_usage >&2
        exit 2
    fi
    echo "[INFO] Removing project AUR cache at ${AUR_CACHE_DIR}..."
    rm -rf -- "${AUR_CACHE_DIR}"
    if [ "$(df -PT "${REAL_BASE_DIR}" 2>/dev/null | awk 'NR==2 {print $2}')" = "9p" ]; then
        EXT4_STAGE="${SYNAPSE_STAGE_DIR:-/home/builder/synapse/Synapse-Linux-master}"
        if [ -d "${EXT4_STAGE}" ] && [ "${EXT4_STAGE}" != "${REAL_BASE_DIR}" ]; then
            echo "[INFO] Removing staged AUR cache at ${EXT4_STAGE}/.cache/synapse-aur..."
            rm -rf -- "${EXT4_STAGE}/.cache/synapse-aur"
        fi
    fi
    echo "[SUCCESS] Project AUR cache removed."
    exit 0
fi

# makepkg refuses to run as root, and the AUR package builds below call it
# directly. Fail early with a clear message instead of midway through a build.
if [ "$(id -u)" -eq 0 ]; then
    echo "[ERROR] Do not run this script as root. Run it as a normal user with sudo access." >&2
    echo "        Example: useradd -m -G wheel builder && echo 'builder ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/builder" >&2
    exit 1
fi

require_commands sudo mountpoint findmnt python3 mktemp mkdir cp install sed awk df tar pacman xorriso
report_host_isa_level

# Propagate the requested concurrency to Make/CMake based AUR package builds.
export MAKEFLAGS="-j${BUILD_JOBS}"
export CMAKE_BUILD_PARALLEL_LEVEL="$BUILD_JOBS"

latest_cachyos_package_url() {
    local package_name="$1"
    local repo_url="https://mirror.cachyos.org/repo/x86_64/cachyos"
    local filename

    filename="$(curl -fsSL "${repo_url}/" \
        | grep -oE "${package_name}-[0-9][^\"<>/[:space:]]*\\.pkg\\.tar\\.zst" \
        | sort -Vu | tail -n1)" || return 1
    [ -n "${filename}" ] || return 1
    printf '%s/%s\n' "${repo_url}" "${filename}"
}

# Prepare only the repository keyrings and mirrorlists needed by the selected
# x86 target. ARM64 uses its own profile repositories and skips this setup.
ensure_repository_mirrorlists() {
    local target="$1"
    local need_cachyos=0
    local need_chaotic=0
    local mirrorlist
    local package_name
    local package_url
    local -a package_urls=()

    # Chaotic-AUR publishes x86_64 packages and its mirrorlist must never be
    # injected into the aarch64 profile. ARM builds use their own repositories.
    [ "${target}" != "arm64" ] || return 0

    for mirrorlist in /etc/pacman.d/chaotic-mirrorlist; do
        [ -s "${mirrorlist}" ] || need_chaotic=1
    done
    pacman -Qq chaotic-keyring >/dev/null 2>&1 || need_chaotic=1
    if [ "${target}" = "x86_64-v3" ]; then
        for mirrorlist in /etc/pacman.d/cachyos-mirrorlist /etc/pacman.d/cachyos-v3-mirrorlist; do
            [ -s "${mirrorlist}" ] || need_cachyos=1
        done
        pacman -Qq cachyos-keyring >/dev/null 2>&1 || need_cachyos=1
    fi

    if ((need_cachyos)); then
        echo "[INFO] CachyOS mirrorlist files are missing; setting up the key and downloading required packages..."
        sudo pacman-key --recv-key F3B607488DB35A47 --keyserver keyserver.ubuntu.com || return 1
        sudo pacman-key --lsign-key F3B607488DB35A47 || return 1
        for package_name in cachyos-keyring cachyos-mirrorlist cachyos-v3-mirrorlist; do
            if ! pacman -Qq "${package_name}" >/dev/null 2>&1 || \
               { [ "${package_name}" != "cachyos-keyring" ] && [ ! -s "/etc/pacman.d/${package_name}" ]; }; then
                package_url="$(latest_cachyos_package_url "${package_name}")" || {
                    echo "[ERROR] Could not find ${package_name} in the official CachyOS repository." >&2
                    return 1
                }
                package_urls+=("${package_url}")
            fi
        done
    fi

    if ((need_chaotic)); then
        echo "[INFO] Chaotic-AUR mirrorlist is missing; setting up the key and downloading required packages..."
        sudo pacman-key --recv-key 3056513887B78AEB --keyserver keyserver.ubuntu.com || return 1
        sudo pacman-key --lsign-key 3056513887B78AEB || return 1
        if ! pacman -Qq chaotic-keyring >/dev/null 2>&1; then
            package_urls+=("https://cdn-mirror.chaotic.cx/chaotic-aur/chaotic-keyring.pkg.tar.zst")
        fi
        package_urls+=("https://cdn-mirror.chaotic.cx/chaotic-aur/chaotic-mirrorlist.pkg.tar.zst")
    fi

    if ((${#package_urls[@]})); then
        sudo pacman -U --noconfirm "${package_urls[@]}" || return 1
    fi

    for mirrorlist in /etc/pacman.d/chaotic-mirrorlist; do
        if [ ! -s "${mirrorlist}" ]; then
            echo "[ERROR] ${mirrorlist} is still missing after automatic installation." >&2
            return 1
        fi
    done
    if [ "${target}" = "x86_64-v3" ]; then
        for mirrorlist in /etc/pacman.d/cachyos-mirrorlist /etc/pacman.d/cachyos-v3-mirrorlist; do
            if [ ! -s "${mirrorlist}" ]; then
                echo "[ERROR] ${mirrorlist} is still missing after automatic installation." >&2
                return 1
            fi
        done
    fi
}

ensure_host_build_dependencies() {
    local target="${1:-}"
    local -a packages=(archiso base-devel curl devtools git grub pacman-contrib pacman-mirrorlist vulkan-headers sbsigntools mokutil openssl)
    if [[ "${target}" = "arm64" || "${target}" = "aarch64" || "${target}" = "all" ]]; then
        packages+=(rate-mirrors)
        if [ "$(uname -m)" = "x86_64" ]; then
            packages+=(qemu-user-static qemu-user-static-binfmt)
        fi
    fi
    echo "[INFO] Checking and installing build dependencies on the host..."
    sudo pacman -Syy --needed --noconfirm "${packages[@]}" || return 1
    require_commands curl git makepkg mkarchiso repo-add pacman-conf grub-install pacman-key openssl
}

rank_arm64_mirrors() {
    local pacman_conf="$1"
    local mirror_list="${AUR_CACHE_DIR}/rate-mirrors-archarm.conf"
    local ranked_conf="${pacman_conf}.ranked"
    local mirror_count=0

    if ! command -v rate-mirrors >/dev/null 2>&1; then
        echo "[WARN] rate-mirrors is missing; the ARM64 build will use the mirrors configured in pacman.conf." >&2
        return 0
    fi

    rm -f "${mirror_list}" "${mirror_list}.tmp"
    : > "${mirror_list}"
    echo "[INFO] Finding the fastest Arch Linux ARM mirrors with rate-mirrors..."
    if rate-mirrors archarm > "${mirror_list}.tmp" && grep -qE '^[[:space:]]*Server[[:space:]]*=' "${mirror_list}.tmp"; then
        mv -f "${mirror_list}.tmp" "${mirror_list}"
        mirror_count="$(grep -cE '^[[:space:]]*Server[[:space:]]*=' "${mirror_list}")"
    else
        rm -f "${mirror_list}.tmp"
        echo "[WARN] Could not find fast Arch Linux ARM mirrors; keeping the current mirror." >&2
    fi

    if ((mirror_count)); then
        awk -v mirror_file="${mirror_list}" '
            BEGIN {
                while ((getline line < mirror_file) > 0) {
                    if (line ~ /^[[:space:]]*Server[[:space:]]*=/) mirrors[++mirror_count] = line
                }
                close(mirror_file)
            }
            /^\[[^]]+\]$/ { section = $0 }
            /^[[:space:]]*Server[[:space:]]*=/ && section ~ /^\[(core|extra|community|alarm)\]$/ {
                for (i = 1; i <= mirror_count; i++) print mirrors[i]
                next
            }
            { print }
        ' "${pacman_conf}" > "${ranked_conf}" && mv -f "${ranked_conf}" "${pacman_conf}" || return 1
    fi

    cp -f "${pacman_conf}" "${AUR_CACHE_DIR}/arm64-ranked-pacman.conf" || return 1
    echo "[INFO] rate-mirrors selected ${mirror_count} Arch Linux ARM mirrors."
}

ensure_aarch64_qemu() {
    local qemu_path registration
    [ "$(uname -m)" = "x86_64" ] || return 0
    require_commands qemu-aarch64-static systemctl modprobe grep || return 1
    # Arch may expose the same static binary through both /usr/bin and
    # /usr/sbin, while binfmt.d records the /usr/bin path. Compare the
    # canonical path so PATH order does not make a valid registration fail.
    qemu_path="$(readlink -f -- "$(command -v qemu-aarch64-static)")"
    echo "[INFO] Setting up QEMU user-mode and binfmt for ARM64..."
    sudo modprobe binfmt_misc || return 1
    sudo systemctl restart systemd-binfmt.service || return 1

    registration="$(grep -lF "interpreter ${qemu_path}" /proc/sys/fs/binfmt_misc/qemu-aarch64* 2>/dev/null | head -n1 || true)"
    if [ -z "${registration}" ] || ! grep -Eq '^flags:.*F' "${registration}"; then
        echo "[ERROR] The ARM64 binfmt handler is not registered with fix-binary (F); QEMU cannot run reliably in a chroot." >&2
        return 1
    fi
    echo "[INFO] ARM64 execution through QEMU is active (${qemu_path}; $(basename "${registration}"))."

    if [ ! -d /usr/lib/grub/arm64-efi ]; then
        echo "[INFO] Downloading GRUB arm64-efi target modules from Arch Linux ARM..."
        local grub_ver grub_url grub_tmp
        grub_ver="$(pacman -Q grub 2>/dev/null | awk '{print $2}')"
        grub_tmp="$(mktemp -d)"
        grub_url="http://mirror.archlinuxarm.org/aarch64/core/grub-${grub_ver}-aarch64.pkg.tar.xz"
        if curl -fsSL "${grub_url}" -o "${grub_tmp}/grub.pkg.tar.xz"; then
            tar -xf "${grub_tmp}/grub.pkg.tar.xz" -C "${grub_tmp}" usr/lib/grub/arm64-efi
            sudo cp -a "${grub_tmp}/usr/lib/grub/arm64-efi" /usr/lib/grub/
        fi
        rm -rf "${grub_tmp}"
        [ -d /usr/lib/grub/arm64-efi ] || { echo "[ERROR] /usr/lib/grub/arm64-efi is missing for the ARM64 ISO." >&2; return 1; }
    fi
}

# Build packages absent from the Arch Linux ARM repositories in an emulated
# AArch64 root. makepkg and paru therefore see a native aarch64 environment.
build_arm64_aur_packages() {
    local profile_build="$1" root="${AUR_CACHE_DIR}/aarch64-buildroot"
    local chroot_conf="${AUR_CACHE_DIR}/aarch64-pacman.conf"
    local pkgdest pkg cache_dir repo_dir target_local_repo
    local -a missing=() uncached=() packages=() repo_available=()
    local dbpath="${AUR_CACHE_DIR}/aarch64-sync"
    local arch4edu_key_id=7931B6D628C8D3BA
    local arch4edu_key_file="${AUR_CACHE_DIR}/arch4edu.gpg"

    require_commands pacstrap arch-chroot runuser curl git || return 1
    sed -E '/^[[:space:]]*CacheDir[[:space:]]*=/d' "${profile_build}/pacman.conf" > "${chroot_conf}"
    if ! grep -Eq '^[[:space:]]*LocalFileSigLevel[[:space:]]*=' "${chroot_conf}"; then
        sed -i '/^\[options\]/a LocalFileSigLevel = Optional' "${chroot_conf}"
    fi

    mkdir -p "${dbpath}/sync" "${AUR_CACHE_DIR}/packages/arm64"
    # Arch4edu publishes signed AArch64 builds of some AUR packages. Trust its
    # documented signing key so pacman can prefer those binaries over makepkg.
    sudo pacman-key --recv-keys "${arch4edu_key_id}" || return 1
    sudo pacman-key --lsign-key "${arch4edu_key_id}" || return 1
    sudo pacman --config "${profile_build}/pacman.conf" --dbpath "${dbpath}" -Sy --noconfirm || return 1
    local -A avail_map=()
    local apkg
    while IFS= read -r apkg; do
        [ -n "${apkg}" ] && avail_map["${apkg}"]=1
    done < <(
        sudo pacman --config "${profile_build}/pacman.conf" --dbpath "${dbpath}" -Sl | awk '{print $2}'
        # A package list may contain pacman group targets (e.g. xfce4), too.
        # Keep both the group name and its member package names.
        sudo pacman --config "${profile_build}/pacman.conf" --dbpath "${dbpath}" -Sg | awk '{print $1; print $2}'
    )
    ((${#avail_map[@]})) || return 1
    while IFS= read -r pkg; do
        [ -n "${pkg}" ] || continue
        if [ -n "${avail_map[${pkg}]:-}" ]; then
            repo_available+=("${pkg}")
        else
            missing+=("${pkg}")
        fi
    done < <(tr -d '\r' < "${profile_build}/packages.aarch64" | awk '!/^[[:space:]]*#/ && NF {print $1}')

    # These are host build tooling or x86-only packages, not ARM ISO payload.
    local filtered=()
    for pkg in "${missing[@]}"; do
        case "${pkg}" in archiso|nvidia-dkms|nvidia-settings|wine-staging|paru-debug) continue ;; esac
        filtered+=("${pkg}")
    done
    missing=("${filtered[@]}")

    # Ensure build order puts shared AUR dependencies first so dependent builds
    # resolve cleanly inside the emulated chroot.
    local -a ordered=()
    for priority_pkg in paru inputactions-ctl libpamac-aur envycontrol calamares-git; do
        for pkg in "${missing[@]}"; do
            [ "${pkg}" = "${priority_pkg}" ] && ordered+=("${pkg}")
        done
    done
    for pkg in "${missing[@]}"; do
        case "${pkg}" in paru|inputactions-ctl|libpamac-aur|envycontrol|calamares-git) continue ;; esac
        ordered+=("${pkg}")
    done
    missing=("${ordered[@]}")

    for pkg in "${missing[@]}"; do
        cache_dir="${AUR_CACHE_DIR}/packages/arm64/${pkg}"
        if ! compgen -G "${cache_dir}/*.pkg.tar.*" >/dev/null; then
            uncached+=("${pkg}")
        fi
    done

    echo "[INFO] ARM64 packages/groups: ${#repo_available[@]} available in pacman repositories, $((${#missing[@]} - ${#uncached[@]})) available in the local binary cache, ${#uncached[@]} to build."

    if ((${#uncached[@]})); then
        if ((NO_COMPILE)); then
            echo "[ERROR] --no-compile is active, but these ARM64 packages are not cached: ${uncached[*]}" >&2
            return 1
        fi
        # Arch Linux ARM's official packages are signed by this key, but it is
        # not always fully trusted by a fresh Arch host keyring. Verify and locally
        # trust the published full fingerprint before pacstrap verifies packages.
        sudo pacman-key --recv-keys 68B3537F39A313B3E574D06777193F152BDBE6A6 || return 1
        sudo pacman-key --lsign-key 68B3537F39A313B3E574D06777193F152BDBE6A6 || return 1
        sudo pacman-key --export "${arch4edu_key_id}" > "${arch4edu_key_file}" || return 1

        if [ ! -f "${root}/.synapse-aarch64-bootstrap" ]; then
            mkdir -p "${root}"
            sudo pacstrap -C "${chroot_conf}" -M "${root}" base-devel git sudo || return 1
            sudo touch "${root}/.synapse-aarch64-bootstrap"
        fi
        sudo install -m 0644 "${chroot_conf}" "${root}/etc/pacman.conf"
        sudo install -m 0644 "${arch4edu_key_file}" "${root}/root/arch4edu.gpg"
        sudo arch-chroot "${root}" /usr/bin/pacman-key --add /root/arch4edu.gpg || return 1
        sudo arch-chroot "${root}" /usr/bin/pacman-key --lsign-key "${arch4edu_key_id}" || return 1
        sudo rm -f "${root}/root/arch4edu.gpg" "${arch4edu_key_file}"
        sudo rm -f "${root}/var/lib/pacman/db.lck"
        if grep -Eq '^[[:space:]]*#?[[:space:]]*MAKEFLAGS=' "${root}/etc/makepkg.conf"; then
            sudo sed -i -E "s|^[[:space:]]*#?[[:space:]]*MAKEFLAGS=.*|MAKEFLAGS=\"-j${BUILD_JOBS}\"|" "${root}/etc/makepkg.conf"
        else
            printf '\nMAKEFLAGS="-j%s"\n' "${BUILD_JOBS}" | sudo tee -a "${root}/etc/makepkg.conf" >/dev/null
        fi
        sudo arch-chroot "${root}" /usr/bin/pacman -Syu --noconfirm || return 1
        if ! sudo arch-chroot "${root}" /usr/bin/id aurbuild >/dev/null 2>&1; then
            sudo arch-chroot "${root}" /usr/bin/useradd -m -s /bin/bash aurbuild || return 1
        fi
        printf '%s\n' 'aurbuild ALL=(ALL) NOPASSWD: ALL' | sudo tee "${root}/etc/sudoers.d/90-aurbuild" >/dev/null
        sudo chmod 0440 "${root}/etc/sudoers.d/90-aurbuild"

        local -A arm64_visited=()
        build_arm64_one() {
            local target_pkg="$1"
            [ -n "${arm64_visited[${target_pkg}]:-}" ] && return 0
            arm64_visited["${target_pkg}"]=1

            local pkg_cache="${AUR_CACHE_DIR}/packages/arm64/${target_pkg}"
            mkdir -p "${pkg_cache}"
            if compgen -G "${pkg_cache}/*.pkg.tar.*" >/dev/null; then
                sudo mkdir -p "${root}/var/cache/synapse-aur/install-${target_pkg}"
                sudo cp -f "${pkg_cache}"/*.pkg.tar.* "${root}/var/cache/synapse-aur/install-${target_pkg}/"
                sudo arch-chroot "${root}" /usr/bin/pacman -U --needed --noconfirm "${root}/var/cache/synapse-aur/install-${target_pkg}"/*.pkg.tar.* 2>/dev/null || \
                    sudo arch-chroot "${root}" /usr/bin/bash -lc "pacman -U --needed --noconfirm /var/cache/synapse-aur/install-${target_pkg}/*.pkg.tar.* || true"
                return 0
            fi

            echo "[INFO] Building ARM64 package ${target_pkg} (sudo-free QEMU chroot)..."
            local pkgbase="${target_pkg}" src_dir="/home/aurbuild/src-${target_pkg}" pkgdest="/var/cache/synapse-aur/arm64-${target_pkg}"
            sudo rm -rf "${root}${src_dir}" "${root}${pkgdest}"
            sudo install -d -m 0755 "${root}${pkgdest}"

            if [[ "${target_pkg}" =~ ^(reflector|hwinfo|chntpw|libx86emu)$ ]] && \
               curl -fsSL "https://gitlab.archlinux.org/archlinux/packaging/packages/${target_pkg}/-/raw/main/PKGBUILD" 2>/dev/null | grep -q '^pkgname='; then
                sudo env GIT_TERMINAL_PROMPT=0 git clone --depth 1 "https://gitlab.archlinux.org/archlinux/packaging/packages/${target_pkg}.git" "${root}${src_dir}" || return 1
            else
                pkgbase="$(python3 -c 'import json,sys,urllib.request,urllib.parse
q=urllib.parse.quote(sys.argv[1])
d=json.loads(urllib.request.urlopen(f"https://aur.archlinux.org/rpc/v5/info?arg[]={q}",timeout=15).read().decode())
res=d.get("results",[])
print(res[0]["PackageBase"] if res else "")' "${target_pkg}")"
                if [ -n "${pkgbase}" ]; then
                    sudo env GIT_TERMINAL_PROMPT=0 git clone --depth 1 "https://aur.archlinux.org/aur.git" -b "${pkgbase}" "${root}${src_dir}" 2>/dev/null || \
                        sudo env GIT_TERMINAL_PROMPT=0 git clone --depth 1 "https://aur.archlinux.org/${pkgbase}.git" "${root}${src_dir}" || return 1
                elif curl -fsSL "https://gitlab.archlinux.org/archlinux/packaging/packages/${target_pkg}/-/raw/main/PKGBUILD" 2>/dev/null | grep -q '^pkgname='; then
                    pkgbase="${target_pkg}"
                    sudo env GIT_TERMINAL_PROMPT=0 git clone --depth 1 "https://gitlab.archlinux.org/archlinux/packaging/packages/${target_pkg}.git" "${root}${src_dir}" || return 1
                else
                    echo "[ERROR] Package ${target_pkg} was not found in either the AUR or Arch GitLab."
                    return 1
                fi
            fi

            if [[ "${pkgbase}" == "howdy-git" && -f "${root}${src_dir}/PKGBUILD" ]]; then
                # Upstream boltgolt/howdy moved meson.build under howdy/howdy/
                sudo sed -i \
                    -e 's|"$_pkgbase" "$_pkgbase/build"|"$_pkgbase/howdy" "$_pkgbase/build"|g' \
                    -e 's|arch-meson "$_pkgbase" build|arch-meson "$_pkgbase/howdy" build|g' \
                    "${root}${src_dir}/PKGBUILD"
            fi

            if [[ "${pkgbase}" == "p7zip-gui" && -f "${root}${src_dir}/PKGBUILD" ]]; then
                sudo sed -i 's|makefile\.linux_x86_asm_gcc_4\.X|makefile.linux_any_cpu_gcc_4.X|g' "${root}${src_dir}/PKGBUILD"
            fi

            if [[ "${pkgbase}" == "kwin-effects-better-blur-dx" && -f "${root}${src_dir}/PKGBUILD" ]]; then
                # Qt 6.12's Qml config requests QmlIntegration from a parent
                # cmake directory; point CMake at the actual package config.
                sudo sed -i '/-D BETTERBLUR_X11=OFF/a\        -D Qt6QmlIntegration_DIR=/usr/lib/cmake/Qt6QmlIntegration' \
                    "${root}${src_dir}/PKGBUILD"
            fi

            sudo arch-chroot "${root}" /usr/bin/chown -R aurbuild:aurbuild "${src_dir}" "${pkgdest}" || return 1
            local srcinfo
            srcinfo="$(sudo arch-chroot "${root}" /usr/bin/runuser -u aurbuild -- /usr/bin/bash -lc "cd ${src_dir} && makepkg --printsrcinfo")" || return 1

            # Import any validpgpkeys into aurbuild keyring before makepkg; fall back to --skippgpcheck if keyserver lacks dead key
            local pgpkeys extra_makepkg_flags=""
            pgpkeys="$(printf '%s\n' "${srcinfo}" | awk -F' = ' '/^[[:space:]]*validpgpkeys = /{print $2}')"
            if [ -n "${pgpkeys}" ]; then
                for k in ${pgpkeys}; do
                    sudo arch-chroot "${root}" /usr/bin/runuser -u aurbuild -- /usr/bin/env HOME=/home/aurbuild \
                        gpg --batch --keyserver hkps://keyserver.ubuntu.com --recv-keys "${k}" 2>/dev/null || \
                    sudo arch-chroot "${root}" /usr/bin/runuser -u aurbuild -- /usr/bin/env HOME=/home/aurbuild \
                        gpg --batch --keyserver hkps://keys.openpgp.org --recv-keys "${k}" 2>/dev/null || true
                    if ! sudo arch-chroot "${root}" /usr/bin/runuser -u aurbuild -- /usr/bin/env HOME=/home/aurbuild \
                        gpg --list-keys "${k}" >/dev/null 2>&1; then
                        extra_makepkg_flags="--skippgpcheck"
                    fi
                done
            fi

            # Collect all deps/makedeps and install repo vs AUR dependencies cleanly as root
            local -a all_deps=() repo_deps=() aur_deps=()
            mapfile -t all_deps < <(printf '%s\n' "${srcinfo}" | awk -F' = ' '
                /^[[:space:]]*(depends|makedepends|checkdepends|depends_aarch64|makedepends_aarch64|checkdepends_aarch64) = / {
                    d=$2; sub(/[><=].*$/, "", d); if (d != "" && d !~ /\.so/) print d
                }' | sort -u)

            if ((${#all_deps[@]})); then
                local dep
                for dep in "${all_deps[@]}"; do
                    if sudo arch-chroot "${root}" /usr/bin/pacman -T "${dep}" >/dev/null 2>&1; then
                        continue
                    fi
                    if sudo pacman --config "${profile_build}/pacman.conf" --dbpath "${dbpath}" -Si "${dep}" >/dev/null 2>&1 || \
                       sudo pacman --config "${profile_build}/pacman.conf" --dbpath "${dbpath}" -Sp "${dep}" >/dev/null 2>&1 || \
                       sudo pacman --config "${profile_build}/pacman.conf" --dbpath "${dbpath}" -Ssq "^${dep}$" >/dev/null 2>&1; then
                        repo_deps+=("${dep}")
                    else
                        # Check if a virtual provide in ALARM satisfies dep before treating as AUR
                        if sudo arch-chroot "${root}" /usr/bin/pacman -Ssq "^${dep}$" >/dev/null 2>&1; then
                            repo_deps+=("${dep}")
                        else
                            aur_deps+=("${dep}")
                        fi
                    fi
                done
            fi

            if ((${#repo_deps[@]})); then
                local repo_dep_attempt=1
                while ! sudo arch-chroot "${root}" /usr/bin/pacman -S --needed --noconfirm --asdeps "${repo_deps[@]}"; do
                    if ((repo_dep_attempt >= 3)); then
                        echo "[ERROR] Failed to install ARM64 repository dependencies after ${repo_dep_attempt} attempts." >&2
                        return 1
                    fi
                    echo "[WARN] The ARM64 mirror did not provide packages from the synchronized database; refreshing databases and retrying (${repo_dep_attempt}/3)..." >&2
                    sudo arch-chroot "${root}" /usr/bin/pacman -Syy --noconfirm || return 1
                    repo_dep_attempt=$((repo_dep_attempt + 1))
                    sleep 2
                done
            fi
            for dep in "${aur_deps[@]}"; do
                build_arm64_one "${dep}" || return 1
            done

            # Build strictly with --nodeps (--noconfirm --nocheck) so makepkg never calls setuid sudo inside QEMU
            if [[ "${pkgbase}" == "hwinfo" ]]; then
                # hwinfo check_hd takes >1h single-threaded under QEMU; run native x86_64 codegen once for ASCII hd_ids*.h tables
                sudo arch-chroot "${root}" /usr/bin/runuser -u aurbuild -- /usr/bin/env \
                    HOME=/home/aurbuild GIT_TERMINAL_PROMPT=0 \
                    /usr/bin/bash -lc "cd ${src_dir} && makepkg -A --nobuild --nodeps --noconfirm" || return 1
                local hw_ids="${root}${src_dir}/src/hwinfo/src/ids"
                if [[ -d "${hw_ids}" ]]; then
                    if [[ ! -s /tmp/native-hwinfo/src/ids/hd_ids.h || ! -s /tmp/native-hwinfo/src/ids/hd_ids_tiny.h ]]; then
                        rm -rf /tmp/native-hwinfo
                        mkdir -p /tmp/native-hwinfo
                        cp -a "${root}${src_dir}/src/hwinfo/src" /tmp/native-hwinfo/ || return 1
                        (
                            cd /tmp/native-hwinfo/src/ids && \
                            gcc -O2 -w -I../hd check_hd.c -o check_hd_x86 && \
                            ./check_hd_x86 --check --sort --cfile hd_ids.h \
                                src/bus src/class src/extra src/special src/scanner src/network \
                                src/usb src/usb2 src/isapnp src/monitor src/camera src/tv2 src/tv src/dvb2 src/dvb \
                                src/chipcard src/modem src/pcmcia src/s390 src/sdio src/sdcard \
                                src/pci src/storage src/sound src/mouse src/braille && \
                            ./check_hd_x86 --mini --cfile hd_ids_tiny.h --log=hd_tiny.log --out=hd_tiny.ids hd.ids
                        ) || return 1
                    fi
                    sudo cp -f /tmp/native-hwinfo/src/ids/hd.ids /tmp/native-hwinfo/src/ids/hd_ids.h \
                        /tmp/native-hwinfo/src/ids/hd_ids_tiny.h /tmp/native-hwinfo/src/ids/hd_tiny.ids "${hw_ids}/" || return 1
                    sudo sed -i '/\.\/check_hd/s|^.*$|\t@true|' "${hw_ids}/Makefile" || return 1
                    sudo arch-chroot "${root}" /usr/bin/chown -R aurbuild:aurbuild "${src_dir}" || return 1
                fi
                sudo arch-chroot "${root}" /usr/bin/runuser -u aurbuild -- /usr/bin/env \
                    HOME=/home/aurbuild GIT_TERMINAL_PROMPT=0 PKGDEST="${pkgdest}" \
                    /usr/bin/bash -lc "cd ${src_dir} && makepkg -e -A --nodeps --noconfirm --nocheck" || return 1
            else
                sudo arch-chroot "${root}" /usr/bin/runuser -u aurbuild -- /usr/bin/env \
                    HOME=/home/aurbuild GIT_TERMINAL_PROMPT=0 PKGDEST="${pkgdest}" \
                    /usr/bin/bash -lc "cd ${src_dir} && makepkg -A ${extra_makepkg_flags} --nodeps --noconfirm --nocheck" || return 1
            fi

            sudo find "${root}${pkgdest}" -maxdepth 1 -type f -name '*.pkg.tar.*' ! -name '*-debug-*' -exec cp -f '{}' "${pkg_cache}/" \; || return 1
            if compgen -G "${pkg_cache}/*.pkg.tar.*" >/dev/null; then
                sudo arch-chroot "${root}" /usr/bin/bash -lc \
                    "pacman -U --noconfirm ${pkgdest}/*.pkg.tar.* || true"
            fi
        }

        # Build and install paru first when it is absent from the buildroot.
        # Prefer the signed AArch64 binary repository package, then fall back to AUR.
        if [ ! -x "${root}/usr/bin/paru" ]; then
            if sudo arch-chroot "${root}" /usr/bin/pacman -S --needed --noconfirm paru; then
                echo "[INFO] Using the prebuilt ARM64 paru package from a pacman repository."
            else
                echo "[WARN] No usable prebuilt ARM64 paru package is available; building from the AUR..." >&2
                build_arm64_one paru || return 1
            fi
            [ -x "${root}/usr/bin/paru" ] || {
                echo "[ERROR] paru was not installed in the ARM64 buildroot after a successful build." >&2
                return 1
            }
        fi

        for pkg in "${uncached[@]}"; do
            [ "${pkg}" != "paru" ] || continue
            build_arm64_one "${pkg}" || return 1
        done

        sudo arch-chroot "${root}" /usr/bin/bash -lc 'gpgconf --kill all || true; pkill -9 gpg-agent dirmngr || true' >/dev/null 2>&1 </dev/null || true
    fi

    repo_dir="${profile_build}/local-repo"
    mkdir -p "${repo_dir}"
    sudo find "${AUR_CACHE_DIR}/packages/arm64" -type f -name '*.pkg.tar.*' ! -name '*.sig' ! -name '*-debug-*' -exec cp -f '{}' "${repo_dir}/" \;
    mapfile -t packages < <(find "${repo_dir}" -maxdepth 1 -type f -name '*.pkg.tar.*' ! -name '*.sig' -print)
    ((${#packages[@]})) || { echo "[ERROR] The ARM64 local repository is empty." >&2; return 1; }
    repo-add "${repo_dir}/local-repo.db.tar.gz" "${packages[@]}" || return 1
    ensure_symlink local-repo.db.tar.gz "${repo_dir}/local-repo.db"
    [ ! -f "${repo_dir}/local-repo.files.tar.gz" ] || ensure_symlink local-repo.files.tar.gz "${repo_dir}/local-repo.files"
    printf '\n[local-repo]\nSigLevel = Optional TrustAll\nServer = file://%s\n' "${repo_dir}" >> "${profile_build}/pacman.conf"

    target_local_repo="${profile_build}/airootfs/usr/share/synapse-local-repo"
    mkdir -p "${target_local_repo}" "${profile_build}/airootfs/usr/local/share/synapse-installer"
    cp -a "${repo_dir}"/local-repo.db* "${repo_dir}"/local-repo.files* "${target_local_repo}/" 2>/dev/null || true
    if [ -f "${BASE_DIR}/build-profiles/arm64/pacman.conf" ]; then
        local installer_pacman_conf="${profile_build}/airootfs/usr/local/share/synapse-installer/pacman.conf"
        if [ -f "${AUR_CACHE_DIR}/arm64-ranked-pacman.conf" ]; then
            cp -f "${AUR_CACHE_DIR}/arm64-ranked-pacman.conf" "${installer_pacman_conf}"
            sed -i -E '/^[[:space:]]*CacheDir[[:space:]]*=/d' "${installer_pacman_conf}"
        else
            cp -f "${BASE_DIR}/build-profiles/arm64/pacman.conf" "${installer_pacman_conf}"
        fi
        printf '\n[local-repo]\nSigLevel = Optional TrustAll\nServer = file:///usr/share/synapse-local-repo\n' \
            >> "${installer_pacman_conf}"
    fi
}

# mkarchiso may leave mounts under either the bind-mount alias or the real
# workspace path. Unmount deepest paths first so nested mounts cannot block rm.
unmount_mounts_below() {
    local mount_target
    local -a roots=("$@")
    local remaining

    while IFS= read -r mount_target; do
        [ -n "$mount_target" ] || continue
        echo "[INFO] Unmounting ${mount_target}..."
        sudo umount -- "$mount_target" 2>/dev/null || sudo umount -l -- "$mount_target" 2>/dev/null || true
    done < <(
        sudo findmnt --json --list --output TARGET | python -c '
import json, sys
roots = [root.rstrip("/") or "/" for root in sys.argv[1:]]
targets = [fs["target"] for fs in json.load(sys.stdin)["filesystems"]]
matches = [target for target in targets if any(
    target == root or target.startswith(root.rstrip("/") + "/")
    for root in roots
)]
for target in sorted(set(matches), key=len, reverse=True):
    print(target)
' "${roots[@]}"
    )

    remaining="$(sudo findmnt --json --list --output TARGET | python -c '
import json, sys
roots = [root.rstrip("/") or "/" for root in sys.argv[1:]]
targets = [fs["target"] for fs in json.load(sys.stdin)["filesystems"]]
for target in targets:
    if any(target == root or target.startswith(root.rstrip("/") + "/") for root in roots):
        print(target)
' "${roots[@]}")"
    if [ -n "$remaining" ]; then
        echo "[ERROR] Active mount points remain under the work directory:" >&2
        printf '%s\n' "$remaining" >&2
        return 1
    fi
}

# Release the sudo keepalive process and unmount temporary bind mounts on exit.
cleanup() {
    if [ -n "${SUDO_KEEPALIVE_PID:-}" ]; then
        kill "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true
        wait "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true
    fi
    if [ -n "${MOUNT_POINT:-}" ] && mountpoint -q "$MOUNT_POINT" 2>/dev/null; then
        echo "[INFO] Unmounting nested mount points..."
        unmount_mounts_below "${MOUNT_POINT}/work" "${REAL_BASE_DIR}/work" || true
        echo "[INFO] Unmounting the temporary work directory..."
        sudo umount -l "$MOUNT_POINT" 2>/dev/null || true
    fi
    [ -z "${MOUNT_POINT:-}" ] || rmdir "$MOUNT_POINT" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

# Authenticate once. makepkg --syncdeps also uses sudo; keeping the sudo
# timestamp alive prevents a second password prompt during long AUR builds.
if ! sudo -v; then
    echo "[ERROR] sudo authentication is required once before starting the build."
    exit 1
fi
(
    while sleep 60; do
        sudo -n -v || exit 0
    done
) &
SUDO_KEEPALIVE_PID=$!

if ! ensure_host_build_dependencies "${TARGET}"; then
    echo "[ERROR] Failed to prepare package dependencies on the build host." >&2
    exit 1
fi

if [[ "${TARGET}" = "arm64" || "${TARGET}" = "aarch64" || "${TARGET}" = "all" ]] && \
   [ "$(uname -m)" = "x86_64" ]; then
    if ! ensure_aarch64_qemu; then
        echo "[ERROR] Failed to activate ARM64 execution through QEMU/binfmt." >&2
        exit 1
    fi
    echo "[WARNING] Cross-building with archiso and QEMU is experimental; archiso does not guarantee cross-architecture builds."
fi

case "${TARGET}" in
    v3|x86_64-v3|all)
        ensure_repository_mirrorlists x86_64-v3 || exit 1
        ;;
    v2|x86_64-v2)
        ensure_repository_mirrorlists x86_64-v2 || exit 1
        ;;
    arm64|aarch64)
        ensure_repository_mirrorlists arm64 || exit 1
        ;;
esac

# A bind mount gives tools that mishandle whitespace a safe project path.
if [[ "$REAL_BASE_DIR" =~ [[:space:]] ]]; then
    MOUNT_POINT="$(mktemp -d "${TMPDIR:-/tmp}/synapse-build.XXXXXX")"
    echo "[INFO] The path contains spaces. Creating a bind mount at ${MOUNT_POINT}..."
    if ! sudo mount --bind "$REAL_BASE_DIR" "$MOUNT_POINT"; then
        rmdir "$MOUNT_POINT" 2>/dev/null || true
        MOUNT_POINT=""
        echo "[ERROR] Failed to create a bind mount for the project path." >&2
        exit 1
    fi
    BASE_DIR="$MOUNT_POINT"
else
    BASE_DIR="$REAL_BASE_DIR"
fi

# If invoked from a Windows/9p mount (e.g. /mnt/c/...), automatically sync the
# canonical source files into the native ext4 workspace and re-exec from there
# so pacstrap, mkarchiso, and POSIX symlinks/xattrs work natively.
stage_sync_path() {
    local src="$1" dst="$2"
    if command -v rsync >/dev/null 2>&1; then
        if [ -d "$src" ]; then
            mkdir -p "$dst"
            rsync -a --delete --no-owner --no-group --modify-window=2 "${src}/" "${dst}/"
        else
            mkdir -p "$(dirname "$dst")"
            rsync -a --no-owner --no-group --modify-window=2 "$src" "$dst"
        fi
    else
        rm -rf "$dst"
        mkdir -p "$(dirname "$dst")"
        cp -a "$src" "$dst"
    fi
}

if [ -z "${SYNAPSE_EXT4_STAGED:-}" ] && [ "$(df -PT "$REAL_BASE_DIR" 2>/dev/null | awk 'NR==2 {print $2}')" = "9p" ]; then
    EXT4_STAGE="${SYNAPSE_STAGE_DIR:-/home/builder/synapse/Synapse-Linux-master}"
    echo "[INFO] Running from the canonical repository (${REAL_BASE_DIR}); syncing to the ext4 work directory (${EXT4_STAGE})..."
    mkdir -p "${EXT4_STAGE}"
    for item in build-iso.sh settings.conf packages.x86_64 .gitattributes \
                branding modules scripts oobe synapse-shutdown installer-assets \
                skel-config Synapse-Run; do
        if [ -e "${REAL_BASE_DIR}/${item}" ]; then
            stage_sync_path "${REAL_BASE_DIR}/${item}" "${EXT4_STAGE}/${item}"
        fi
    done
    case "${TARGET}" in
        v2|x86_64-v2) stage_profiles=(x86_64-v2) ;;
        v3|x86_64-v3) stage_profiles=(x86_64-v3) ;;
        arm64|aarch64) stage_profiles=(arm64) ;;
        *) stage_profiles=(x86_64-v2 x86_64-v3 arm64) ;;
    esac
    for prof in "${stage_profiles[@]}"; do
        for pfile in packages.x86_64 packages.aarch64 pacman.conf profiledef.sh grub efiboot syslinux airootfs; do
            if [ -e "${REAL_BASE_DIR}/build-profiles/${prof}/${pfile}" ]; then
                stage_sync_path "${REAL_BASE_DIR}/build-profiles/${prof}/${pfile}" "${EXT4_STAGE}/build-profiles/${prof}/${pfile}"
            fi
        done
    done
    find "${EXT4_STAGE}/installer-assets" "${EXT4_STAGE}/modules" "${EXT4_STAGE}/scripts" \
         "${EXT4_STAGE}/oobe" "${EXT4_STAGE}/synapse-shutdown" "${EXT4_STAGE}/branding" \
         "${EXT4_STAGE}/Synapse-Run" \
         -type f ! -name '*.png' ! -name '*.jpg' ! -name '*.svg' ! -name '*.mp4' ! -name '*.gif' ! -name '*.pyc' ! -name '*.so*' \
         -exec sed -i 's/\r$//' {} + 2>/dev/null || true
    sed -i 's/\r$//' "${EXT4_STAGE}/build-iso.sh" \
        "${EXT4_STAGE}/skel-config/.config/"* \
        "${EXT4_STAGE}/skel-config/.config/autostart/"* \
        "${EXT4_STAGE}/build-profiles/"*/airootfs/usr/local/bin/* \
        "${EXT4_STAGE}/build-profiles/"*/airootfs/etc/skel/.local/bin/* \
        "${EXT4_STAGE}/Synapse-Run/"* 2>/dev/null || true
    chmod 0755 "${EXT4_STAGE}/build-iso.sh" "${EXT4_STAGE}/scripts/"* \
               "${EXT4_STAGE}/Synapse-Run/synapse-run" \
               "${EXT4_STAGE}/installer-assets/airootfs/root/customize_airootfs.sh" \
               "${EXT4_STAGE}/installer-assets/airootfs/usr/local/bin/"* \
               "${EXT4_STAGE}/installer-assets/airootfs/usr/local/sbin/"* 2>/dev/null || true
    if [ -n "${SUDO_KEEPALIVE_PID:-}" ]; then
        kill "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true
    fi
    export SYNAPSE_EXT4_STAGED=1
    stage_args=("${TARGET}" -j "${BUILD_JOBS}")
    ((NO_COMPILE)) && stage_args+=(--no-compile)
    ((CLEAN_OLD_PACKAGES)) && stage_args+=(--clean-old-packages)
    exec "${EXT4_STAGE}/build-iso.sh" "${stage_args[@]}"
fi

OUT_DIR="${BASE_DIR}/out"
WORK_BASE="${BASE_DIR}/work"

# Ensure the build output and temporary work directories exist before use.
mkdir -p "$OUT_DIR" "$WORK_BASE"

if ((CLEAN_OLD_PACKAGES)); then
    require_commands paccache || exit 1
    echo "[INFO] Cleaning old package versions before the build (keeping one version per package)..."
    sudo paccache --remove --keep 1 || exit 1
    if [ -d "${AUR_CACHE_DIR}/pacman-cache" ]; then
        while IFS= read -r -d '' cache_dir; do
            sudo paccache --remove --keep 1 --cachedir "${cache_dir}" || exit 1
        done < <(find "${AUR_CACHE_DIR}/pacman-cache" -type d -print0)
    fi
    if [ -d "${AUR_CACHE_DIR}/packages" ]; then
        while IFS= read -r -d '' cache_dir; do
            paccache --remove --keep 1 --cachedir "${cache_dir}" || exit 1
        done < <(find "${AUR_CACHE_DIR}/packages" -type d -print0)
    fi
fi

check_space() {
    local path="$1"
    local min_gb=20
    if [ -e "$path" ] || mkdir -p "$path" 2>/dev/null; then
        local free_kb
        free_kb=$(df -Pk "$path" | tail -n1 | awk '{print $4}')
        if [ "$free_kb" -lt $((min_gb * 1024 * 1024)) ]; then
            echo "[WARNING] Less than ${min_gb}GB of free space is available in ${path}."
        fi
    fi
}

setup_profile_config() {
    local target="$1"
    local profile_build="$2"
    local pkg_file="${profile_build}/packages.x86_64"

    [ "$target" = "arm64" ] && pkg_file="${profile_build}/packages.aarch64"

    echo "[INFO] Configuring profile for: ${target}..."

    # Select the kernel package that matches this architecture profile.
    case "${target}" in
        x86_64-v3)
            sed -i 's/linux /linux-cachyos /g' "${pkg_file}" 2>/dev/null || true
            sed -i 's/linux-zen /linux-cachyos /g' "${pkg_file}" 2>/dev/null || true
            ;;
        x86_64-v2)
            sed -i 's/linux-cachyos/linux-zen/g' "${pkg_file}" 2>/dev/null || true
            sed -i 's/linux /linux-zen /g' "${pkg_file}" 2>/dev/null || true
            ;;
        arm64)
            true
            ;;
    esac

    # Keep Calamares' explicit GRUB kernel paths aligned with the kernel
    # package selected for each ISO profile. The modules payload is copied
    # before this function runs, so update that exact payload file here.
    local bootloader_config="${profile_build}/airootfs/usr/local/share/synapse-installer/calamares/modules/bootloader.conf"
    if [ -f "${bootloader_config}" ]; then
        case "${target}" in
            x86_64-v3)
                sed -i \
                    -e 's#^kernel: .*#kernel: "/vmlinuz-linux-cachyos"#' \
                    -e 's#^img: .*#img: "/initramfs-linux-cachyos.img"#' \
                    -e 's#^fallback: .*#fallback: "/initramfs-linux-cachyos-fallback.img"#' \
                    "${bootloader_config}"
                ;;
            x86_64-v2)
                sed -i \
                    -e 's#^kernel: .*#kernel: "/vmlinuz-linux-zen"#' \
                    -e 's#^img: .*#img: "/initramfs-linux-zen.img"#' \
                    -e 's#^fallback: .*#fallback: "/initramfs-linux-zen-fallback.img"#' \
                    "${bootloader_config}"
                ;;
            arm64)
                sed -i \
                    -e 's#^kernel: .*#kernel: "/Image"#' \
                    -e 's#^img: .*#img: "/initramfs-linux.img"#' \
                    -e 's#^fallback: .*#fallback: "/initramfs-linux-fallback.img"#' \
                    "${bootloader_config}"
                ;;
        esac
    else
        echo "[ERROR] Calamares bootloader config is missing from ${target} payload." >&2
        return 1
    fi

    local unpackfs_config="${profile_build}/airootfs/usr/local/share/synapse-installer/calamares/modules/unpackfs.conf"
    if [ -f "${unpackfs_config}" ]; then
        case "${target}" in
            x86_64-v3)
                sed -i \
                    -e 's#/vmlinuz-linux[^"]*#/vmlinuz-linux-cachyos#g' \
                    "${unpackfs_config}"
                ;;
            x86_64-v2)
                sed -i \
                    -e 's#/vmlinuz-linux[^"]*#/vmlinuz-linux-zen#g' \
                    "${unpackfs_config}"
                ;;
            arm64)
                sed -i \
                    -e 's#/arch/x86_64/#/arch/aarch64/#g' \
                    -e 's#/boot/x86_64/#/boot/aarch64/#g' \
                    -e 's#/vmlinuz-linux[^"]*#/vmlinuz-linux-aarch64#g' \
                    -e 's#destination: "/boot/.*"#destination: "/boot/Image"#' \
                    "${unpackfs_config}"
                ;;
        esac
    fi

    # Stage AUR-built packages in a temporary local repository so mkarchiso
    # can install them through the same pacman transaction as other packages.
    if [ "${target}" = "x86_64-v3" ] || [ "${target}" = "x86_64-v2" ]; then
        local local_repo="${profile_build}/local-repo"
        mkdir -p "${local_repo}"

        # Build or fetch Calamares package according to CALAMARES_SOURCE (auto/precompiled/aur)
        local calamares_source="${CALAMARES_SOURCE:-auto}"
        if [ "${calamares_source}" = "precompiled" ]; then
            fetch_precompiled_calamares "${target}" "${local_repo}" "${profile_build}/pacman.conf"
        else
            if command -v makepkg >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
                if ! build_cached_aur_package calamares-git 'calamares-git-*.pkg.tar.*' "${target}"; then
                    echo "[WARNING] Building Calamares from the AUR failed. Downloading a prebuilt package..."
                    fetch_precompiled_calamares "${target}" "${local_repo}" "${profile_build}/pacman.conf"
                else
                    cp -a "${AUR_CACHE_DIR}/packages/${target}/calamares-git/"calamares-git-*.pkg.tar.* "${local_repo}/" 2>/dev/null || true
                fi
            else
                fetch_precompiled_calamares "${target}" "${local_repo}" "${profile_build}/pacman.conf"
            fi
        fi

        # KZones is distributed as an AUR repository package
        if command -v makepkg >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
            build_cached_aur_package kwin-scripts-kzones 'kwin-scripts-kzones-*.pkg.tar.*' "${target}" 2>/dev/null || true
            cp -a "${AUR_CACHE_DIR}/packages/${target}/kwin-scripts-kzones/"kwin-scripts-kzones-*.pkg.tar.* "${local_repo}/" 2>/dev/null || true
        fi

        # GRUB Customizer is the graphical boot-menu editor. InputActions
        # provides configurable touchpad gestures inside the Plasma Wayland
        # compositor; its KWin plugin must be rebuilt for the shipped KWin.
        if command -v makepkg >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
            build_cached_aur_package grub-customizer 'grub-customizer-*.pkg.tar.*' "${target}" || {
                echo "[ERROR] Failed to build GRUB Customizer." >&2
                return 1
            }
            cp -a "${AUR_CACHE_DIR}/packages/${target}/grub-customizer/"grub-customizer-*.pkg.tar.* "${local_repo}/"

            build_cached_aur_package inputactions-ctl 'inputactions-ctl-*.pkg.tar.*' "${target}" || {
                echo "[ERROR] Failed to build the InputActions control tool." >&2
                return 1
            }
            cp -a "${AUR_CACHE_DIR}/packages/${target}/inputactions-ctl/"inputactions-ctl-*.pkg.tar.* "${local_repo}/"

            # inputactions-kwin depends on the AUR-built inputactions-ctl;
            # package both into the ISO's local repository for resolution.
            # Refresh and rebuild this binary each time because KWin's C++ ABI
            # is not stable across compositor updates.
            local inputactions_src="${AUR_CACHE_DIR}/sources/inputactions-kwin"
            if (( ! NO_COMPILE )) && [ -d "${inputactions_src}/.git" ]; then
                git -C "${inputactions_src}" pull --ff-only || return 1
            fi
            if (( ! NO_COMPILE )); then
                rm -f "${AUR_CACHE_DIR}/packages/${target}/inputactions-kwin/"inputactions-kwin-*.pkg.tar.*
            fi
            build_cached_aur_package inputactions-kwin 'inputactions-kwin-*.pkg.tar.*' "${target}" 1 || {
                echo "[ERROR] Failed to build InputActions for KWin." >&2
                return 1
            }
            cp -a "${AUR_CACHE_DIR}/packages/${target}/inputactions-kwin/"inputactions-kwin-*.pkg.tar.* "${local_repo}/"
        else
            echo "[ERROR] makepkg and git are required for GRUB Customizer and InputActions." >&2
            return 1
        fi

        # Floorp is not present in the v2 Arch/Chaotic package databases.
        # Build its upstream AUR binary package and expose it in local-repo.
        if [ "${target}" = "x86_64-v2" ]; then
            build_cached_aur_package floorp-bin 'floorp-bin-*.pkg.tar.*' "${target}" || {
                echo "[ERROR] Failed to build the required AUR package floorp-bin." >&2
                return 1
            }
            cp -a "${AUR_CACHE_DIR}/packages/${target}/floorp-bin/"floorp-bin-*.pkg.tar.* "${local_repo}/"
        fi

        # Let the AUR helper resolve Pamac's complete dependency tree, build
        # both packages, and keep all build dependencies inside the chroot.
        if [ "${target}" = "x86_64-v2" ]; then
            build_pamac_with_aur_helper "${target}" "${local_repo}" "${profile_build}/pacman.conf" || {
                echo "[ERROR] The AUR helper failed to build Pamac or manage its dependencies." >&2
                return 1
            }
        fi

        # Build packages that used to be copied as precompiled Git LFS
        # archives. Keep the package recipes in AUR as the single source.
        if command -v makepkg >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
            for aur_pkg in klassy kpatch; do
                if ! build_cached_aur_package "${aur_pkg}" "${aur_pkg}-*.pkg.tar.*" "${target}"; then
                    echo "[ERROR] Failed to build the required AUR package ${aur_pkg}." >&2
                    return 1
                fi
                cp -a "${AUR_CACHE_DIR}/packages/${target}/${aur_pkg}/"${aur_pkg}-*.pkg.tar.* "${local_repo}/"
            done
        else
            echo "[ERROR] makepkg and git are required to build klassy and kpatch from the AUR." >&2
            return 1
        fi

        # Plasma 6 Window Title applet (org.kde.windowtitle) from AUR.
        if command -v makepkg >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
            build_cached_aur_package plasma6-applets-window-title 'plasma6-applets-window-title-*.pkg.tar.*' "${target}" 2>/dev/null || true
            cp -a "${AUR_CACHE_DIR}/packages/${target}/plasma6-applets-window-title/"plasma6-applets-window-title-*.pkg.tar.* "${local_repo}/" 2>/dev/null || true
        fi

        # Optimus GPU Switcher Plasma 6 applet and its EnvyControl backend.
        # Build both into the local repo so pacman resolves the applet's
        # EnvyControl dependency during the ISO package installation.
        if command -v makepkg >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
            for aur_pkg in envycontrol plasma6-applets-optimus-gpu-switcher-git; do
                local skip_runtime_deps=0
                [ "${aur_pkg}" != "plasma6-applets-optimus-gpu-switcher-git" ] || skip_runtime_deps=1
                build_cached_aur_package "$aur_pkg" "${aur_pkg}-*.pkg.tar.*" "${target}" "${skip_runtime_deps}" || {
                    echo "[ERROR] Failed to build the required AUR package ${aur_pkg}." >&2
                    return 1
                }
                cp -a "${AUR_CACHE_DIR}/packages/${target}/${aur_pkg}/"${aur_pkg}-*.pkg.tar.* "${local_repo}/"
            done
        else
            echo "[ERROR] makepkg and git are required for EnvyControl and Optimus GPU Switcher." >&2
            return 1
        fi


        local local_packages=()
        for pkg in "${local_repo}"/*.pkg.tar.*; do
            [ -f "$pkg" ] || continue
            [[ "$pkg" == *.sig ]] && continue
            local_packages+=("$pkg")
        done

        if [ "${#local_packages[@]}" -gt 0 ]; then
            for pkg in "${local_packages[@]}"; do
                sudo rm -f "${AUR_CACHE_DIR}/pacman-cache/${target}/$(basename "$pkg")" 2>/dev/null || true
            done
            repo-add "${local_repo}/local-repo.db.tar.gz" "${local_packages[@]}"
            [ ! -f "${local_repo}/local-repo.db.tar.gz" ] || ensure_symlink local-repo.db.tar.gz "${local_repo}/local-repo.db"
            [ ! -f "${local_repo}/local-repo.files.tar.gz" ] || ensure_symlink local-repo.files.tar.gz "${local_repo}/local-repo.files"
            if [ -f "${profile_build}/pacman.conf" ]; then
                echo "" >> "${profile_build}/pacman.conf"
                echo "[local-repo]" >> "${profile_build}/pacman.conf"
                echo "SigLevel = Optional TrustAll" >> "${profile_build}/pacman.conf"
                echo "Server = file://${local_repo}" >> "${profile_build}/pacman.conf"
            fi

            # Ship the local-repo database metadata inside airootfs and deploy
            # the profile's pacman.conf to /etc/pacman.conf via customize_airootfs.sh.
            # This ensures Calamares's `pacman -S --needed` resolves AUR-built
            # packages (such as floorp-bin and pamac-aur on x86_64-v2) as well as
            # [chaotic-aur], [multilib], and [cachyos-*] repositories.
            local target_local_repo="${profile_build}/airootfs/usr/share/synapse-local-repo"
            mkdir -p "${target_local_repo}" "${profile_build}/airootfs/usr/local/share/synapse-installer"
            cp -a "${local_repo}"/local-repo.db* "${local_repo}"/local-repo.files* "${target_local_repo}/" 2>/dev/null || true
            if [ -f "${BASE_DIR}/build-profiles/${target}/pacman.conf" ]; then
                cp -f "${BASE_DIR}/build-profiles/${target}/pacman.conf" \
                    "${profile_build}/airootfs/usr/local/share/synapse-installer/pacman.conf"
                printf '\n[local-repo]\nSigLevel = Optional TrustAll\nServer = file:///usr/share/synapse-local-repo\n' \
                    >> "${profile_build}/airootfs/usr/local/share/synapse-installer/pacman.conf"
            fi
        fi
    fi

    # Prepare Syslinux BIOS boot assets for x86-64 profiles.
    if [ "${target}" != "arm64" ]; then
        mkdir -p "${profile_build}/syslinux"
        if [ -d "/usr/lib/syslinux/bios" ]; then
            cp -a /usr/lib/syslinux/bios/*.bin "${profile_build}/syslinux/" 2>/dev/null || true
            cp -a /usr/lib/syslinux/bios/*.c32 "${profile_build}/syslinux/" 2>/dev/null || true
        else
            echo "[INFO] Downloading Syslinux files locally..."
            local syslinux_tmp
            syslinux_tmp=$(sudo mktemp -d)
            sudo chmod 777 "${syslinux_tmp}"
            sudo pacman -Sw --noconfirm --cachedir "${syslinux_tmp}" syslinux || true
            sudo tar -xf "${syslinux_tmp}"/syslinux-*.pkg.tar.* -C "${syslinux_tmp}" 2>/dev/null || true
            if [ -d "${syslinux_tmp}/usr/lib/syslinux/bios" ]; then
                cp -a "${syslinux_tmp}"/usr/lib/syslinux/bios/*.bin "${profile_build}/syslinux/" 2>/dev/null || true
                cp -a "${syslinux_tmp}"/usr/lib/syslinux/bios/*.c32 "${profile_build}/syslinux/" 2>/dev/null || true
            fi
            sudo rm -rf "${syslinux_tmp}"
        fi
    fi
    # Secure Boot & MOK deployment for x86_64 Live ISO
    if [ "${target}" != "arm64" ]; then
        local mok_cert_candidates=(
            "${SYNAPSE_MOK_CERT:-}"
            "${MOK_KEYS_DIR}/${MOK_CRT_FILE}"
            "${MOK_KEYS_DIR}/${MOK_CER_FILE}"
            "${MOK_BASE_DIR}/${MOK_CRT_FILE}"
            "${MOK_BASE_DIR}/${MOK_CER_FILE}"
        )
        local chosen_cert=""
        for c in "${mok_cert_candidates[@]}"; do
            if [ -n "$c" ] && [ -f "$c" ]; then
                chosen_cert="$c"
                break
            fi
        done

        if [ -n "${chosen_cert}" ]; then
            echo "[INFO] [Secure Boot] Embedding public MOK certificate from: ${chosen_cert}"
            mkdir -p "${profile_build}/airootfs/etc/ssl/certs"
            mkdir -p "${profile_build}/airootfs/var/lib/synapse/mok"
            if openssl x509 -in "${chosen_cert}" -text -noout >/dev/null 2>&1; then
                # Certificate is PEM format (.crt)
                cp -f "${chosen_cert}" "${profile_build}/airootfs/etc/ssl/certs/synapse-mok.crt"
                openssl x509 -in "${chosen_cert}" -outform DER -out "${profile_build}/airootfs/etc/ssl/certs/synapse-mok.cer" 2>/dev/null || true
                cp -f "${profile_build}/airootfs/etc/ssl/certs/synapse-mok.cer" "${profile_build}/airootfs/var/lib/synapse/mok/MOK.cer" 2>/dev/null || true
            else
                # Certificate is already DER format (.cer)
                cp -f "${chosen_cert}" "${profile_build}/airootfs/etc/ssl/certs/synapse-mok.cer"
                cp -f "${chosen_cert}" "${profile_build}/airootfs/var/lib/synapse/mok/MOK.cer" 2>/dev/null || true
            fi
        else
            echo "[INFO] [Secure Boot] No public MOK certificate configured (SYNAPSE_MOK_CERT or ~/.synapse-keys/MOK.crt)."
        fi
    fi
}

# mkarchiso can return a plausible output path even if an ISO was truncated
# after its El Torito catalog was written. Check that every BIOS/UEFI boot
# image described by the catalog is physically present before reporting a
# successful build.
validate_iso_boot_images() {
    local image="$1"
    local report image_size

    if [ ! -s "${image}" ]; then
        echo "[ERROR] ISO file is missing or empty: ${image}" >&2
        return 1
    fi
    image_size="$(stat -c '%s' -- "${image}")"
    if ! report="$(xorriso -indev "${image}" -report_el_torito plain 2>&1)"; then
        echo "[ERROR] Cannot read the ISO boot catalog: ${image}" >&2
        printf '%s\n' "${report}" >&2
        return 1
    fi

    python3 - "${image}" "${image_size}" "${report}" <<'PY'
import sys

image, image_size, report = sys.argv[1], int(sys.argv[2]), sys.argv[3]
entries = {}
for line in report.splitlines():
    fields = line.split()
    if len(fields) >= 13 and fields[:4] == ["El", "Torito", "boot", "img"] and fields[6] in {"BIOS", "UEFI"}:
        platform = fields[6]
        load_size_512 = int(fields[11])
        start_lba = int(fields[12])
        end_byte = start_lba * 2048 + load_size_512 * 512
        entries[platform] = max(entries.get(platform, 0), end_byte)

missing = {"BIOS", "UEFI"} - entries.keys()
if missing:
    print(f"[ERROR] {image}: missing boot entry for {', '.join(sorted(missing))}.", file=sys.stderr)
    sys.exit(1)

invalid = {platform: end for platform, end in entries.items() if end > image_size}
if invalid:
    for platform, end in sorted(invalid.items()):
        print(
            f"[ERROR] {image}: the {platform} boot image ends at byte {end}, "
            f"but the ISO file is only {image_size} bytes.",
            file=sys.stderr,
        )
    sys.exit(1)

print(f"[INFO] Verified BIOS and UEFI boot entries in {image}.")
PY
}

fetch_precompiled_calamares() {
    local target="$1"
    local local_repo="$2"
    local pacman_conf="${3:-/etc/pacman.conf}"
    echo "[INFO] Downloading a prebuilt Calamares package for ${target}..."
    local cal_tmp
    cal_tmp=$(sudo mktemp -d)
    sudo chmod 777 "${cal_tmp}"
    if { [ "${target}" = "x86_64-v3" ] && \
         sudo pacman --config "${pacman_conf}" -Sw --noconfirm --cachedir "${cal_tmp}" cachyos-calamares 2>/dev/null; } || \
       sudo pacman --config "${pacman_conf}" -Sw --noconfirm --cachedir "${cal_tmp}" calamares 2>/dev/null; then
        for pkg in "${cal_tmp}"/*.pkg.tar.*; do
            [ -f "$pkg" ] || continue
            [[ "$pkg" == *.sig ]] && continue
            cp -a "$pkg" "${local_repo}/" 2>/dev/null || true
        done
        echo "[SUCCESS] Successfully downloaded prebuilt Calamares for ${target}."
    else
        echo "[WARNING] Failed to download prebuilt Calamares."
    fi
    sudo rm -rf "${cal_tmp}"
}

build_pamac_with_aur_helper() {
    local target_arch="$1"
    local local_repo="$2"
    local pacman_conf="$3"
    local helper_build_dir="${AUR_CACHE_DIR}/pamac-chroot"
    local helper_pacman_conf="${AUR_CACHE_DIR}/pamac-pacman.conf"
    local package_file
    local -a local_packages=()

    if compgen -G "${AUR_CACHE_DIR}/packages/${target_arch}/libpamac-aur/libpamac-aur-*.pkg.tar.*" >/dev/null && \
       compgen -G "${AUR_CACHE_DIR}/packages/${target_arch}/pamac-aur/pamac-aur-*.pkg.tar.*" >/dev/null; then
        echo "[INFO] Using cached AUR packages libpamac-aur and pamac-aur for ${target_arch}."
        cp -a "${AUR_CACHE_DIR}/packages/${target_arch}/libpamac-aur/"libpamac-aur-*.pkg.tar.* "${local_repo}/"
        cp -a "${AUR_CACHE_DIR}/packages/${target_arch}/pamac-aur/"pamac-aur-*.pkg.tar.* "${local_repo}/"
        return 0
    fi

    if ((NO_COMPILE)); then
        echo "[ERROR] --no-compile is active, but cached libpamac-aur and pamac-aur packages are required for ${target_arch}." >&2
        return 1
    fi

    if ! command -v paru >/dev/null 2>&1 || ! command -v mkarchroot >/dev/null 2>&1 || \
       ! command -v makechrootpkg >/dev/null 2>&1; then
        echo "[ERROR] paru and devtools (mkarchroot, makechrootpkg) are required to build Pamac in a chroot." >&2
        return 1
    fi

    sudo pacman -Syu --noconfirm || return 1

    mkdir -p "${helper_build_dir}"
    cp -f "${pacman_conf}" "${helper_pacman_conf}"
    if ! grep -q '^\[local-repo\]$' "${helper_pacman_conf}"; then
        printf '\n[local-repo]\nSigLevel = Optional TrustAll\nServer = file://%s\n' \
            "${local_repo}" >> "${helper_pacman_conf}"
    fi

    # paru's chroot mode uses devtools and requires its output repo to be
    # declared in pacman.conf. Seed/update that repo with packages already
    # assembled for this ISO before building Pamac into it.
    for package_file in "${local_repo}"/*.pkg.tar.*; do
        [ -f "${package_file}" ] || continue
        [[ "${package_file}" == *.sig ]] && continue
        local_packages+=("${package_file}")
    done
    if ((${#local_packages[@]})); then
        repo-add "${local_repo}/local-repo.db.tar.gz" "${local_packages[@]}" || return 1
        ensure_symlink local-repo.db.tar.gz "${local_repo}/local-repo.db"
    fi

    # paru installs the built packages on the build host with this pacman.conf. On a fresh host the
    # databases of its extra repositories (multilib, chaotic-aur) were never downloaded, and pacman
    # stopped with "could not find database" after Pamac had been built. Download them first.
    sudo pacman --config "${helper_pacman_conf}" -Sy || return 1

    echo "[INFO] Downloading libpamac-aur and pamac-aur from the AUR and building them with paru in a devtools chroot..."
    paru --config "${helper_pacman_conf}" -Syy --mode=aur --noconfirm --skipreview \
        --rebuild=all --redownload=all --localrepo=local-repo \
        --chroot="${helper_build_dir}" libpamac-aur pamac-aur || return 1

    for package_file in "${local_repo}"/libpamac-aur-*.pkg.tar.*; do
        [ -f "${package_file}" ] || continue
        [[ "${package_file}" == *.sig ]] && continue
        mkdir -p "${AUR_CACHE_DIR}/packages/${target_arch}/libpamac-aur"
        cp -a "${package_file}" "${AUR_CACHE_DIR}/packages/${target_arch}/libpamac-aur/"
    done
    for package_file in "${local_repo}"/pamac-aur-*.pkg.tar.*; do
        [ -f "${package_file}" ] || continue
        [[ "${package_file}" == *.sig ]] && continue
        mkdir -p "${AUR_CACHE_DIR}/packages/${target_arch}/pamac-aur"
        cp -a "${package_file}" "${AUR_CACHE_DIR}/packages/${target_arch}/pamac-aur/"
    done

    compgen -G "${AUR_CACHE_DIR}/packages/${target_arch}/libpamac-aur/libpamac-aur-*.pkg.tar.*" >/dev/null && \
        compgen -G "${AUR_CACHE_DIR}/packages/${target_arch}/pamac-aur/pamac-aur-*.pkg.tar.*" >/dev/null
}

build_cached_aur_package() {
    local aur_name="$1"
    local package_glob="$2"
    local target_arch="${3:-x86_64-v3}"
    local skip_runtime_deps="${4:-0}"
    local cache_source="${AUR_CACHE_DIR}/sources/${aur_name}"
    local cache_packages="${AUR_CACHE_DIR}/packages/${target_arch}/${aur_name}"

    if ((NO_COMPILE)); then
        if ! compgen -G "${cache_packages}/${package_glob}" >/dev/null; then
            echo "[ERROR] --no-compile is active, but ${aur_name} is not present in the ${target_arch} package cache." >&2
            return 1
        fi
        echo "[INFO] Reusing cached ${aur_name} package for ${target_arch}; compilation is disabled."
        return 0
    fi

    mkdir -p "${cache_packages}"
    if [ ! -d "${cache_source}/.git" ] || \
       ! compgen -G "${cache_packages}/${package_glob}" >/dev/null; then
        mkdir -p "${AUR_CACHE_DIR}/sources"
        if [ ! -d "${cache_source}/.git" ]; then
            git clone --depth=1 "https://aur.archlinux.org/${aur_name}.git" "${cache_source}"
        fi

        # makepkg --syncdeps invokes sudo from inside makepkg. On systems
        # using a per-parent sudo timestamp that is a different ticket from
        # the one authenticated by this script, so it can unexpectedly prompt
        # (or time out in a non-interactive build). Resolve dependencies here,
        # from the main build process, while its one sudo ticket is active.
        local -a aur_sync_deps=()
        local aur_srcinfo
        aur_srcinfo="$(cd "${cache_source}" && makepkg --printsrcinfo)" || return 1
        mapfile -t aur_sync_deps < <(
            printf '%s\n' "${aur_srcinfo}" | awk -v build_only="${skip_runtime_deps}" '
                $1 == "pkgname" { provided[$3] = 1 }
                $1 == "depends" || $1 == "makedepends" || $1 == "checkdepends" {
                    if (build_only == "1" && $1 == "depends") next
                    dependency = $3
                    sub(/[<=>].*$/, "", dependency)
                    if (dependency != "") dependencies[dependency] = 1
                }
                END {
                    for (dependency in dependencies)
                        if (!(dependency in provided)) print dependency
                }
            ' | sort -u
        )
        if [ "${#aur_sync_deps[@]}" -gt 0 ]; then
            echo "[INFO] Installing dependencies for ${aur_name} with sudo from the build script..."
            sudo pacman -S --needed --noconfirm "${aur_sync_deps[@]}" || return 1
        fi

        # The AUR release uses ki18n_wrap_ui() to generate ui_kcm.h, but
        # does not declare that kcm.cpp depends on the generated header.
        # Under a highly parallel makepkg build the C++ compile can start
        # while the header is still empty, producing misleading missing-Ui
        # and missing-Qt-widget errors. Make the generated-header dependency
        # explicit in the package recipe before its source is configured.
        if [ "${aur_name}" = "inputactions-kwin" ] && ! grep -Fq 'OBJECT_DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/ui_kcm.h"' "${cache_source}/PKGBUILD"; then
            sed -i '/^  cmake "${cmake_options\[@\]}"$/i\  sed -i '\''/ki18n_wrap_ui(inputactions_kwin_kcm_SRCS kcm.ui)/a set_source_files_properties(kcm.cpp PROPERTIES OBJECT_DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/ui_kcm.h")'\'' "$srcdir/src/kcm/CMakeLists.txt"' "${cache_source}/PKGBUILD"
        fi
        echo "[INFO] Building AUR package ${aur_name} for ${target_arch}..."

        local old_cflags="${CFLAGS:-}"
        local old_cxxflags="${CXXFLAGS:-}"
        case "${target_arch}" in
            x86_64-v3)
                export CFLAGS="-march=x86-64-v3 -O2 -pipe -fno-plt"
                export CXXFLAGS="-march=x86-64-v3 -O2 -pipe -fno-plt"
                ;;
            x86_64-v2)
                export CFLAGS="-march=x86-64-v2 -O2 -pipe -fno-plt"
                export CXXFLAGS="-march=x86-64-v2 -O2 -pipe -fno-plt"
                ;;
        esac

        # Dependencies were resolved above through pacman. Skip makepkg's
        # second dependency transaction: it cannot resolve split-package
        # dependencies (for example klassy-qt5 -> klassy) until the package
        # being built has been installed, and would invoke sudo again. This
        # only skips host-side dependency installation: all split package
        # outputs are copied into local-repo and installed in the ISO build.
        # Packages with skip_runtime_deps intentionally leave AUR-only runtime
        # dependencies for the ISO's local repository as before.
        local -a makepkg_args=(-f --noconfirm --nodeps)
        (cd "${cache_source}" && MAKEFLAGS="${MAKEFLAGS}" CMAKE_BUILD_PARALLEL_LEVEL="${CMAKE_BUILD_PARALLEL_LEVEL}" makepkg "${makepkg_args[@]}") || {
            export CFLAGS="${old_cflags}"
            export CXXFLAGS="${old_cxxflags}"
            return 1
        }

        export CFLAGS="${old_cflags}"
        export CXXFLAGS="${old_cxxflags}"
        cp -a "${cache_source}/"${package_glob} "${cache_packages}/"
    else
        echo "[INFO] Using cached AUR package ${aur_name} for ${target_arch}."
    fi
}

build_x86_64_v3() { build_target "x86_64-v3"; }
build_x86_64_v2() { build_target "x86_64-v2"; }
build_arm64() { build_target "arm64"; }

build_target() {
    local target="$1"
    local profile_dir="${BASE_DIR}/build-profiles/${target}"
    local work_dir="${WORK_BASE}/${target}"
    local out_dir="${OUT_DIR}"
    local profile_build
    local work_arch
    local iso_path

    if [ ! -d "${profile_dir}" ]; then
        echo "[ERROR] Profile directory not found: ${profile_dir}"
        exit 1
    fi

    case "${target}" in
        arm64) work_arch="aarch64" ;;
        *)     work_arch="x86_64" ;;
    esac

    if [ "${target}" = "arm64" ] && [[ "$(uname -m)" != "x86_64" && "$(uname -m)" != "aarch64" ]]; then
        echo "[ERROR] ARM64 builds are supported only on aarch64 or x86_64 with QEMU user-mode." >&2
        return 1
    fi

    case "${target}" in
        x86_64-v3) require_host_isa_level v3 || return 1 ;;
        x86_64-v2) require_host_isa_level v2 || return 1 ;;
    esac

    local host_arch
    host_arch="$(uname -m)"

    echo "============================================================"
    echo "  Building ISO: ${target}"
    echo "  Work directory: ${work_dir}"
    echo "  Output directory: ${out_dir}"
    echo "  Parallel jobs: ${BUILD_JOBS}"
    if [ "${host_arch}" = "${work_arch}" ]; then
        echo "  Execution mode: Native systemd-nspawn (${host_arch} = ${work_arch}) [No QEMU emulation - high performance]"
    else
        echo "  Execution mode: ARM64 cross-build via QEMU/binfmt (${host_arch} -> ${work_arch})"
    fi
    echo "============================================================"

    # Safe unmount of leftover submounts in work directory (proc, dev, sys, tmp etc)
    if [ -d "${work_dir}" ]; then
        echo "[INFO] Cleaning up mount points in ${work_dir}..."
        unmount_mounts_below "${work_dir}" "${REAL_BASE_DIR}/work/${target}" || return 1
    fi

    sudo rm -rf "${work_dir}"
    mkdir -p "${work_dir}/${work_arch}/airootfs" "${out_dir}"
    check_space "${work_dir}"

    if ! command -v mkarchiso >/dev/null 2>&1; then
        echo "[ERROR] mkarchiso is not installed. Install it with: sudo pacman -S archiso"
        exit 1
    fi

    profile_build="${work_dir}/profile_tmp"
    rm -rf "${profile_build}"
    mkdir -p "${profile_build}"
    cp -a "${profile_dir}/." "${profile_build}/"

    # Keep mkarchiso's package cache outside the disposable work directory so
    # interrupted downloads can resume on the next build attempt.
    if [ -f "${profile_build}/pacman.conf" ]; then
        local build_pkg_cache="${AUR_CACHE_DIR}/pacman-cache/${target}"
        mkdir -p "${build_pkg_cache}"
        if grep -Eq '^[[:space:]]*CacheDir[[:space:]]*=' "${profile_build}/pacman.conf"; then
            sed -i -E "s#^[[:space:]]*CacheDir[[:space:]]*=.*#CacheDir = ${build_pkg_cache}#" \
                "${profile_build}/pacman.conf"
        else
            sed -i "/^\[options\]/a CacheDir = ${build_pkg_cache}" \
                "${profile_build}/pacman.conf"
        fi

        # Large desktop images pull several gigabytes, and pacman's default
        # low-speed cutoff can reject healthy but slow mirrors mid-download.
        # Keep parallelism modest so one congested mirror doesn't stall many
        # package transfers at once.
        if grep -Eq '^[[:space:]]*ParallelDownloads[[:space:]]*=' "${profile_build}/pacman.conf"; then
            sed -i -E 's/^[[:space:]]*ParallelDownloads[[:space:]]*=.*/ParallelDownloads = 2/' \
                "${profile_build}/pacman.conf"
        else
            sed -i '/^\[options\]/a ParallelDownloads = 2' "${profile_build}/pacman.conf"
        fi
        if ! grep -Eq '^[[:space:]]*DisableDownloadTimeout([[:space:]]|$)' "${profile_build}/pacman.conf"; then
            sed -i '/^\[options\]/a DisableDownloadTimeout' "${profile_build}/pacman.conf"
        fi
    fi

    if [ "${target}" = "arm64" ]; then
        rank_arm64_mirrors "${profile_build}/pacman.conf" || return 1
    fi

    if [ "${target}" = "arm64" ] && [ "${host_arch}" = "x86_64" ]; then
        build_arm64_aur_packages "${profile_build}" || {
            echo "[ERROR] Failed to build missing ARM64 AUR packages through QEMU." >&2
            return 1
        }
    fi

    if [ -f "${profile_build}/pacman.conf" ] && \
       ! pacman-conf --config "${profile_build}/pacman.conf" --repo-list >/dev/null; then
        echo "[ERROR] Could not load repositories from pacman.conf. Check the mirrorlist dependencies on the build host." >&2
        return 1
    fi

    # CachyOS's `calamares` package resolves to `cachyos-calamares` in v3,
    # which owns /etc/calamares. Never pre-populate that path in either x86
    # profile: pacman then aborts with a conflicting-files transaction error.
    # Synapse keeps its configuration in a private payload and overlays it
    # after the package has been installed.
    rm -rf "${profile_build}/airootfs/etc/calamares"

    if [ "${target}" = "x86_64-v3" ] || [ "${target}" = "x86_64-v2" ] || [ "${target}" = "arm64" ]; then
        mkdir -p "${profile_build}/airootfs"
        [ -d "${BASE_DIR}/installer-assets/airootfs" ] && cp -a "${BASE_DIR}/installer-assets/airootfs/." "${profile_build}/airootfs/"
        if [ -f "${BASE_DIR}/Synapse-Run/synapse-run" ]; then
            install -d -m 0755 "${profile_build}/airootfs/usr/local/bin" "${profile_build}/airootfs/etc/skel/.local/bin"
            install -m 0755 "${BASE_DIR}/Synapse-Run/synapse-run" "${profile_build}/airootfs/usr/local/bin/synapse-run"
            install -m 0755 "${BASE_DIR}/Synapse-Run/synapse-run" "${profile_build}/airootfs/etc/skel/.local/bin/synapse-run"
        fi

        if [ "${target}" = "x86_64-v2" ]; then
            # The compatibility ISO is Arch/Chaotic only. Strip the CachyOS
            # repo selector and identify the base system as Arch-derived.
            rm -f "${profile_build}/airootfs/usr/local/bin/synapse-select-cachyos-repo"
            if [ -f "${profile_build}/airootfs/etc/os-release" ]; then
                sed -i 's/^ID_LIKE=.*/ID_LIKE="arch"/' "${profile_build}/airootfs/etc/os-release"
            fi
        fi

        # Deploy installer assets (branding, modules, scripts, skel-config) to payload location
        local payload_dir="${profile_build}/airootfs/usr/local/share/synapse-installer/calamares"
        mkdir -p "${payload_dir}"
        [ -d "${BASE_DIR}/branding" ] && cp -a "${BASE_DIR}/branding" "${payload_dir}/"
        [ -d "${BASE_DIR}/modules" ] && cp -a "${BASE_DIR}/modules" "${payload_dir}/"
        [ -d "${BASE_DIR}/scripts" ] && cp -a "${BASE_DIR}/scripts" "${payload_dir}/"
        [ -d "${BASE_DIR}/oobe" ] && cp -a "${BASE_DIR}/oobe" "${payload_dir}/"

        # Bundle requested Plasma widgets in the live ISO and installer payload.
        local plasmoid_cache="${AUR_CACHE_DIR}/plasmoids"
        mkdir -p "${plasmoid_cache}"
        if [ ! -d "${plasmoid_cache}/launchpad-plasma/.git" ]; then
            git clone --depth 1 https://github.com/adhec/launchpad-plasma.git \
                "${plasmoid_cache}/launchpad-plasma"
        else
            git -C "${plasmoid_cache}/launchpad-plasma" pull --ff-only
        fi
        if [ ! -d "${plasmoid_cache}/kMenu/.git" ]; then
            git clone --depth 1 https://github.com/51n7/kMenu.git \
                "${plasmoid_cache}/kMenu"
        else
            git -C "${plasmoid_cache}/kMenu" pull --ff-only
        fi
        if [ ! -d "${plasmoid_cache}/Plasma-AppBay/.git" ]; then
            git clone --depth 1 https://github.com/zayronxio/Plasma-AppBay.git \
                "${plasmoid_cache}/Plasma-AppBay"
        else
            git -C "${plasmoid_cache}/Plasma-AppBay" pull --ff-only
        fi
        if [ ! -d "${plasmoid_cache}/plasma-drawer/.git" ]; then
            git clone --depth 1 https://github.com/p-connor/plasma-drawer.git \
                "${plasmoid_cache}/plasma-drawer"
        else
            git -C "${plasmoid_cache}/plasma-drawer" pull --ff-only
        fi
        mkdir -p "${payload_dir}/plasmoids/launchpadPlasma" \
                 "${payload_dir}/plasmoids/org.51n7.kMenu" \
                 "${payload_dir}/plasmoids/Plasma.AppBay" \
                 "${payload_dir}/plasmoids/p-connor.plasma-drawer" \
                 "${profile_build}/airootfs/usr/share/plasma/plasmoids/launchpadPlasma" \
                 "${profile_build}/airootfs/usr/share/plasma/plasmoids/org.51n7.kMenu" \
                 "${profile_build}/airootfs/usr/share/plasma/plasmoids/Plasma.AppBay" \
                 "${profile_build}/airootfs/usr/share/plasma/plasmoids/p-connor.plasma-drawer"
        cp -a "${plasmoid_cache}/launchpad-plasma/package/." \
            "${payload_dir}/plasmoids/launchpadPlasma/"
        cp -a "${plasmoid_cache}/kMenu/package/." \
            "${payload_dir}/plasmoids/org.51n7.kMenu/"
        cp -a "${plasmoid_cache}/Plasma-AppBay/contents" \
              "${plasmoid_cache}/Plasma-AppBay/metadata.json" \
              "${plasmoid_cache}/Plasma-AppBay/LICENSE" \
            "${payload_dir}/plasmoids/Plasma.AppBay/"
        cp -a "${plasmoid_cache}/plasma-drawer/contents" \
              "${plasmoid_cache}/plasma-drawer/metadata.desktop" \
            "${payload_dir}/plasmoids/p-connor.plasma-drawer/"
        cp -a "${plasmoid_cache}/launchpad-plasma/package/." \
            "${profile_build}/airootfs/usr/share/plasma/plasmoids/launchpadPlasma/"
        cp -a "${plasmoid_cache}/kMenu/package/." \
            "${profile_build}/airootfs/usr/share/plasma/plasmoids/org.51n7.kMenu/"
        cp -a "${plasmoid_cache}/Plasma-AppBay/contents" \
              "${plasmoid_cache}/Plasma-AppBay/metadata.json" \
              "${plasmoid_cache}/Plasma-AppBay/LICENSE" \
            "${profile_build}/airootfs/usr/share/plasma/plasmoids/Plasma.AppBay/"
        cp -a "${plasmoid_cache}/plasma-drawer/contents" \
              "${plasmoid_cache}/plasma-drawer/metadata.desktop" \
            "${profile_build}/airootfs/usr/share/plasma/plasmoids/p-connor.plasma-drawer/"

        # Bundle the separately maintained Synapse Shutdown application so
        # the installed system can deploy it from the Calamares payload.
        local shutdown_source="${BASE_DIR}/synapse-shutdown"
        if [ -d "${shutdown_source}" ]; then
            mkdir -p "${payload_dir}/synapse-shutdown"
            cp -a "${shutdown_source}/main.py" "${payload_dir}/synapse-shutdown/"
            [ -d "${shutdown_source}/kwin-script" ] && cp -a "${shutdown_source}/kwin-script" "${payload_dir}/synapse-shutdown/"
        else
            echo "[WARNING] Synapse Shutdown source not found at ${shutdown_source}; skipping its payload."
        fi
        [ -d "${BASE_DIR}/skel-config" ] && cp -a "${BASE_DIR}/skel-config" "${payload_dir}/"
        [ -f "${BASE_DIR}/settings.conf" ] && cp -a "${BASE_DIR}/settings.conf" "${payload_dir}/"

        # Deploy OOBE executable, service and desktop files if present
        if [ -d "${BASE_DIR}/oobe" ]; then
            install -d -m 0755 "${profile_build}/airootfs/usr/bin" \
                                "${profile_build}/airootfs/usr/share/applications" \
                                "${profile_build}/airootfs/etc/systemd/system"
            [ -f "${BASE_DIR}/oobe/synapse-oobe.py" ] && install -m 0755 "${BASE_DIR}/oobe/synapse-oobe.py" "${profile_build}/airootfs/usr/bin/synapse-oobe"
            [ -f "${BASE_DIR}/oobe/synapse-oobe.desktop" ] && install -m 0644 "${BASE_DIR}/oobe/synapse-oobe.desktop" "${profile_build}/airootfs/usr/share/applications/synapse-oobe.desktop"
            [ -f "${BASE_DIR}/oobe/synapse-oobe.service" ] && install -m 0644 "${BASE_DIR}/oobe/synapse-oobe.service" "${profile_build}/airootfs/etc/systemd/system/synapse-oobe.service"
        fi

        # Deploy architecture-specific Calamares Boost libraries (x86_64 vs arm64)
        local lib_arch_dir="${BASE_DIR}/packages/calamares-libs/x86_64"
        [ "${target}" = "arm64" ] && lib_arch_dir="${BASE_DIR}/packages/calamares-libs/arm64"
        if [ -d "${lib_arch_dir}" ]; then
            mkdir -p "${profile_build}/airootfs/usr/lib/calamares" "${payload_dir}/libs"
            cp -a "${lib_arch_dir}/." "${profile_build}/airootfs/usr/lib/calamares/" 2>/dev/null || true
            cp -a "${lib_arch_dir}/." "${payload_dir}/libs/" 2>/dev/null || true
            echo "[INFO] Deployed older Calamares libraries for ${target} from ${lib_arch_dir}."

            # Create soname symlink chain inside the private Calamares library directory.
            # With LD_LIBRARY_PATH=/usr/lib/calamares set by synapse-installer, the dynamic
            # linker finds libboost_python314.so.1.91.0 here BEFORE /usr/lib, so Calamares
            # uses its own bundled 1.91.0. The global /usr/lib/libboost*.so.1.92.0 is left
            # untouched and continues to be used by everything else on the system.
            local cal_lib_dir="${profile_build}/airootfs/usr/lib/calamares"
            for versioned_so in "${cal_lib_dir}"/libboost_*.so.*.*; do
                [ -f "$versioned_so" ] || continue
                local basename_so
                basename_so=$(basename "$versioned_so")
                # e.g. libboost_python314.so.1.91.0 → soname = libboost_python314.so.1
                local soname
                soname=$(echo "$basename_so" | sed -E 's/^(lib[^.]+\.so)\.([0-9]+)(\..*)?$/\1.\2/')
                if [ "$soname" != "$basename_so" ]; then
                    ensure_symlink "$basename_so" "${cal_lib_dir}/${soname}"
                    echo "[INFO] Symlink: ${soname} → ${basename_so} (in /usr/lib/calamares/)"
                fi
            done
        fi

        install -d -m 0755 "${profile_build}/airootfs/etc/sudoers.d"
        printf '%s\n' 'synapse ALL=(ALL) NOPASSWD: ALL' \
            > "${profile_build}/airootfs/etc/sudoers.d/10-liveuser"
        chmod 0440 "${profile_build}/airootfs/etc/sudoers.d/10-liveuser"
    fi

    setup_profile_config "${target}" "${profile_build}"

    iso_path="$(
        declare -A file_permissions=()
        source "${profile_build}/profiledef.sh"
        printf '%s-%s-%s.iso' "${iso_name}" "${iso_version}" "${arch}"
    )"
    iso_path="${out_dir}/${iso_path}"

    # Guard the package transaction. Airootfs is copied before pacstrap, so
    # even one Calamares-owned file here makes cachyos-calamares fail to install.
    if [ -e "${profile_build}/airootfs/etc/calamares" ]; then
        echo "[ERROR] /etc/calamares must not be pre-populated in the ISO profile."
        echo "[ERROR] Keep Synapse files under /usr/local/share/synapse-installer/calamares."
        return 1
    fi
    if [ ! -f "${profile_build}/airootfs/usr/local/share/synapse-installer/calamares/settings.conf" ]; then
        echo "[ERROR] Synapse Calamares payload is missing settings.conf."
        return 1
    fi

    local mkarchiso_args=("-v" "-w" "${work_dir}" "-o" "${out_dir}")
    if [ -f "${profile_build}/pacman.conf" ]; then
        mkarchiso_args+=("-C" "${profile_build}/pacman.conf")
    fi

    local mkarchiso_path="${PATH}"
    if [ "${target}" = "arm64" ]; then
        mkdir -p "${work_dir}/bin"
        cat > "${work_dir}/bin/grub-mkstandalone" <<'EOF_GRUB_WRAPPER'
#!/usr/bin/env bash
set -euo pipefail
real_grub="/usr/bin/grub-mkstandalone"
is_arm64=0
for a in "$@"; do
    [[ "$a" == "arm64-efi" ]] && is_arm64=1
done
if [[ "$is_arm64" -eq 1 && -d /usr/lib/grub/arm64-efi ]]; then
    args=()
    for a in "$@"; do
        if [[ "$a" == --modules=* ]]; then
            mods="${a#--modules=}"
            filtered=()
            for m in $mods; do
                if [[ -f "/usr/lib/grub/arm64-efi/${m}.mod" ]]; then
                    filtered+=("$m")
                fi
            done
            args+=("--modules=${filtered[*]}")
        else
            args+=("$a")
        fi
    done
    exec "$real_grub" "${args[@]}"
fi
exec "$real_grub" "$@"
EOF_GRUB_WRAPPER
        chmod 0755 "${work_dir}/bin/grub-mkstandalone"
        mkarchiso_path="${work_dir}/bin:${PATH}"
    fi

    if ! (cd "${work_dir}" && sudo env "PATH=${mkarchiso_path}" "BUILD_JOBS=${BUILD_JOBS}" mkarchiso "${mkarchiso_args[@]}" "${profile_build}"); then
        echo "[ERROR] Failed to build: ${target}"
        return 1
    fi

    if [ "${target}" != "arm64" ]; then
        if ! validate_iso_boot_images "${iso_path}"; then
            echo "[ERROR] The ISO is incomplete or is missing one of the boot entries (BIOS or UEFI)." >&2
            return 1
        fi
    fi

    echo "[SUCCESS] ISO created successfully: ${target} -> ${out_dir}"
}

case "${TARGET}" in
    v3|x86_64-v3)
        build_x86_64_v3
        ;;
    v2|x86_64-v2)
        build_x86_64_v2
        ;;
    arm64|aarch64)
        build_arm64
        ;;
    all)
        build_x86_64_v3
        build_x86_64_v2
        build_arm64
        echo "[SUCCESS] All ISO images were created in ${OUT_DIR}!"
        ;;
    *)
        exit 1
        ;;
esac
