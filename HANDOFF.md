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

### 2026.11.22–23: RE дял, GRUB меню, OOBE, клавиатурна подредба, динамична версия ГГГГ.ММ и build на чист хост
- **Финални тестове (`2026.11.23`, QEMU/KVM, UEFI, Erase disk, ISO-та от `master` със Secure Boot инструментите):**
  - **`x86_64-v3` (`Synapse-Linux-2026.08-x86_64-v3-2026.11.23-secureboot-fixed.iso`, SHA256 `D5283F2572D89BE5E7D31389EC747C6072EF1D0725019817C3E9A022A2094954`, `-cpu host`, AVX2):**
    - Live сесия: тръгва с подредба `us` (`Alt+Shift` превключва `us`/`bg`), екранът не гасне през 38-минутната инсталация, `SYNAPSE_RECOVERY` дялът е `6 GiB`, инсталацията завършва с `All done.`.
    - Boot от инсталирания диск през GRUB (`0` `BootNext` записа, един запис `Synapse Linux Recovery (XFCE)`) и `synapse-bgrt` Plymouth до Plasma 6 Wayland (`7.3.5-2-cachyos`, `avx2` активен).
    - При първо влизане се стартира само `Synapse Linux First-Boot Setup` (`kded_plasma_welcome` не се зарежда); проверени всички страници на OOBE (`Language & Locale`, `Keyboard Layout`, `Check For Updates`, `Theme` с `Synapse Dark` и `Glassy Dark`/`Glassy Light`, `Snapper Btrfs Protection`, `Finish` без polkit прозорец).
    - Всички 18 проверени приложения са налични в `$PATH` (`floorp`, `firefox`, `libreoffice`, `vlc`, `mpv`, `pamac-manager`, `octopi`, `btrfs-assistant`, `timeshift`, `grub-customizer`, `synapse-shutdown`, `synapse-run`, `synapse-oobe`, `synapse-secureboot`, `rate-mirrors`, `reflector`, `konsole`, `dolphin`); `earlyoom`, `grub-btrfsd`, `snapper-timeline.timer`, `snapper-cleanup.timer`, `NetworkManager`, `sddm`, `cups` активни; `0` failed услуги; `sudo` работи с латинската парола от Calamares.
    - Boot в `Synapse Linux Recovery (XFCE)`: влиза автоматично като `root` в XFCE, `fastfetch` извежда `OS: Synapse Linux Recovery Environment x86_64`, дялът е `63%` зает (`3.5G / 5.9G`), часова зона `Europe/Sofia`.
  - **`x86_64-v2` (`Synapse-Linux-2026.08-x86_64-v2-2026.11.23-secureboot-fixed.iso`, SHA256 `9E6F3485C0DEB0E1A5269D4073D3E2CD4082F081812B5F086E30D25A64E9E6D2`, `-cpu Nehalem,+popcnt`, без AVX/AVX2):**
    - Пълна инсталация (33 мин без гасене на екрана), boot от диска (`7.3.5-zen1-1-zen`), проверени всички 18 приложения, услуги (`0` failed), GRUB меню, всички страници на OOBE (`Locale`, `Keyboard`, `Root password`, `Updates`, `Theme`, `Finish` без polkit прозорец) и реален boot в `Synapse Linux Recovery (XFCE)` (`fastfetch`: `Synapse Linux Recovery Environment x86_64`, `Europe/Sofia`, `63%` зает).
  - **`ARM64` (`Synapse-Linux-2026.08-arm64-2026.11.23-fixed.iso`, SHA256 `FB4B0C278E2D1C579ABE8ED0B1C3D31722C1FE0C985CFDAF3F1C0CFE24F9E418`, remaster със всички файлови фиксове):**
    - Потвърден UEFI boot до GRUB меню и всички вградени конфигурации в live средата (`kxkbrc` `us,bg` + `Alt+Shift`, `kded5rc`, `GRUB_DISTRIBUTOR="Synapse"`, `GRUB_DISABLE_BOOTNEXT=true`, `partition.conf` `6G`, компилиращ се `synapse-oobe` и валиден `setup-re.sh` с `linux-aarch64`, `/boot/Image`, `archlinuxarm-keyring`, `rate-mirrors`, `fastfetch`).
