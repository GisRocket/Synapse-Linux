#!/usr/bin/env python3
"""
Synapse Linux Out-Of-Box Experience (OOBE) First-Boot Setup Wizard
Built with PyQt6 for KDE Plasma 6 integration.
Covers: Language, Time Zone, Keyboard, Network, Root/User Accounts, Update Check, Themes, Snapper Protection.
"""

import sys
import os
import getpass
import subprocess
from PyQt6.QtWidgets import (
    QApplication, QWizard, QWizardPage, QLabel, QVBoxLayout,
    QRadioButton, QButtonGroup, QCheckBox, QPushButton, QHBoxLayout,
    QLineEdit, QComboBox, QTextEdit, QProgressBar, QMessageBox
)
from PyQt6.QtGui import QIcon, QPixmap, QFont
from PyQt6.QtCore import Qt, QThread, pyqtSignal

class WelcomePage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Welcome to Synapse Linux!")
        self.setSubTitle("Let's finish setting up your new Arch-based operating system.")
        
        layout = QVBoxLayout()
        logo_label = QLabel()
        logo_path = "/usr/share/pixmaps/synapse-logo.png"
        if os.path.exists(logo_path):
            logo_label.setPixmap(QPixmap(logo_path).scaledToWidth(128, Qt.TransformationMode.SmoothTransformation))
            logo_label.setAlignment(Qt.AlignmentFlag.AlignCenter)
            layout.addWidget(logo_label)

        intro_text = QLabel(
            "Thank you for installing Synapse Linux!\n\n"
            "This quick setup wizard will help you configure your language, keyboard, time zone, "
            "network, user accounts, system theme preference, updates, and verify automatic Btrfs Snapper backup snapshots."
        )
        intro_text.setWordWrap(True)
        layout.addWidget(intro_text)
        self.setLayout(layout)

def _read_config_value(path, key):
    """Value of KEY=value in a simple shell-style config file, or None."""
    try:
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if line.startswith(key + "="):
                    return line.split("=", 1)[1].strip().strip('"')
    except OSError:
        pass
    return None


def _current_timezone():
    try:
        target = os.readlink("/etc/localtime")
        marker = "zoneinfo/"
        return target.split(marker, 1)[1] if marker in target else None
    except OSError:
        return None


def _set_plasma_drawer_meta_shortcut(enabled):
    """Give the Plasma Drawer applet Meta, or release it for the normal launcher."""
    path = os.path.expanduser("~/.config/plasma-org.kde.plasma.desktop-appletsrc")
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except OSError:
        return False

    applet_sections = []
    for index, line in enumerate(lines):
        if line.startswith("[Containments][") and "][Applets][" in line and line.endswith("]"):
            section_end = next((pos for pos in range(index + 1, len(lines))
                                if lines[pos].startswith("[")), len(lines))
            if any(item.strip() == "plugin=p-connor.plasma-drawer"
                   for item in lines[index + 1:section_end]):
                applet_sections.append((index, section_end, line[:-1] + "][Shortcuts]"))

    if not applet_sections:
        return not enabled

    value = "Meta" if enabled else ""
    for _section_start, section_end, shortcuts_header in reversed(applet_sections):
        header_index = next((pos for pos in range(section_end, len(lines))
                             if lines[pos] == shortcuts_header), None)
        if header_index is not None:
            end = next((pos for pos in range(header_index + 1, len(lines))
                        if lines[pos].startswith("[")), len(lines))
            key_index = next((pos for pos in range(header_index + 1, end)
                              if lines[pos].startswith("global=")), None)
            if key_index is None:
                lines.insert(end, f"global={value}")
            else:
                lines[key_index] = f"global={value}"
        elif enabled:
            lines[section_end:section_end] = [shortcuts_header, "global=Meta", ""]

    try:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("\n".join(lines) + "\n")
    except OSError:
        return False
    return True


