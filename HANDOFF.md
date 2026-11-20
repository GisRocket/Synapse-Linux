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
  - **Пълен End-to-End `Calamares` тест на `x86_64-v2` в VirtualBox (`Synapse-v2-Verify`, от `C:` SSD):**
    - Инсталацията мина чисто до `All done.` без `pacman` / `mkinitcpio` / `bootloader` грешки.
    - При рестарт след инсталацията системата зареди **директно и автоматично** през GRUB + `synapse-bgrt` Plymouth (потвърден фиксът `cp --sparse=never -f` в [scripts/post-install.sh](scripts/post-install.sh) срещу Btrfs sparse-hole EOF грешката).
    - Зареди до KDE Plasma 6 Wayland с чисти **бели икони** в Start менюто и system tray (`breeze-dark` / `Synapse-Dark` Look-and-Feel + премахната дублирана `KMix` икона), без останала икона `Install Synapse Linux`.
    - Измерено RAM потребление след login: **`1.5 GiB`** в KDE System Monitor (`Background Services` `995.5 MiB`, `Synapse Shutdown` `33.4 MiB`), `1.7 GiB` в `free -h` с отворени Konsole и System Monitor; активен `zram` (`/dev/zram0`, `3.8 GiB`, `zstd`), активен `earlyoom`, заето място на `/` (`Btrfs`) **`13 GiB`** (`12.5 GiB` в System Monitor).
    - Проверени в инсталираната система (`OK` в `$PATH`): `floorp`, `firefox`, `libreoffice`, `vlc`, `mpv`, `pamac-manager`, `octopi`, `btrfs-assistant`, `timeshift`, `grub-customizer`, `synapse-shutdown`, `synapse-run`, `synapse-oobe`.
- **Приложени и вградени фиксове в последните ISO build-ове (`2026.11.19`):**
  - [oobe/synapse-oobe.py](oobe/synapse-oobe.py): премахнато непривилегированото `pacman -Sy` в `UpdateThread`; проверката за ъпдейти ползва директно `/usr/bin/checkupdates`.
  - [build-iso.sh](build-iso.sh): добавени `skel-config`, `Synapse-Run` и `build-profiles/*/airootfs` към `EXT4_STAGE` синхронизацията; подравнени `defaults` и `plasmarc` (`Theme=breeze-dark`, `name=breeze-dark`, `Synapse-Dark`) в `skel-config` и `build-profiles/x86_64-v{2,3}`.
  - Орязани излишни autostart процеси (`krunner` в `synapse-run.desktop`, `touchegg.desktop`, `baloofilerc`, `kmix`, `kalendarac`/`kalarm`, `nm-applet`, `konqy_preload`, `kgpg`, `pamac-tray-budgie`, `discover.notifier` и XFCE autostarts в Plasma).
  - [branding/synapse/slideshow.qml](branding/synapse/slideshow.qml): оправено припокриването на `"Инсталирай и започни"` върху текста под него (чрез `Column`) и нечетимият тъмен текст/правопис на първия слайд.
- **Пълен End-to-End `Calamares` тест на `x86_64-v3` (`2026.11.19` ISO) в QEMU KVM (`-enable-kvm -cpu host`, UEFI):**
  - Бележка за хипервайзора: под Windows с активен Hyper-V VirtualBox пада в режим `NEM` (`WinHvPlatform`) и спира `AVX`/`AVX2`/`FMA`/`F16C`/`XSAVE`/`OSXSAVE` за госта (което води до `SIGILL` `0x00000004` при `v3` `init`). Тестът е проведен с реално подаден `AVX2` през KVM.
  - Чиста инсталация в `Calamares` до `All done.`, визуално потвърден новият `slideshow.qml` layout без застъпване и с четлив светъл текст.
  - Чист рестарт от инсталирания диск (`ATTACH_ISO=0`) през GRUB и `synapse-bgrt` Plymouth (`cp --sparse=never -f` потвърден и за `vmlinuz-linux-cachyos`).
  - Потвърдено в инсталираната система: `uname -r` = `7.3.4-1-cachyos`, `avx2` активен, чисти **бели икони** в Start менюто и system tray без дублиран `KMix`, `free -h`: **`1.6 GiB`** used / `3.8 GiB` total (с отворени System Monitor и Konsole), активен `zram` (`/dev/zram0`, `3.8 GiB`, `zstd`), активен `earlyoom`, `/` (`Btrfs`) `14 GiB` (`37%`), монтиран `SYNAPSE_RECOVERY` (`/RECOVERY`), `/usr/bin/checkupdates` работи нормално без root грешка (`1` наличен ъпдейт).
  - Всички 13 проверени приложения са налични в `$PATH`: `floorp`, `firefox`, `libreoffice`, `vlc`, `mpv`, `pamac-manager`, `octopi`, `btrfs-assistant`, `timeshift`, `grub-customizer`, `synapse-shutdown`, `synapse-run`, `synapse-oobe`.
- **Документация:** Добавена е секция `Building the ISO from Source` в началото на [INSTALL.md](INSTALL.md).
- **Готови артефакти в WSL (`/home/builder/synapse/Synapse-Linux-master/out/`) и Windows (`C:\Users\MartinByalov\Downloads\`):**
  - `Synapse-Linux-2026.08-x86_64-v2-2026.11.19-x86_64.iso` (`6.1G`)
  - `Synapse-Linux-2026.08-x86_64-v3-2026.11.19-x86_64.iso` (`6.3G`)
- **Допълнително потвърдено след финалния `v2` (`2026.11.19`) rebuild:**
  - Чист VirtualBox тест (с всички избрани опционални пакети) -> GRUB + Plymouth + Plasma 6 (`7.3.4-zen2-2-zen`), `free -h` = `1,6Gi` / `3,8Gi`, `zram` `3,8G`, `earlyoom` active, `checkupdates` = `0`, всички `13` приложения налични, чист `slideshow.qml`.
  - Реална Dual Boot инсталация на физически лаптоп (NVMe + Windows BitLocker): потвърдено отделяне на `512 MiB FAT32` (`/boot/efi`, `boot` флаг) + `Btrfs` (`/`) до `Windows Boot Manager` (`200 MiB EFI`) без триене на Windows и добавено като детайлно ръководство в [INSTALL.md](INSTALL.md).

---

## 3. Забележки и какво остава за по-нататък

1. **ARM (`build-profiles/arm64`):** Профилът е запазен непокътнат, но ARM build-овете са извън текущия обхват.
2. **Dual Boot и хардуер (напр. HP EliteBook 745 G2 / AMD A10 PRO-7350B):**
   - `A10 PRO-7350B` (Kaveri/Steamroller) няма AVX2, затова за него трябва **`x86_64-v2`**.
   - Реалният Dual Boot до Windows (`BitLocker` + `200 MiB Windows EFI` на NVMe) е потвърден на физически лаптоп чрез `Manual partitioning` (`512 MiB FAT32` `/boot/efi` + `Btrfs` `/` и `os-prober`); виж подробностите в [INSTALL.md](INSTALL.md).
3. **Забележки за след това:** Akonadi процесите все още се стартират при заявка от KDE PIM модули (~`460 MiB`), но системата вече стои на `1.5 GiB` RAM при старт; при нужда може допълнително да се спре `StartServer=false` в `akonadiserverrc`. В `Synapse-Run/synapse-run` ред `330` алиасът `notepad` сочи към `kwrite` (в образа е наличен `kate`).
4. **Git статус:** В репото има и предварителни промени по икони/теми; при commit трябва да се stage-ват само целевите файлове (без `AGENTS.md` или временни файлове).
