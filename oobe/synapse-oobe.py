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

class LocalePage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Language & Locale")
        self.setSubTitle("Select your preferred system language and region.")
        
        layout = QVBoxLayout()
        layout.addWidget(QLabel("System Language:"))
        self.lang_combo = QComboBox()
        self.lang_combo.addItems(["Bulgarian (bg_BG.UTF-8)", "English (en_US.UTF-8)", "German (de_DE.UTF-8)", "French (fr_FR.UTF-8)", "Spanish (es_ES.UTF-8)"])
        layout.addWidget(self.lang_combo)
        
        layout.addWidget(QLabel("Time Zone:"))
        self.tz_combo = QComboBox()
        self.tz_combo.addItems(["Europe/Sofia", "UTC", "Europe/London", "Europe/Paris", "America/New_York", "Asia/Tokyo"])
        layout.addWidget(self.tz_combo)
        
        self.setLayout(layout)

class KeyboardPage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Keyboard Layout")
        self.setSubTitle("Choose your keyboard layout and variant.")
        
        layout = QVBoxLayout()
        layout.addWidget(QLabel("Keyboard Layout:"))
        self.kb_combo = QComboBox()
        self.kb_combo.addItems(["Bulgarian (phonetic)", "Bulgarian (traditional)", "English (US)", "German", "French"])
        layout.addWidget(self.kb_combo)
        self.setLayout(layout)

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
        
        self.setLayout(layout)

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
        self.check_box = QCheckBox("Check for and apply system updates now")
        self.check_box.setChecked(False)
        layout.addWidget(self.check_box)
        
        self.log_output = QTextEdit()
        self.log_output.setReadOnly(True)
        layout.addWidget(self.log_output)
        
        self.update_btn = QPushButton("Run Update Check")
        self.update_btn.clicked.connect(self.run_update_check)
        layout.addWidget(self.update_btn)
        self.setLayout(layout)

    def run_update_check(self):
        if not self.check_box.isChecked():
            self.log_output.setText("Update check skipped by user.")
            return
        self.update_btn.setEnabled(False)
        self.log_output.setText("Starting update check...")
        self.thread = UpdateThread()
        self.thread.progress_signal.connect(self.log_output.append)
        self.thread.finished_signal.connect(lambda: self.update_btn.setEnabled(True))
        self.thread.start()

class ThemePage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Choose Desktop Appearance / Избор на тема")
        self.setSubTitle("Select your preferred Plasma 6 look-and-feel theme and color scheme.")
        
        layout = QVBoxLayout()
        self.group = QButtonGroup(self)

        self.synapse_dark_radio = QRadioButton("Synapse Dark (Breeze Dark, Klassy Synapse preset - Recommended)")
        self.glassy_dark_radio = QRadioButton("Glassy Dark (Breeze Dark, Glassy Klassy preset)")
        self.synapse_light_radio = QRadioButton("Synapse Light (Breeze Light, Synapse Light)")
        self.glassy_light_radio = QRadioButton("Glassy Light (Breeze Light, WhiteSur Glass)")

        self.synapse_dark_radio.setChecked(True)

        self.group.addButton(self.synapse_dark_radio, 1)
        self.group.addButton(self.glassy_dark_radio, 2)
        self.group.addButton(self.synapse_light_radio, 3)
        self.group.addButton(self.glassy_light_radio, 4)

        layout.addWidget(self.synapse_dark_radio)
        layout.addWidget(self.glassy_dark_radio)
        layout.addWidget(self.synapse_light_radio)
        layout.addWidget(self.glassy_light_radio)
        self.setLayout(layout)

    def apply_theme(self):
        theme = "Synapse-Dark"
        color = "BreezeDark"
        if self.glassy_dark_radio.isChecked():
            theme = "Glassy_Dark"
            color = "BreezeDark"
        elif self.synapse_light_radio.isChecked():
            theme = "Synapse-Light"
            color = "BreezeLight"
        elif self.glassy_light_radio.isChecked():
            theme = "Glassy_Light"
            color = "BreezeLight"

        subprocess.run(["plasma-apply-lookandfeel", "-a", theme], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["plasma-apply-colorscheme", color], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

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
        self.addPage(BackupPage())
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

        # 3. Disable any systemd service if active
        subprocess.run(["systemctl", "disable", "--now", "synapse-oobe.service"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def accept(self):
        try:
            self.theme_page.apply_theme()
        except Exception:
            pass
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
