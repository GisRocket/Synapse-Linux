# Synapse Linux — Handoff & Changelog за автора

Този файл описва направените промени, отстранените проблеми по build процеса и инсталатора `Calamares`, текущия статус на тестовете и какво остава да се довърши.

---

## 1. Какво е променено и защо

### A. Build система и Windows/WSL съвместимост (`build-iso.sh`, `.gitattributes`)
- **CRLF / LF line endings:** Windows Git (`core.autocrlf=true`) оставяше `\r\n` в shell скриптове и Linux конфигурации, което чупеше `build-iso.sh` (`$'\r': command not found`), `pam_permit.so\r` в PAM, и `two-step\r` в Plymouth.
  - Обновен е `.gitattributes` с `-text` правила за `.sh`, `.py`, `.conf`, `.cfg`, `.yaml`, `.yml`, `.service`, `.timer`, `.rules`, `PKGBUILD`, `packages.*`, `scripts/*` и бинарните скриптове под `installer-assets/airootfs/usr/local/{bin,sbin}/*`.
  - В `build-iso.sh` е добавено автоматично staging копиране към native `ext4` директория (`/home/builder/synapse/Synapse-Linux-master`), когато скриптът се стартира от Windows `9p` mount (`/mnt/c/...`), както и автоматично изчистване на `\r` от payload файловете.
- **Non-root build guard:** `build-iso.sh` проверява рано за `id -u == 0` и спира с ясно съобщение, защото `makepkg` отказва да се изпълнява като `root`.
- **AUR кеш и `pamac-aur` (`x86_64-v2`):**
  - `build_pamac_with_aur_helper()` първо проверява и преизползва вече компилираните `libpamac-aur` и `pamac-aur` пакети от `${AUR_CACHE_DIR}/packages/${target_arch}/`, а при нов chroot build изпълнява `sudo pacman -Syu --noconfirm` на хоста, за да не гърми с dependency mismatch (напр. `gst-plugins-base-libs`).
  - Преди `repo-add` се чистят старите копия на локалните пакети от `pacman-cache/${target}`, за да няма грешки за невалидна checksum сума.
- **OOBE и `local-repo` в Live/Target root:**
  - `build-iso.sh` вече копира `oobe/` в `${payload_dir}/oobe`.
  - `build-iso.sh` записва метаданните на `[local-repo]` в `/usr/share/synapse-local-repo` и профилния `pacman.conf` в `/usr/local/share/synapse-installer/pacman.conf` (използван от `customize_airootfs.sh`).

### B. Поправки по `Calamares` инсталатора (основната причина за грешките при инсталация)
1. **Отстранен отказ `pacman -S ... returned error code 1` в `packages` / `netinstall`:**
   - **Причина 1:** `pacstrap -M` презаписваше `/etc/pacman.conf` в целевата система с upstream файла (само `[core]` и `[extra]`, без `[chaotic-aur]`, `[multilib]`, `[cachyos-*]` и `[local-repo]`), при което `pacman` хвърляше `error: target not found: paru`, `yay`, `klassy`, `floorp-bin`, `pamac-aur`.
     - *Решение:* `customize_airootfs.sh` възстановява `/etc/pacman.conf` от `/usr/local/share/synapse-installer/pacman.conf` след `pacstrap`.
   - **Причина 2:** `/etc/pacman.d/mirrorlist` в `archiso` идваше с изцяло коментирани сървъри (`no servers configured for repository`).
     - *Решение:* `customize_airootfs.sh` добавя `https://geo.mirror.pkgbuild.com/$repo/os/$arch` и fallback `https://mirror.rackspace.com/archlinux/$repo/os/$arch`, ако няма активен `Server` ред.
   - **Причина 3:** `modules/packages_offline.conf` имаше `update_db: false` (празна sync база след `unpackfs`) и `skip_if_no_internet: false`.
     - *Решение:* Включени са `skip_if_no_internet: true`, `update_db: true`, `needed_only: true`, `num_retries: 3`, `disable_download_timeout: true`.
   - **Причина 4:** `modules/netinstall.yaml` и `packages.x86_64` имаха разминавания:
     - Премахнати са несъществуващите/излишните пакети `kwrite` (вече е част от `kate`) и `lsw-bin` от `modules/netinstall.yaml`.
     - В `build-profiles/x86_64-v2/packages.x86_64` и `build-profiles/x86_64-v3/packages.x86_64` са добавени `plasma-meta`, `libreoffice-fresh-bg` и `timeshift`, за да са налични offline още в Live/Target образа.
   - **Причина 5:** В `build-profiles/x86_64-v3/pacman.conf` е включено `[multilib]` (също както при `x86_64-v2`), за да не гърмят опционалните `steam` / `wine-staging` групи.