- **[scripts/setup-re.sh](scripts/setup-re.sh):**
  - проверка на мрежата към mirror преди `pacstrap`; при липса на мрежа ясно съобщение и `exit 0` вместо дълго висене;
  - пълен лог в `/var/log/synapse-recovery.log` (на Btrfs е в subvolume `@log`) и реда, на който скриптът е паднал;
  - инструменти като в SystemRescue: `arch-install-scripts` (`arch-chroot`), `grub`, `efibootmgr`, `os-prober`, `cryptsetup`, `mdadm`, `xfsprogs`, `f2fs-tools`, `partclone`, `clonezilla`, `rsync`, `openssh`, `hdparm`, `gsmartcontrol`, `memtest86+`, microcode, `network-manager-applet`;
  - RE се изключва от `os-prober` (`GRUB_OS_PROBER_SKIP_LIST`): преди това GRUB показваше RE три пъти;
  - RE ползва часовата зона на основната система (преди: UTC);
  - RE се представя като „Synapse Linux Recovery“, не като Arch: пълен `/usr/lib/os-release` (`ID=synapse`, `ID_LIKE=arch`), `/etc/issue`, `NoUpgrade` за двата файла и `fastfetch` в пакетите.
- **RE на ARM64:** `setup-re.sh` инсталира `linux-aarch64` и GRUB записът сочи `/boot/Image` (преди: `linux` и `/boot/vmlinuz-linux`, които в Arch Linux ARM ги няма); `chntpw` е само за x86.
- **[skel-config/.config/kded5rc](skel-config/.config/kded5rc):** KDE Welcome Center (`plasma-welcome`) не се отваря при първо влизане; съветникът е само `synapse-oobe`. KF6 kded чете `kded5rc` (с `kded6rc` проверено: не работи).
- **Смяна на темата в OOBE ([oobe/synapse-oobe.py](oobe/synapse-oobe.py)):** преди се сменяха само цветовете, и то чак при Finish, а грешките се скриваха. Сега при Next от страницата се прилагат look-and-feel, цветове, икони (`plasma-changeicons`), Plasma тема и тапет; при грешка се показва съобщение. Проверено с Synapse Light и Glassy Dark.
- **OOBE при Finish/Cancel** вече не отваря прозорец за парола (polkit): `systemctl disable synapse-oobe.service` се вика само ако услугата е включена.
- **OOBE: страниците бяха само за показ** (изборът не се записваше никъде). Сега:
  - *Език и часова зона:* показват текущите стойности; при промяна една парола (pkexec) → `locale-gen`, `localectl set-locale`, `timedatectl set-timezone`, плюс `plasma-localerc` за Plasma. Проверено: London, после Bulgarian.
  - *Клавиатура:* записва `kxkbrc` (с Alt+Shift) и презарежда подредбата без рестарт. Проверено.
  - *Root парола:* по желание; задава се с `pkexec chpasswd` (паролата не се вижда в списъка с процеси). Проверено със `su`.
  - *Ъпдейти:* „Check for Updates“ (`checkupdates`) и „Install Updates…“ → Konsole с `sudo pacman -Syu`. Pamac не се ползва тук: показваше „up to date“, докато `checkupdates` намираше ъпдейти.
  - *Snapshot-и:* махането на отметката изключва `snapper-timeline.timer` (парола само в този случай). Проверено.
- **Пакетите с теми:** Synapse-Light искаше несъществуващи икони `breeze-light` и грешни имена на Klassy декорацията; Glassy_Light ползваше тъмните икони `breeze-dark`. И двете вече са с `breeze`.
- **GRUB:** `GRUB_DISABLE_BOOTNEXT=true` маха записите „(EFI BootNext)“ (DVD, мрежова карта, собствения запис); Windows продължава да се открива от `os-prober`.
- **Live сесия:** без затъмняване, изключване на екрана, заспиване и заключване по време на инсталацията (`synapse-live-setup`, само за live потребителя).
- **Изтрити са старите копия** `build-profiles/*/airootfs/etc/calamares/` (около 150 000 файла, които build-ът и без това триеше и които подвеждаха при анализ).
- **[skel-config/.config/kxkbrc](skel-config/.config/kxkbrc):** подредбата по подразбиране е `us`, после `bg` (фонетична); смяна с **Alt+Shift** (`grp:alt_shift_toggle`), както в Windows. Преди live сесията започваше с `bg`, а Calamares под Wayland не може да смени подредбата — потребителят въвеждаше паролата на кирилица, без да разбере (тест: „test“ стана „тест“ и `sudo` отказваше с латиница).
- Автоматичното влизане в инсталираната система е умишлено (като в Windows) и остава.
- **`rate-mirrors`** (от `[extra]`) е добавен до `reflector` в `build-profiles/x86_64-v{2,3}/packages.x86_64`, `modules/netinstall.yaml` и в RE.
- **[modules/shellprocess.conf](modules/shellprocess.conf):** при грешка в RE съобщението вече не е „no internet“ за всяка причина, а сочи лога.
- **[modules/partition.conf](modules/partition.conf):** `SYNAPSE_RECOVERY` е `6G` (при `4G` RE беше 95% пълен, 205 MiB свободни).
- **[installer-assets/airootfs/etc/default/grub](installer-assets/airootfs/etc/default/grub):** `GRUB_DISTRIBUTOR="Synapse"`, менюто вече не е „Synapse Linux Linux“.
- **[build-iso.sh](build-iso.sh):** на чист build хост `paru` инсталира Pamac с `pacman.conf`, чиито бази (`multilib`, `chaotic-aur`) не са свалени; добавен е `pacman -Sy` с този конфиг. [INSTALL.md](INSTALL.md): `devtools` и `paru` са изискване за build.
- **Динамична версия `ГГГГ.ММ` (`$(date +%Y.%m)`) в името на ISO-то и в Calamares (`profiledef.sh`, `branding/synapse/branding.desc`, `update-calamares-version`, `customize_airootfs.sh`):**
  - В `build-profiles/{x86_64-v2,x86_64-v3,arm64}/profiledef.sh` `iso_name` вече използва `Synapse-Linux-$(date +%Y.%m)-<target>` вместо закованото `2026.08`.
  - Поправен е `update-calamares-version` (в `x86_64-v2`, `x86_64-v3`, `arm64`) да обновява реалния `/etc/calamares/branding/synapse/branding.desc`, а `customize_airootfs.sh` автоматично записва текущия `ГГГГ.ММ` в `branding.desc` при всеки нов ISO build (в `branding/synapse/branding.desc` в репото е обновено на `2026.11`).