class LocalePage(QWizardPage):
    # (label, locale, KDE translation language)
    LANGUAGES = [
        ("Bulgarian", "bg_BG.UTF-8", "bg"),
        ("English (US)", "en_US.UTF-8", "en_US"),
        ("German", "de_DE.UTF-8", "de"),
        ("French", "fr_FR.UTF-8", "fr"),
        ("Spanish", "es_ES.UTF-8", "es"),
    ]
    TIMEZONES = ["Europe/Sofia", "UTC", "Europe/London", "Europe/Berlin", "Europe/Paris",
                 "America/New_York", "Asia/Tokyo"]

    def __init__(self):
        super().__init__()
        self.setTitle("Language & Locale")
        self.setSubTitle("The installer already set these. Change them only if you want something else.")

        layout = QVBoxLayout()
        layout.addWidget(QLabel("System Language:"))
        self.lang_combo = QComboBox()
        self.current_lang = _read_config_value("/etc/locale.conf", "LANG") or "en_US.UTF-8"
        self.kde_langs = {locale: kde_lang for _label, locale, kde_lang in self.LANGUAGES}
        if self.current_lang not in self.kde_langs:
            self.lang_combo.addItem(f"Current ({self.current_lang})", self.current_lang)
        for label, locale, _kde_lang in self.LANGUAGES:
            self.lang_combo.addItem(f"{label} ({locale})", locale)
        self.lang_combo.setCurrentIndex(max(0, self.lang_combo.findData(self.current_lang)))
        layout.addWidget(self.lang_combo)

        layout.addWidget(QLabel("Time Zone:"))
        self.tz_combo = QComboBox()
        self.current_tz = _current_timezone() or "UTC"
        zones = list(self.TIMEZONES)
        if self.current_tz not in zones:
            zones.insert(0, self.current_tz)
        self.tz_combo.addItems(zones)
        self.tz_combo.setCurrentText(self.current_tz)
        layout.addWidget(self.tz_combo)

        layout.addWidget(QLabel("A new language is used after the next login."))
        self.setLayout(layout)

    def validatePage(self):
        locale = self.lang_combo.currentData()
        kde_lang = self.kde_langs.get(locale)
        zone = self.tz_combo.currentText()
        if locale == self.current_lang and zone == self.current_tz:
            return True
        # One root step (one password prompt): generate the locale, set it and the time zone.
        # Values are passed as arguments, never pasted into the script.
        script = (
            'set -e\n'
            'if [ "$1" != "-" ]; then\n'
            '  sed -i "s/^#\\($1 UTF-8\\)/\\1/" /etc/locale.gen\n'
            '  grep -q "^$1 UTF-8" /etc/locale.gen || echo "$1 UTF-8" >> /etc/locale.gen\n'
            '  locale-gen\n'
            '  localectl set-locale "LANG=$1"\n'
            'fi\n'
            'if [ "$2" != "-" ]; then timedatectl set-timezone "$2"; fi\n'
        )
        result = subprocess.run(
            ["pkexec", "/bin/sh", "-c", script, "synapse-oobe",
             locale if locale != self.current_lang else "-",
             zone if zone != self.current_tz else "-"],
            capture_output=True, text=True)
        if result.returncode != 0:
            QMessageBox.warning(self, "Language / Език",
                                "The change was not applied (cancelled or failed).\n\n"
                                + (result.stderr.strip().splitlines() or [""])[-1])
            return True
        if locale != self.current_lang and kde_lang:
            # Plasma keeps its own language setting; set it too so the desktop follows the system.
            subprocess.run(["kwriteconfig6", "--file", "plasma-localerc", "--group", "Formats",
                            "--key", "LANG", locale], check=False)
            subprocess.run(["kwriteconfig6", "--file", "plasma-localerc", "--group", "Translations",
                            "--key", "LANGUAGE", kde_lang], check=False)
        self.current_lang, self.current_tz = locale, zone
        return True