2. **Bootloader и kernel image след `unpackfs`:**
   - `modules/bootloader.conf`: поправен е ключът `grubCfgPath:` -> `grubCfg: "/boot/grub/grub.cfg"` (както изисква `calamares/modules/bootloader/main.py`).
   - `modules/unpackfs.conf` + `build-iso.sh`: добавено е копиране на ядрото (`/run/archiso/bootmnt/arch/boot/x86_64/vmlinuz-linux-*` -> `/boot/vmlinuz-linux-*`), тъй като `mkarchiso` изтрива `/boot/*` от `airootfs`, а `initcpio` (`mkinitcpio`) се нуждае от kernel image в `/boot`.
   - `scripts/post-install.sh`: подсигурява копирането на `vmlinuz` от `/usr/lib/modules/*/vmlinuz` в `/boot/` преди `mkinitcpio -P`.
3. **Post-install, услуги и Recovery (`scripts/post-install.sh`, `scripts/setup-re.sh`, `modules/shellprocess.conf`, `modules/services-systemd.conf`):**
   - `modules/shellprocess.conf` извиква скриптовете през `bash` (`setup-re.sh` с fallback при липса на интернет).
   - `scripts/setup-re.sh` премахва `[local-repo]` секцията от `/etc/pacman.conf` преди `pacstrap` в `/RECOVERY` и подава `-C "$RECOVERY_MOUNT/etc/pacman.conf"`.
   - `scripts/post-install.sh`:
     - Коректно определя `$FIRST_USER` (изключвайки live потребителя `synapse`, освен ако не е избран същият username), премахва live sudoers/polkit правилата (`10-liveuser`, `10-synapse-nopasswd`, `49-synapse-calamares.rules`), спира `synapse-live-setup.service` и изтрива live акаунта `synapse`.
     - Изтрива `/etc/xdg/autostart/synapse-live-theme.desktop` и шорткътите `calamares.desktop` / `synapse-installer.desktop` от `/etc/skel/Desktop` и `/home/$FIRST_USER/Desktop`.
     - Поправя symlink-а `synapse-dark` -> `Synapse-Dark` (Plasma 6 look-and-feel вместо остарелия Plasma 5 `synapse` пакет, който чупеше панела и тапета).
     - Активира `earlyoom.service`.
   - `modules/services-systemd.conf`: заменено е `touchegg` с `earlyoom` (под Wayland жестовете се управляват от `inputactions-kwin`, не от X11 `touchegg`).

### C. Live Boot, PAM, Plymouth, OOBE и RAM защита
- **PAM autologin (`installer-assets/airootfs/etc/pam.d/system-local-login`):** Променено `include system-auth` -> `include system-login`, така че `pam_systemd.so` да създава `systemd-logind` сесия (`/run/user/1000`) при SDDM autologin (преди това водеше до черен екран в Wayland).
- **SDDM / Plymouth / Live firstboot:**
  - `installer-assets/airootfs/root/customize_airootfs.sh` маскира `systemd-firstboot.service`, активира `earlyoom.service` и насочва `synapse-live-theme.desktop` към `Synapse-Dark`.
  - Почистени са `\r` символите от `synapse-bgrt.plymouth` (премахната грешка `default plymouth plugin (two-step\r) doesn't exist`).
- **Ниска памет (`earlyoom` и `zram`):**
  - Добавени са `installer-assets/airootfs/etc/default/earlyoom` и `installer-assets/airootfs/etc/systemd/zram-generator.conf` (`zram-size = min(ram, 4096)`, `zstd`).
- **OOBE (`oobe/synapse-oobe.py`):**
  - `AccountsPage` показва реалния потребител и UID вместо hardcoded `synapse (UID 1000)`.
  - `ThemePage.apply_theme()` прилага `Synapse-Dark` като подразбираща се тема вместо `synapse`.
- **Документация (`INSTALL.md`):**
  - Добавен е нов файл `INSTALL.md` (без промени по `README.md`) с изискванията за `x86_64-v2`/`x86_64-v3`, BIOS/UEFI настройки (Secure Boot, AHCI), Rufus DD mode, чиста инсталация и Dual Boot с Windows или друг Linux.