---

## 3. Забележки и какво остава за по-нататък

1. **ARM64 (`build-profiles/arm64`):** нов ARM ISO **не е правен** (на x86 хост през QEMU user-mode първият build е ~8–15 ч., при кеш ~2–3 ч.). Текущото ARM ISO е `Synapse-Linux-2026.08-arm64-2026.11.22-final.iso` (SHA256 `A81A5C6B…A11B`).
   - Всички фиксове от 2026.11.22–23 са в кода и важат и за ARM (общи `skel-config`, `oobe`, `scripts`, `modules`, `installer-assets`), но **в текущото ARM ISO ги няма**: подредба `us,bg` + Alt+Shift, без KDE Welcome, теми в OOBE (+ Glassy-Light/Synapse-Light икони), отметката за snapshot-и в OOBE, без polkit прозорец при Finish, live сесия без гасене на екрана, `GRUB_DISTRIBUTOR`/`GRUB_DISABLE_BOOTNEXT`, RE 6 GB, `rate-mirrors`.
   - RE на ARM (`linux-aarch64`, `/boot/Image`, `archlinuxarm-keyring`, без `chntpw`) е проверен **без build**: новият `setup-re.sh` е пуснат в live средата на текущото ARM ISO (QEMU TCG) върху тестов `SYNAPSE_RECOVERY` дял — резултатът е в отчета от теста.
   - Влизат автоматично при следващия ARM build (`./build-iso.sh arm64`). Изисква на хоста `qemu-user-static` + binfmt за aarch64 (`ensure_aarch64_qemu` в `build-iso.sh`).
   - За тест на ARM ISO в QEMU без екран: `plymouth.enable=0` и `systemd.debug_shell=ttyAMA0` в командния ред на ядрото (иначе `plymouth-quit-wait` спира стартирането и няма login на серийната конзола).
2. **Dual Boot и хардуер (напр. HP EliteBook 745 G2 / AMD A10 PRO-7350B):**
   - `A10 PRO-7350B` (Kaveri/Steamroller) няма AVX2, затова за него трябва **`x86_64-v2`**.
   - Реалният Dual Boot до Windows (`BitLocker` + `200 MiB Windows EFI` на NVMe) е потвърден на физически лаптоп чрез `Manual partitioning` (`512 MiB FAT32` `/boot/efi` + `Btrfs` `/` и `os-prober`); виж подробностите в [INSTALL.md](INSTALL.md).
3. **Забележки за след това:** Akonadi процесите все още се стартират при заявка от KDE PIM модули (~`460 MiB`), но системата вече стои на `1.5 GiB` RAM при старт; при нужда може допълнително да се спре `StartServer=false` в `akonadiserverrc`. Алиасът `notepad` в `Synapse-Run/synapse-run` вече сочи към `kate`.
   - Live сесията е в UTC, докато в Calamares не се избере часова зона (затова в `session.log` часът „скача“ с +2 ч. при избор на `Europe/Sofia`). Нормално поведение.
4. **Git статус:** В репото има и предварителни промени по икони/теми; при commit трябва да се stage-ват само целевите файлове (без `AGENTS.md` или временни файлове).
