#!/bin/bash
# Synapse Linux Multi-Architecture ISO Builder (Bind-Mount Safe & Local)
# Usage: ./build-iso.sh [v3|v2|arm64|all] [-j N|--jobs N]

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
REAL_BASE_DIR="$SCRIPT_DIR"
MOUNT_POINT=""
AUR_CACHE_DIR="${REAL_BASE_DIR}/.cache/synapse-aur"
SUDO_KEEPALIVE_PID=""
BUILD_JOBS="${BUILD_JOBS:-$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)}"
TARGET="v3"
TARGET_SET=0

ensure_symlink() {
    local target="$1" link="$2"
    if [ -L "$link" ] && [ "$(readlink -- "$link")" = "$target" ]; then
        return 0
    fi
    if [ -e "$link" ] && [ ! -L "$link" ]; then
        echo "[ERROR] Не мога да създам symlink: целевият път вече съществува и не е symlink: $link" >&2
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
        printf '[ERROR] Липсват задължителни команди: %s\n' "${missing[*]}" >&2
        return 1
    fi
}

show_usage() {
    printf 'Usage: %s [v3|v2|arm64|all] [-j N|--jobs N]\n' "${0##*/}"
    printf '       Default jobs: %s (override with --jobs or BUILD_JOBS)\n' "$BUILD_JOBS"
}

while (($#)); do
    case "$1" in
        -j|--jobs)
            if (($# < 2)); then
                echo "[ERROR] Опцията $1 изисква брой нишки." >&2
                show_usage >&2
                exit 2
            fi
            BUILD_JOBS="$2"
            shift 2
            ;;
        --jobs=*)
            BUILD_JOBS="${1#*=}"
            shift
            ;;
        -h|--help)
            show_usage
            exit 0
            ;;
        v3|v2|arm64|all|x86_64-v3|x86_64-v2|aarch64)
            if ((TARGET_SET)); then
                echo "[ERROR] Посочена е повече от една цел за компилация: $1" >&2
                show_usage >&2
                exit 2
            fi
            TARGET="$1"
            TARGET_SET=1
            shift
            ;;
        *)
            echo "[ERROR] Непознат аргумент: $1" >&2
            show_usage >&2
            exit 2
            ;;
    esac
done

if [[ ! "$BUILD_JOBS" =~ ^[1-9][0-9]*$ ]]; then
    echo "[ERROR] Броят нишки трябва да е положително цяло число: ${BUILD_JOBS}" >&2
    exit 2
fi

require_commands sudo mountpoint findmnt python3 mktemp mkdir cp install sed awk df tar pacman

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

ensure_repository_mirrorlists() {
    local target="$1"
    local need_cachyos=0
    local need_chaotic=0
    local mirrorlist
    local package_name
    local package_url
    local -a package_urls=()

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
        echo "[INFO] Липсват CachyOS mirrorlist файлове; настройвам ключа и изтеглям нужните пакети..."
        sudo pacman-key --recv-key F3B607488DB35A47 --keyserver keyserver.ubuntu.com || return 1
        sudo pacman-key --lsign-key F3B607488DB35A47 || return 1
        for package_name in cachyos-keyring cachyos-mirrorlist cachyos-v3-mirrorlist; do
            if ! pacman -Qq "${package_name}" >/dev/null 2>&1 || \
               { [ "${package_name}" != "cachyos-keyring" ] && [ ! -s "/etc/pacman.d/${package_name}" ]; }; then
                package_url="$(latest_cachyos_package_url "${package_name}")" || {
                    echo "[ERROR] Не успях да намеря ${package_name} в официалното CachyOS хранилище." >&2
                    return 1
                }
                package_urls+=("${package_url}")
            fi
        done
    fi

    if ((need_chaotic)); then
        echo "[INFO] Липсва Chaotic-AUR mirrorlist; настройвам ключа и изтеглям нужните пакети..."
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
            echo "[ERROR] Липсва ${mirrorlist} след автоматичното инсталиране." >&2
            return 1
        fi
    done
    if [ "${target}" = "x86_64-v3" ]; then
        for mirrorlist in /etc/pacman.d/cachyos-mirrorlist /etc/pacman.d/cachyos-v3-mirrorlist; do
            if [ ! -s "${mirrorlist}" ]; then
                echo "[ERROR] Липсва ${mirrorlist} след автоматичното инсталиране." >&2
                return 1
            fi
        done
    fi
}