---

## 2. Текущ статус на тестовете

- **Потвърдено до момента:**
  - `x86_64-v3` и `x86_64-v2` се сглобяват успешно от каноничното репо и минават `xorriso` El Torito BIOS + UEFI проверки.
  - **End-to-End `Calamares` тест на `x86_64-v2` в VirtualBox (`Synapse-v2-Verify`):**
    - Инсталацията стигна чисто до `All done.` без `pacman` / `mkinitcpio` / `bootloader` грешки.
    - При рестарт след инсталацията бе хванат скрит бъг: последните `512` байта на `vmlinuz-linux-zen` са нули (`00`) и `unpackfs`/`unsquashfs` ги записваше като `Btrfs` sparse hole (`18,706,432` вместо `18,706,944` байта), заради което GRUB `2:2.16-1` спираше с `loader/efi/linux.c:grub_cmd_linux:700:premature end of file /@/boot/vmlinuz-linux-zen`.
    - Поправено в [scripts/post-install.sh](scripts/post-install.sh) (`cp --sparse=never -f` вместо `cp -n`, тествано с `grub-fstest` -> пълните `18,706,944` байта) — след презапис на ядрото на виртуалния диск системата зареди нормално през GRUB и `synapse-bgrt` Plymouth до KDE Plasma 6 Wayland (`Synapse` панел, `Klassy`, `Synapse Shutdown`, `Synapse-Dark`, без останала десктоп икона `Install Synapse Linux`).
    - Измерено потребление на инсталираната `x86_64-v2` система: `1.7 GiB` в `free -h` / `1.9 GiB` в KDE System Monitor (`Background Services` `1.2 GiB`, `Konsole` `227.8 MiB`, `krunner` `157.1 MiB`, `Synapse Shutdown` `42.1 MiB`), активен `zram` (`/dev/zram0`, `3.8 GiB`, `zstd`), активен `earlyoom`, заето място на `/` (`Btrfs`) `13 GiB` (`12.4 GiB` в System Monitor).
    - Проверени в инсталираната система (`OK` в `$PATH`): `floorp`, `firefox`, `libreoffice`, `vlc`, `mpv`, `pamac-manager`, `octopi`, `btrfs-assistant`, `timeshift`, `grub-customizer`, `synapse-shutdown`, `synapse-run`, `synapse-oobe`.
    - В `synapse-oobe` стъпката `Check For Updates` пропадаше с `Command '['pacman', '-Sy']' returned non-zero exit status 1`, защото `synapse-oobe.py` викаше `pacman -Sy` без `root` права; премахнато в [oobe/synapse-oobe.py](oobe/synapse-oobe.py) (използва директно инсталирания `/usr/bin/checkupdates`).
- **Документация:** Добавена е секция `Building the ISO from Source` в началото на [INSTALL.md](INSTALL.md).
- **Предстои (след GitHub push):**
  - Чист rebuild на `x86_64-v2` и `x86_64-v3` ISO образите с последните фиксове в `scripts/post-install.sh` и `oobe/synapse-oobe.py` и финален VirtualBox тест (включително `Check For Updates` в OOBE) върху локално копие на `C:` SSD.

---

## 3. Забележки и какво остава за по-нататък

1. **ARM (`build-profiles/arm64`):** Профилът е запазен непокътнат, но ARM build-овете са извън текущия обхват.
2. **Dual Boot и хардуер (напр. HP EliteBook 745 G2 / AMD A10 PRO-7350B):**
   - `A10 PRO-7350B` (Kaveri/Steamroller) няма AVX2, затова за него трябва **`x86_64-v2`**.
   - Реалният Dual Boot (до Windows или друг Linux) на физическа машина не е тестван в настоящата сесия (изисква изключен Secure Boot, изключен Windows Fast Startup и споделен EFI дял без форматиране).
3. **Оптимизация на RAM (по избор):** `krunner` autostart (`skel-config/.config/autostart/synapse-run.desktop`) и някои KDE background услуги (Akonadi/Baloo) държат десктопа на ~`1.8–2.0 GiB` RAM — при желание могат да се оптимизират след успешния край на инсталационните тестове.
4. **Git статус:** В репото има и предварителни промени по икони/теми; при commit трябва да се stage-ват само целевите файлове (без `AGENTS.md` или временни файлове).