class KeyboardPage(QWizardPage):
    # label, LayoutList, VariantList (KDE kxkbrc). Alt+Shift switches between the layouts.
    LAYOUTS = [
        ("English (US) + Bulgarian (phonetic)", "us,bg", ",phonetic"),
        ("English (US) + Bulgarian (traditional)", "us,bg", ","),
        ("Bulgarian (phonetic) + English (US)", "bg,us", "phonetic,"),
        ("English (US) only", "us", ""),
        ("German + English (US)", "de,us", ","),
        ("French + English (US)", "fr,us", ","),
    ]

    def __init__(self):
        super().__init__()
        self.setTitle("Keyboard Layout")
        self.setSubTitle("Alt+Shift switches between the layouts.")

        layout = QVBoxLayout()
        layout.addWidget(QLabel("Keyboard Layout:"))
        self.kb_combo = QComboBox()
        for label, layouts, variants in self.LAYOUTS:
            self.kb_combo.addItem(label, f"{layouts}|{variants}")
        self.current = f"{self._kxkb('LayoutList') or 'us,bg'}|{self._kxkb('VariantList') or ',phonetic'}"
        index = self.kb_combo.findData(self.current)
        if index < 0:
            self.kb_combo.insertItem(0, f"Current ({self.current.split('|')[0]})", self.current)
            index = 0
        self.kb_combo.setCurrentIndex(index)
        layout.addWidget(self.kb_combo)
        self.setLayout(layout)

    @staticmethod
    def _kxkb(key):
        result = subprocess.run(["kreadconfig6", "--file", "kxkbrc", "--group", "Layout", "--key", key],
                                capture_output=True, text=True)
        return result.stdout.strip() if result.returncode == 0 else None

    def validatePage(self):
        selected = self.kb_combo.currentData()
        if selected == self.current:
            return True
        layouts, variants = selected.split("|", 1)
        for key, value in (("LayoutList", layouts), ("VariantList", variants), ("Use", "true"),
                           ("Options", "grp:alt_shift_toggle"), ("ResetOldOptions", "true")):
            subprocess.run(["kwriteconfig6", "--file", "kxkbrc", "--group", "Layout", "--key", key, value],
                           check=False)
        # Tell the running Plasma session to reload the keyboard settings (no root needed).
        subprocess.run(["dbus-send", "--session", "--type=signal", "/Layouts",
                        "org.kde.keyboard.reloadConfig"], check=False)
        self.current = selected
        return True