ensure_host_build_dependencies() {
    echo "[INFO] Проверка и инсталиране на build зависимостите на хоста..."
    sudo pacman -S --needed --noconfirm archiso base-devel curl git grub pacman-contrib pacman-mirrorlist vulkan-headers || return 1
    require_commands curl git makepkg mkarchiso repo-add pacman-conf grub-install pacman-key
}

# mkarchiso may leave mounts under either the bind-mount alias or the real
# workspace path. Unmount deepest paths first so nested mounts cannot block rm.
unmount_mounts_below() {
    local mount_target
    local -a roots=("$@")
    local remaining

    while IFS= read -r mount_target; do
        [ -n "$mount_target" ] || continue
        echo "[INFO] Откачане на ${mount_target}..."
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
        echo "[ERROR] Остават активни точки на монтиране под работната папка:" >&2
        printf '%s\n' "$remaining" >&2
        return 1
    fi
}

# Функция за почистване при изход или грешка
cleanup() {
    if [ -n "${SUDO_KEEPALIVE_PID:-}" ]; then
        kill "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true
        wait "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true
    fi
    if [ -n "${MOUNT_POINT:-}" ] && mountpoint -q "$MOUNT_POINT" 2>/dev/null; then
        echo "[INFO] Отмонтиране на под-точки на монтиране..."
        unmount_mounts_below "${MOUNT_POINT}/work" "${REAL_BASE_DIR}/work" || true
        echo "[INFO] Отмонтиране на временната работна папка..."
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

if ! ensure_host_build_dependencies; then
    echo "[ERROR] Не успях да подготвя пакетните зависимости на build хоста." >&2
    exit 1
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

# Подготовка на безопасен път без интервали
if [[ "$REAL_BASE_DIR" =~ [[:space:]] ]]; then
    MOUNT_POINT="$(mktemp -d "${TMPDIR:-/tmp}/synapse-build.XXXXXX")"
    echo "[INFO] Открити са интервали в пътя. Създаване на bind-mount в ${MOUNT_POINT}..."
    if ! sudo mount --bind "$REAL_BASE_DIR" "$MOUNT_POINT"; then
        rmdir "$MOUNT_POINT" 2>/dev/null || true
        MOUNT_POINT=""
        echo "[ERROR] Неуспешно създаване на bind-mount за пътя на проекта." >&2
        exit 1
    fi
    BASE_DIR="$MOUNT_POINT"
else
    BASE_DIR="$REAL_BASE_DIR"
fi

OUT_DIR="${BASE_DIR}/out"
WORK_BASE="${BASE_DIR}/work"

# Ensure the build output and temporary work directories exist before use.
mkdir -p "$OUT_DIR" "$WORK_BASE"

check_space() {
    local path="$1"
    local min_gb=20
    if [ -e "$path" ] || mkdir -p "$path" 2>/dev/null; then
        local free_kb
        free_kb=$(df -Pk "$path" | tail -n1 | awk '{print $4}')
        if [ "$free_kb" -lt $((min_gb * 1024 * 1024)) ]; then
            echo "[WARNING] По-малко от ${min_gb}GB свободно място в ${path}."
        fi
    fi
}

setup_profile_config() {
    local target="$1"
    local profile_build="$2"
    local pkg_file="${profile_build}/packages.x86_64"

    [ "$target" = "arm64" ] && pkg_file="${profile_build}/packages.aarch64"

    echo "[INFO] Настройка на профила за: ${target}..."

    # 1. Замяна на ядрата според архитекура/профила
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
            sed -i 's/linux-cachyos/linux/g' "${pkg_file}" 2>/dev/null || true
            sed -i 's/linux-zen/linux/g' "${pkg_file}" 2>/dev/null || true
            ;;
    esac

    # 1.5. Локален репозиторий за допълнителни пакети от AUR
    if [ "${target}" = "x86_64-v3" ] || [ "${target}" = "x86_64-v2" ]; then
        local local_repo="${profile_build}/local-repo"
        mkdir -p "${local_repo}"

        # Build or fetch Calamares package according to CALAMARES_SOURCE (auto/precompiled/aur)
        local calamares_source="${CALAMARES_SOURCE:-auto}"
        if [ "${calamares_source}" = "precompiled" ]; then
            fetch_precompiled_calamares "${target}" "${local_repo}"
        else
            if command -v makepkg >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
                if ! build_cached_aur_package calamares-git 'calamares-git-*.pkg.tar.*' "${target}"; then
                    echo "[WARNING] Компилирането на Calamares от AUR се провали. Изтегляне на прекомпилиран пакет..."
                    fetch_precompiled_calamares "${target}" "${local_repo}"
                else
                    cp -a "${AUR_CACHE_DIR}/packages/${target}/calamares-git/"calamares-git-*.pkg.tar.* "${local_repo}/" 2>/dev/null || true
                fi
            else
                fetch_precompiled_calamares "${target}" "${local_repo}"
            fi
        fi

        # KZones is distributed as an AUR repository package
        if command -v makepkg >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
            build_cached_aur_package kwin-scripts-kzones 'kwin-scripts-kzones-*.pkg.tar.*' "${target}" 2>/dev/null || true
            cp -a "${AUR_CACHE_DIR}/packages/${target}/kwin-scripts-kzones/"kwin-scripts-kzones-*.pkg.tar.* "${local_repo}/" 2>/dev/null || true
        fi

        # kernel-manager from AUR.  Build it for both x86 profiles so the
        # binary is linked against the libalpm ABI shipped in this ISO.
        # The repository package may still reference the removed
        # alpm_pkg_get_installed_db() symbol while libalpm is already .16.
        if { [ "${target}" = "x86_64-v2" ] || [ "${target}" = "x86_64-v3" ]; } && command -v makepkg >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
            build_cached_aur_package kernel-manager 'kernel-manager-*.pkg.tar.*' "${target}" 2>/dev/null || true
            cp -a "${AUR_CACHE_DIR}/packages/${target}/kernel-manager/"kernel-manager-*.pkg.tar.* "${local_repo}/" 2>/dev/null || true
        fi

        # Build packages that used to be copied as precompiled Git LFS
        # archives. Keep the package recipes in AUR as the single source.
        if command -v makepkg >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
            for aur_pkg in klassy kpatch; do
                if ! build_cached_aur_package "${aur_pkg}" "${aur_pkg}-*.pkg.tar.*" "${target}"; then
                    echo "[ERROR] Неуспешно компилиране на задължителния AUR пакет ${aur_pkg}." >&2
                    return 1
                fi
                cp -a "${AUR_CACHE_DIR}/packages/${target}/${aur_pkg}/"${aur_pkg}-*.pkg.tar.* "${local_repo}/"
            done
        else
            echo "[ERROR] makepkg и git са нужни за компилиране на klassy и kpatch от AUR." >&2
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
                    echo "[ERROR] Неуспешно компилиране на задължителния AUR пакет ${aur_pkg}." >&2
                    return 1
                }
                cp -a "${AUR_CACHE_DIR}/packages/${target}/${aur_pkg}/"${aur_pkg}-*.pkg.tar.* "${local_repo}/"
            done
        else
            echo "[ERROR] makepkg и git са нужни за EnvyControl и Optimus GPU Switcher." >&2
            return 1
        fi


        local local_packages=()
        for pkg in "${local_repo}"/*.pkg.tar.*; do
            [ -f "$pkg" ] || continue
            [[ "$pkg" == *.sig ]] && continue
            local_packages+=("$pkg")
        done

        if [ "${#local_packages[@]}" -gt 0 ]; then
            repo-add "${local_repo}/local-repo.db.tar.gz" "${local_packages[@]}"
            [ ! -f "${local_repo}/local-repo.db.tar.gz" ] || ensure_symlink local-repo.db.tar.gz "${local_repo}/local-repo.db"
            [ ! -f "${local_repo}/local-repo.files.tar.gz" ] || ensure_symlink local-repo.files.tar.gz "${local_repo}/local-repo.files"
            if [ -f "${profile_build}/pacman.conf" ]; then
                echo "" >> "${profile_build}/pacman.conf"
                echo "[local-repo]" >> "${profile_build}/pacman.conf"
                echo "SigLevel = Optional TrustAll" >> "${profile_build}/pacman.conf"
                echo "Server = file://${local_repo}" >> "${profile_build}/pacman.conf"
            fi
        fi
    fi

    # 2. Подготовка на Syslinux (BIOS) файлове
    if [ "${target}" != "arm64" ]; then
        mkdir -p "${profile_build}/syslinux"
        if [ -d "/usr/lib/syslinux/bios" ]; then
            cp -a /usr/lib/syslinux/bios/*.bin "${profile_build}/syslinux/" 2>/dev/null || true
            cp -a /usr/lib/syslinux/bios/*.c32 "${profile_build}/syslinux/" 2>/dev/null || true
        else
            echo "[INFO] Изтегляне на Syslinux файлове локално..."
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
}

fetch_precompiled_calamares() {
    local target="$1"
    local local_repo="$2"
    echo "[INFO] Изтегляне на прекомпилиран Calamares пакет за ${target}..."
    local cal_tmp
    cal_tmp=$(sudo mktemp -d)
    sudo chmod 777 "${cal_tmp}"
    if sudo pacman -Sw --noconfirm --cachedir "${cal_tmp}" cachyos-calamares 2>/dev/null || \
       sudo pacman -Sw --noconfirm --cachedir "${cal_tmp}" calamares 2>/dev/null; then
        for pkg in "${cal_tmp}"/*.pkg.tar.*; do
            [ -f "$pkg" ] || continue
            [[ "$pkg" == *.sig ]] && continue
            cp -a "$pkg" "${local_repo}/" 2>/dev/null || true
        done
        echo "[SUCCESS] Успешно изтеглен прекомпилиран Calamares за ${target}."
    else
        echo "[WARNING] Не успя изтеглянето на прекомпилиран Calamares."
    fi
    sudo rm -rf "${cal_tmp}"
}

build_cached_aur_package() {
    local aur_name="$1"
    local package_glob="$2"
    local target_arch="${3:-x86_64-v3}"
    local skip_runtime_deps="${4:-0}"
    local cache_source="${AUR_CACHE_DIR}/sources/${aur_name}"
    local cache_packages="${AUR_CACHE_DIR}/packages/${target_arch}/${aur_name}"

    mkdir -p "${cache_packages}"
    # kernel-manager is intentionally rebuilt every time: a cached package
    # can have been produced before the libalpm ABI fix below.
    if [ "${aur_name}" = "kernel-manager" ] || ! compgen -G "${cache_packages}/${package_glob}" >/dev/null; then
        mkdir -p "${AUR_CACHE_DIR}/sources"
        if [ ! -d "${cache_source}/.git" ]; then
            git clone --depth=1 "https://aur.archlinux.org/${aur_name}.git" "${cache_source}"
        fi

        # libalpm 16 removed alpm_pkg_get_installed_db().  CachyOS's current
        # kernel-manager source still conditionally uses it when the symbol
        # is declared by the header, which can produce a broken binary when
        # headers and library are from different snapshots.  Use the stable
        # database accessor and obtain its name explicitly.
        if [ "${aur_name}" = "kernel-manager" ]; then
            # Older CachyOS snapshots have this file; current kernel-manager
            # releases are rebranded and no longer contain that code path.
            if [ -f "${cache_source}/src/kernel.cpp" ]; then
                sed -i 's/const char\* pkg_installed_db = alpm_pkg_get_installed_db(local_pkg);/const char* pkg_installed_db = alpm_db_get_name(alpm_pkg_get_db(local_pkg));/' \
                    "${cache_source}/src/kernel.cpp"
            fi
        fi
        echo "[INFO] Компилиране на AUR пакет ${aur_name} за ${target_arch}..."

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

        local -a makepkg_args=(-f --noconfirm)
        # The widget's runtime dependencies are collected into the ISO's
        # local repo. In particular, envycontrol is AUR-only and cannot be
        # installed by the host pacman during makepkg --syncdeps.
        if [ "${skip_runtime_deps}" = "1" ]; then
            makepkg_args+=(--nodeps)
        else
            makepkg_args+=(--syncdeps)
        fi
        (cd "${cache_source}" && MAKEFLAGS="${MAKEFLAGS}" CMAKE_BUILD_PARALLEL_LEVEL="${CMAKE_BUILD_PARALLEL_LEVEL}" makepkg "${makepkg_args[@]}") || return 1

        export CFLAGS="${old_cflags}"
        export CXXFLAGS="${old_cxxflags}"
        cp -a "${cache_source}/"${package_glob} "${cache_packages}/"
    else
        echo "[INFO] Използване на кеширан AUR пакет ${aur_name} за ${target_arch}."
    fi
}

build_target() {
    local target="$1"
    local profile_dir="${BASE_DIR}/build-profiles/${target}"
    local work_dir="${WORK_BASE}/${target}"
    local out_dir="${OUT_DIR}"
    local profile_build
    local work_arch

    if [ ! -d "${profile_dir}" ]; then
        echo "[ERROR] Не е намерена директория за профила: ${profile_dir}"
        exit 1
    fi

    if [ "${target}" = "arm64" ] && [ "$(uname -m)" != "aarch64" ]; then
        echo "[ERROR] ARM64 образът трябва да се изгражда на aarch64 машина/VM."
        exit 1
    fi

    case "${target}" in
        arm64) work_arch="aarch64" ;;
        *)     work_arch="x86_64" ;;
    esac

    local host_arch
    host_arch="$(uname -m)"

    echo "============================================================"
    echo "  Сглобяване на ISO: ${target}"
    echo "  Работна папка: ${work_dir}"
    echo "  Изходна папка: ${out_dir}"
    echo "  Паралелни нишки: ${BUILD_JOBS}"
    if [ "${host_arch}" = "${work_arch}" ]; then
        echo "  Режим на работа: Нативен systemd-nspawn (${host_arch} = ${work_arch}) [Без QEMU емулация - висок пърформанс]"
    else
        echo "  Режим на работа: Крос-емулация с QEMU (${host_arch} -> ${work_arch})"
    fi
    echo "============================================================"

    # Safe unmount of leftover submounts in work directory (proc, dev, sys, tmp etc)
    if [ -d "${work_dir}" ]; then
        echo "[INFO] Почистване на точки на монтиране в ${work_dir}..."
        unmount_mounts_below "${work_dir}" "${REAL_BASE_DIR}/work/${target}" || return 1
    fi

    sudo rm -rf "${work_dir}"
    mkdir -p "${work_dir}/${work_arch}/airootfs" "${out_dir}"
    check_space "${work_dir}"

    if ! command -v mkarchiso >/dev/null 2>&1; then
        echo "[ERROR] mkarchiso не е инсталиран. Инсталирайте го с: sudo pacman -S archiso"
        exit 1
    fi

    profile_build="${work_dir}/profile_tmp"
    rm -rf "${profile_build}"
    mkdir -p "${profile_build}"
    cp -a "${profile_dir}/." "${profile_build}/"

    if [ -f "${profile_build}/pacman.conf" ] && \
       ! pacman-conf --config "${profile_build}/pacman.conf" --repo-list >/dev/null; then
        echo "[ERROR] Хранилищата в pacman.conf не могат да се заредят. Провери mirrorlist зависимостите на build хоста." >&2
        return 1
    fi

    # CachyOS's `calamares` package resolves to `cachyos-calamares`, which owns
    # /etc/calamares. Never pre-populate that path in a profile: pacman then
    # aborts the ISO build with a conflicting-files transaction error. Synapse
    # keeps its configuration in a private payload and customize_airootfs.sh
    # overlays it only after the package has been installed.
    rm -rf "${profile_build}/airootfs/etc/calamares"

    if [ "${target}" = "x86_64-v3" ] || [ "${target}" = "x86_64-v2" ] || [ "${target}" = "arm64" ]; then
        mkdir -p "${profile_build}/airootfs"
        [ -d "${BASE_DIR}/installer-assets/airootfs" ] && cp -a "${BASE_DIR}/installer-assets/airootfs/." "${profile_build}/airootfs/"

        # Deploy installer assets (branding, modules, scripts, skel-config) to payload location
        local payload_dir="${profile_build}/airootfs/usr/local/share/synapse-installer/calamares"
        mkdir -p "${payload_dir}"
        [ -d "${BASE_DIR}/branding" ] && cp -a "${BASE_DIR}/branding" "${payload_dir}/"
        [ -d "${BASE_DIR}/modules" ] && cp -a "${BASE_DIR}/modules" "${payload_dir}/"
        [ -d "${BASE_DIR}/scripts" ] && cp -a "${BASE_DIR}/scripts" "${payload_dir}/"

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
        mkdir -p "${payload_dir}/plasmoids/launchpadPlasma" \
                 "${payload_dir}/plasmoids/org.51n7.kMenu" \
                 "${profile_build}/airootfs/usr/share/plasma/plasmoids/launchpadPlasma" \
                 "${profile_build}/airootfs/usr/share/plasma/plasmoids/org.51n7.kMenu"
        cp -a "${plasmoid_cache}/launchpad-plasma/package/." \
            "${payload_dir}/plasmoids/launchpadPlasma/"
        cp -a "${plasmoid_cache}/kMenu/package/." \
            "${payload_dir}/plasmoids/org.51n7.kMenu/"
        cp -a "${plasmoid_cache}/launchpad-plasma/package/." \
            "${profile_build}/airootfs/usr/share/plasma/plasmoids/launchpadPlasma/"
        cp -a "${plasmoid_cache}/kMenu/package/." \
            "${profile_build}/airootfs/usr/share/plasma/plasmoids/org.51n7.kMenu/"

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
            echo "[INFO] Деплойнати са по-старите Calamares библиотеки за ${target} от ${lib_arch_dir}."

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
                    echo "[INFO] Symlink: ${soname} → ${basename_so} (в /usr/lib/calamares/)"
                fi
            done
        fi

        install -d -m 0755 "${profile_build}/airootfs/etc/sudoers.d"
        printf '%s\n' 'synapse ALL=(ALL) NOPASSWD: ALL' \
            > "${profile_build}/airootfs/etc/sudoers.d/10-liveuser"
        chmod 0440 "${profile_build}/airootfs/etc/sudoers.d/10-liveuser"
    fi

    setup_profile_config "${target}" "${profile_build}"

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

    if ! sudo env "BUILD_JOBS=${BUILD_JOBS}" mkarchiso "${mkarchiso_args[@]}" "${profile_build}"; then
        echo "[ERROR] Грешка при сглобяването на: ${target}"
        return 1
    fi

    echo "[SUCCESS] Успешно създадено ISO: ${target} -> ${out_dir}"
}

case "${TARGET}" in
    v3|x86_64-v3)
        build_target "x86_64-v3"
        ;;
    v2|x86_64-v2)
        build_target "x86_64-v2"
        ;;
    arm64|aarch64)
        build_target "arm64"
        ;;
    all)
        build_target "x86_64-v3"
        build_target "x86_64-v2"
        build_target "arm64"
        echo "[SUCCESS] Всички ISO образи са създадени в ${OUT_DIR}!"
        ;;
    *)
        exit 1
        ;;
esac