class NetworkPage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Network Status")
        self.setSubTitle("Verify active network connection.")
        
        layout = QVBoxLayout()
        self.status_label = QLabel("Checking network connection...")
        layout.addWidget(self.status_label)
        
        refresh_btn = QPushButton("Check Connection")
        refresh_btn.clicked.connect(self.check_network)
        layout.addWidget(refresh_btn)
        self.setLayout(layout)
        self.check_network()

    def check_network(self):
        try:
            res = subprocess.run(["ping", "-c", "1", "8.8.8.8"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if res.returncode == 0:
                self.status_label.setText("Status: Connected to the Internet (Online)")
            else:
                self.status_label.setText("Status: No Internet connection detected (Offline mode)")
        except Exception:
            self.status_label.setText("Status: Network status unknown")

class AccountsPage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Root & User Accounts")
        self.setSubTitle("Review or update account settings.")
        
        layout = QVBoxLayout()
        current_user = getpass.getuser()
        current_uid = os.getuid()
        layout.addWidget(QLabel(f"Primary User: {current_user} (UID {current_uid})"))
        
        layout.addWidget(QLabel("Change Root Password (Optional):"))
        self.root_pass = QLineEdit()
        self.root_pass.setEchoMode(QLineEdit.EchoMode.Password)
        layout.addWidget(self.root_pass)
        
        layout.addWidget(QLabel("Confirm Root Password:"))
        self.root_pass_conf = QLineEdit()
        self.root_pass_conf.setEchoMode(QLineEdit.EchoMode.Password)
        layout.addWidget(self.root_pass_conf)

        layout.addWidget(QLabel("Leave empty to keep the root account locked (recommended: use sudo)."))
        self.setLayout(layout)

    def validatePage(self):
        password = self.root_pass.text()
        if not password and not self.root_pass_conf.text():
            return True
        if password != self.root_pass_conf.text():
            QMessageBox.warning(self, "Root password", "The two passwords do not match.")
            return False
        if len(password) < 4 or ":" in password or "\n" in password:
            QMessageBox.warning(self, "Root password",
                                "Use at least 4 characters, without ':' or line breaks.")
            return False
        # chpasswd reads "user:password" from stdin, so the password never appears in a process list.
        result = subprocess.run(["pkexec", "chpasswd"], input=f"root:{password}\n",
                                capture_output=True, text=True)
        if result.returncode != 0:
            QMessageBox.warning(self, "Root password",
                                "The root password was not changed (cancelled or failed).")
            return True
        self.root_pass.clear()
        self.root_pass_conf.clear()
        QMessageBox.information(self, "Root password", "The root password has been set.")
        return True

class UpdateThread(QThread):
    progress_signal = pyqtSignal(str)
    finished_signal = pyqtSignal(bool)

    def run(self):
        try:
            self.progress_signal.emit("Checking for system updates...")
            res = subprocess.run(["checkupdates"], capture_output=True, text=True)
            if res.returncode == 0 and res.stdout.strip():
                self.progress_signal.emit(f"Updates available:\n{res.stdout[:500]}")
            elif res.returncode == 2 or not res.stdout.strip():
                self.progress_signal.emit("System is fully up to date!")
            else:
                err = (res.stderr or "").strip() or f"exit status {res.returncode}"
                self.progress_signal.emit(f"Update check completed or skipped: {err}")
            self.finished_signal.emit(True)
        except Exception as e:
            self.progress_signal.emit(f"Update check completed or skipped: {e}")
            self.finished_signal.emit(False)

class UpdatePage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Check For Updates")
        self.setSubTitle("Optionally check for the latest packages and security updates.")
        
        layout = QVBoxLayout()
        self.log_output = QTextEdit()
        self.log_output.setReadOnly(True)
        layout.addWidget(self.log_output)

        buttons = QHBoxLayout()
        self.update_btn = QPushButton("Check for Updates")
        self.update_btn.clicked.connect(self.run_update_check)
        buttons.addWidget(self.update_btn)
        # Installing needs root and can take long: the package manager shows progress and asks for
        # the password itself.
        self.install_btn = QPushButton("Install Updates…")
        self.install_btn.setEnabled(False)
        self.install_btn.clicked.connect(self.open_updater)
        buttons.addWidget(self.install_btn)
        layout.addLayout(buttons)
        self.setLayout(layout)

    def run_update_check(self):
        self.update_btn.setEnabled(False)
        self.install_btn.setEnabled(False)
        self.log_output.setText("Starting update check...")
        self.thread = UpdateThread()
        self.thread.progress_signal.connect(self.log_output.append)
        self.thread.progress_signal.connect(
            lambda text: self.install_btn.setEnabled(text.startswith("Updates available")))
        self.thread.finished_signal.connect(lambda _ok: self.update_btn.setEnabled(True))
        self.thread.start()

    def open_updater(self):
        # Same source as the check (checkupdates = pacman). Pamac keeps its own database copies and
        # could report "up to date" right after checkupdates had found updates.
        pacman_update = ("echo 'Synapse Linux: system update (pacman -Syu)'; echo; sudo pacman -Syu; "
                         "echo; read -r -p 'Press Enter to close this window...' _")
        for cmd in (["konsole", "--hide-menubar", "-e", "bash", "-c", pacman_update],
                    ["pamac-manager", "--updates"], ["octopi"], ["plasma-discover", "--mode", "update"]):
            try:
                subprocess.Popen(cmd, start_new_session=True,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                return
            except OSError:
                continue
        QMessageBox.warning(self, "Updates", "No graphical package manager was found.")

class ThemePage(QWizardPage):
    # look-and-feel package, color scheme, icon theme, Plasma (panel) theme, wallpaper,
    # and an optional Klassy window decoration preset.
    # plasma-apply-lookandfeel only applies part of a package: it ignores the wallpaper and,
    # with an unknown icon theme, keeps the old icons. Each part is applied explicitly, through
    # the Plasma tools (they talk to the running session over D-Bus).
    THEMES = {
        1: ("Synapse-Dark", "BreezeDark", "breeze-dark", "breeze-dark",
            "/usr/share/backgrounds/synapse-linux-dark.png"),
        2: ("Glassy Dark", "BreezeDark", "breeze-dark", "WhiteSur-dark",
            "/usr/share/backgrounds/crystal-dark.jpg", "Glassy macOS"),
        3: ("Synapse-Light", "BreezeLight", "breeze", "breeze-light",
            "/usr/share/backgrounds/synapse-linux-light.png"),
        4: ("Glassy Light", "BreezeLight", "klassy", "WhiteSur-alt",
            "/usr/share/backgrounds/crystal-light.jpg", "Glassy macOS"),
        5: ("Gnome-Light", "KvGnomeAlt", "breeze-dark", "Zephyr",
            "/usr/share/wallpapers/Gnome/gnome-light.jpg", "Gnome"),
        6: ("Gnome-Dark", "KvGnomeDark", "breeze-dark", "Zephyr",
            "/usr/share/wallpapers/Gnome/gnome-dark.jpg", "Gnome"),
        7: ("Ubuntu-Light", "KvGnomeAlt", "breeze-dark", "breeze-light",
            "/usr/share/wallpapers/Synapse-Legacy/ubuntu-light.jpg", "Gnome"),
        8: ("Ubuntu-Dark", "KvGnomeDark", "breeze-dark", "Zephyr",
            "/usr/share/wallpapers/Synapse-Legacy/ubuntu-dark.png", "Gnome"),
        9: ("Longhorn - Slate Blue", "ExposeAirDark", "breeze-dark", "Aritim-Dark-Flat-Blur",
            "/usr/share/wallpapers/Synapse-Legacy/longhorn-slate-blue.png", "Longhorn/Vista/7"),
        10: ("Longhorn - Slate Light", "ExposeAir", "breeze-dark", "Blur-Glassy-Plasma-V-2",
             "/usr/share/wallpapers/Synapse-Legacy/longhorn-slate-light.png", "Longhorn/Vista/7"),
        11: ("WinXP-Homestead", "ExposeGreen", "Fluent", "breeze-light",
             "/usr/share/wallpapers/Synapse-Legacy/winxp-homestead.jpg", "Longhorn/Vista/7"),
        12: ("WinXP-Luna (Light)", "Expose", "breeze-dark", "breeze-light",
             "/usr/share/wallpapers/Synapse-Legacy/luna-light.jpg", "Longhorn/Vista/7"),
        13: ("WinXP-Zune (Dark)", "ExposeAirDark", "breeze-dark", "Gently",
             "/usr/share/wallpapers/Synapse-Legacy/luna-dark.jpg", "Longhorn/Vista/7"),
    }

    def __init__(self):
        super().__init__()
        self.applied_id = None
        self.setTitle("Choose Desktop Appearance / Избор на тема")
        self.setSubTitle("Select your preferred Plasma 6 look-and-feel theme and color scheme.")
        
        layout = QVBoxLayout()
        self.group = QButtonGroup(self)

        self.synapse_dark_radio = QRadioButton("Synapse Dark (Breeze Dark, Klassy Synapse preset - Recommended)")
        self.glassy_dark_radio = QRadioButton("Glassy Dark (Breeze Dark, Glassy macOS Klassy preset)")
        self.synapse_light_radio = QRadioButton("Synapse Light (Breeze Light, Synapse Light)")
        self.glassy_light_radio = QRadioButton("Glassy Light (Breeze Light, Glassy macOS Klassy preset)")
        self.gnome_light_radio = QRadioButton("Gnome Light (Gnome Klassy preset, Appdrawer on Meta)")
        self.gnome_dark_radio = QRadioButton("Gnome Dark (Gnome Klassy preset, Appdrawer on Meta)")
        self.ubuntu_light_radio = QRadioButton("Ubuntu Light (Gnome Klassy preset)")
        self.ubuntu_dark_radio = QRadioButton("Ubuntu Dark (Gnome Klassy preset)")
        self.longhorn_blue_radio = QRadioButton("Longhorn Slate Blue (Longhorn/Vista/7 Klassy preset)")
        self.longhorn_light_radio = QRadioButton("Longhorn Slate Light (Longhorn/Vista/7 Klassy preset)")
        self.winxp_homestead_radio = QRadioButton("Windows XP Homestead (Longhorn/Vista/7 Klassy preset)")
        self.winxp_luna_radio = QRadioButton("Windows XP Luna (Longhorn/Vista/7 Klassy preset)")
        self.winxp_zune_radio = QRadioButton("Windows XP Zune (Longhorn/Vista/7 Klassy preset)")

        self.synapse_dark_radio.setChecked(True)

        self.group.addButton(self.synapse_dark_radio, 1)
        self.group.addButton(self.glassy_dark_radio, 2)
        self.group.addButton(self.synapse_light_radio, 3)
        self.group.addButton(self.glassy_light_radio, 4)
        self.group.addButton(self.gnome_light_radio, 5)
        self.group.addButton(self.gnome_dark_radio, 6)
        self.group.addButton(self.ubuntu_light_radio, 7)
        self.group.addButton(self.ubuntu_dark_radio, 8)
        self.group.addButton(self.longhorn_blue_radio, 9)
        self.group.addButton(self.longhorn_light_radio, 10)
        self.group.addButton(self.winxp_homestead_radio, 11)
        self.group.addButton(self.winxp_luna_radio, 12)
        self.group.addButton(self.winxp_zune_radio, 13)

        layout.addWidget(self.synapse_dark_radio)
        layout.addWidget(self.glassy_dark_radio)
        layout.addWidget(self.synapse_light_radio)
        layout.addWidget(self.glassy_light_radio)
        layout.addWidget(self.gnome_light_radio)
        layout.addWidget(self.gnome_dark_radio)
        layout.addWidget(self.ubuntu_light_radio)
        layout.addWidget(self.ubuntu_dark_radio)
        layout.addWidget(self.longhorn_blue_radio)
        layout.addWidget(self.longhorn_light_radio)
        layout.addWidget(self.winxp_homestead_radio)
        layout.addWidget(self.winxp_luna_radio)
        layout.addWidget(self.winxp_zune_radio)
        self.setLayout(layout)

    def validatePage(self):
        # Apply when the user leaves this page, so the result is visible right away.
        self.apply_theme()
        return True

    def apply_theme(self):
        choice = self.group.checkedId()
        if choice not in self.THEMES or choice == self.applied_id:
            return
        theme = self.THEMES[choice]
        lnf, color, icons, plasma_theme, wallpaper = theme[:5]
        steps = [
            ["plasma-apply-lookandfeel", "--apply", lnf],
            ["plasma-apply-colorscheme", color],
            ["/usr/lib/plasma-changeicons", icons],
            ["plasma-apply-desktoptheme", plasma_theme],
        ]
        if os.path.exists(wallpaper):
            steps.append(["plasma-apply-wallpaperimage", wallpaper])
        if len(theme) > 5 and theme[5]:
            steps.append(["klassy-settings", "load-windeco-preset", theme[5]])

        failed = []
        for cmd in steps:
            try:
                result = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
            except (OSError, subprocess.TimeoutExpired) as exc:
                failed.append(f"{os.path.basename(cmd[0])}: {exc}")
                continue
            # plasma-apply-colorscheme exits with 2 when the scheme is already active.
            if result.returncode not in (0, 2):
                message = (result.stderr or result.stdout).strip().splitlines()
                failed.append(f"{os.path.basename(cmd[0])}: {message[-1] if message else result.returncode}")

        if not _set_plasma_drawer_meta_shortcut(choice in (5, 6)):
            failed.append("Plasma Appdrawer Meta shortcut: could not update the active panel settings")

        self.applied_id = choice
        if failed:
            QMessageBox.warning(
                self, "Theme / Тема",
                "Some parts of the theme could not be applied:\n\n" + "\n".join(failed)
                + "\n\nYou can change the theme later in System Settings → Colors & Themes.")

class BackupPage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Snapper Btrfs Protection")
        self.setSubTitle("Automatic system restore points enabled.")
        
        layout = QVBoxLayout()
        info_label = QLabel(
            "Snapper & GRUB-Btrfs integration is active.\n"
            "System restore points will be automatically created before package updates "
            "and are directly bootable from the GRUB bootloader menu."
        )
        info_label.setWordWrap(True)
        layout.addWidget(info_label)

        self.enable_snap = QCheckBox("Enable automated timeline snapshots (Hourly/Daily)")
        self.enable_snap.setChecked(True)
        layout.addWidget(self.enable_snap)
        self.setLayout(layout)

class CompletePage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Setup Complete!")
        self.setSubTitle("Your Synapse Linux system is ready to use.")
        
        layout = QVBoxLayout()
        done_text = QLabel("Click Finish to start using your system. Enjoy Synapse Linux!")
        layout.addWidget(done_text)
        self.setLayout(layout)

class SynapseOOBEWizard(QWizard):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("Synapse Linux First-Boot Setup")
        self.setWindowModality(Qt.WindowModality.ApplicationModal)
        self.resize(700, 500)
        
        self.addPage(WelcomePage())
        self.addPage(LocalePage())
        self.addPage(KeyboardPage())
        self.addPage(NetworkPage())
        self.addPage(AccountsPage())
        self.addPage(UpdatePage())
        self.theme_page = ThemePage()
        self.addPage(self.theme_page)
        self.backup_page = BackupPage()
        self.addPage(self.backup_page)
        self.addPage(CompletePage())

    def _cleanup_autostart(self):
        # 1. Mark as completed so OOBE never runs again
        done_flag = os.path.expanduser("~/.config/synapse-oobe-completed")
        try:
            with open(done_flag, "w") as f:
                f.write("completed\n")
        except Exception:
            pass

        # 2. Remove autostart entry so OOBE only runs once on first boot
        autostart_file = os.path.expanduser("~/.config/autostart/synapse-oobe.desktop")
        if os.path.exists(autostart_file):
            try:
                os.remove(autostart_file)
            except Exception as e:
                print(f"Error removing OOBE autostart file: {e}")

        # 3. Disable the system service only if it is enabled. post-install.sh already disables it,
        # and calling "systemctl disable" as a normal user opened a polkit password prompt every
        # time the wizard was closed.
        enabled = subprocess.run(["systemctl", "is-enabled", "--quiet", "synapse-oobe.service"],
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if enabled.returncode == 0:
            subprocess.run(["systemctl", "disable", "--now", "synapse-oobe.service"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def accept(self):
        try:
            self.theme_page.apply_theme()
        except Exception:
            pass
        # Timeline snapshots are enabled by the installer. The checkbox was never read before, so
        # unchecking it did nothing. Turning them off needs root: polkit asks for the password only
        # in this case, which the user chose explicitly.
        if not self.backup_page.enable_snap.isChecked():
            enabled = subprocess.run(["systemctl", "is-enabled", "--quiet", "snapper-timeline.timer"],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if enabled.returncode == 0:
                subprocess.run(["pkexec", "systemctl", "disable", "--now", "snapper-timeline.timer"],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self._cleanup_autostart()
        super().accept()

    def reject(self):
        self._cleanup_autostart()
        super().reject()

def main():
    # If OOBE already completed, do not run again
    done_flag = os.path.expanduser("~/.config/synapse-oobe-completed")
    if os.path.exists(done_flag):
        sys.exit(0)

    app = QApplication(sys.argv)
    wizard = SynapseOOBEWizard()
    wizard.show()
    sys.exit(app.exec())

if __name__ == "__main__":
    main()
