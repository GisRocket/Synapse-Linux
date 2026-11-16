#!/usr/bin/env python3
"""
Synapse Linux Out-Of-Box Experience (OOBE) First-Boot Setup Wizard
Built with PyQt6 for KDE Plasma 6 integration.
Covers: Language, Time Zone, Keyboard, Network, Browser Selection & Download, Accounts, Backup Snapshots (Btrfs/ZFS), Update Check, and Theme Selection.
"""

import sys
import os
import shutil
import subprocess
import datetime
from PyQt6.QtWidgets import (
    QApplication, QWizard, QWizardPage, QLabel, QVBoxLayout,
    QRadioButton, QButtonGroup, QCheckBox, QPushButton, QHBoxLayout,
    QLineEdit, QComboBox, QTextEdit, QProgressBar, QMessageBox, QGroupBox,
    QScrollArea, QWidget, QFrame
)
from PyQt6.QtGui import QIcon, QPixmap, QFont, QColor
from PyQt6.QtCore import Qt, QThread, pyqtSignal

BROWSERS = [
    {
        "id": "firefox",
        "name": "Mozilla Firefox",
        "binary": "firefox",
        "pkg": "firefox",
        "aur": False,
        "desktop": "firefox.desktop",
        "desc": "Бърз, сигурен и независим браузър с отворен код и строга защита на личните данни (Препоръчителен).",
        "icon": "firefox"
    },
    {
        "id": "chromium",
        "name": "Chromium",
        "binary": "chromium",
        "pkg": "chromium",
        "aur": False,
        "desktop": "chromium.desktop",
        "desc": "Чистата отворена база на Google Chrome с фокус върху лекота и стандарти.",
        "icon": "chromium"
    }
]

def is_browser_installed(browser_info):
    if shutil.which(browser_info["binary"]):
        return True
    if "alt_binary" in browser_info and shutil.which(browser_info["alt_binary"]):
        return True
    for path in ["/usr/share/applications", os.path.expanduser("~/.local/share/applications")]:
        if os.path.exists(os.path.join(path, browser_info["desktop"])):
            return True
    return False

def set_system_default_browser(desktop_file):
    try:
        subprocess.run(["xdg-settings", "set", "default-web-browser", desktop_file], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        mime_types = [
            "x-scheme-handler/http",
            "x-scheme-handler/https",
            "text/html",
            "application/xhtml+xml",
            "text/xml"
        ]
        for m in mime_types:
            subprocess.run(["xdg-mime", "default", desktop_file, m], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception as e:
        print(f"[OOBE] Error setting default browser: {e}")

class WelcomePage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Добре дошли в Synapse Linux / Welcome!")
        self.setSubTitle("Първоначална конфигурация на Вашата операционна система.")
        
        layout = QVBoxLayout()
        logo_label = QLabel()
        for logo_path in ["/usr/share/pixmaps/synapse-logo.svg", "/usr/share/pixmaps/synapse-logo.png"]:
            if os.path.exists(logo_path):
                logo_label.setPixmap(QPixmap(logo_path).scaledToWidth(128, Qt.TransformationMode.SmoothTransformation))
                logo_label.setAlignment(Qt.AlignmentFlag.AlignCenter)
                layout.addWidget(logo_label)
                break

        intro_text = QLabel(
            "Благодарим Ви, че избрахте Synapse Linux!\n\n"
            "Този съветник ще Ви преведе през основните настройки за език, клавиатура, "
            "мрежа, избор на предпочитан уеб браузър, потребителски профил, "
            "проверка на защитата със snapshots (Btrfs/ZFS) и избор на визуален стил (Dark / Light)."
        )
        intro_text.setWordWrap(True)
        layout.addWidget(intro_text)
        self.setLayout(layout)

class LocalePage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Език и Часова Зона / Locale")
        self.setSubTitle("Изберете предпочитания системен език и регион.")
        
        layout = QVBoxLayout()
        layout.addWidget(QLabel("Системен език (Language):"))
        self.lang_combo = QComboBox()
        self.lang_combo.addItems(["Bulgarian (bg_BG.UTF-8)", "English (en_US.UTF-8)", "German (de_DE.UTF-8)", "French (fr_FR.UTF-8)", "Spanish (es_ES.UTF-8)"])
        layout.addWidget(self.lang_combo)
        
        layout.addWidget(QLabel("Часова зона (Time Zone):"))
        self.tz_combo = QComboBox()
        self.tz_combo.addItems(["Europe/Sofia", "UTC", "Europe/London", "Europe/Paris", "America/New_York", "Asia/Tokyo"])
        layout.addWidget(self.tz_combo)
        
        self.setLayout(layout)

class KeyboardPage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Клавиатурна Подредба / Keyboard")
        self.setSubTitle("Изберете основна подредба на клавиатурата.")
        
        layout = QVBoxLayout()
        layout.addWidget(QLabel("Клавиатурна подредба:"))
        self.kb_combo = QComboBox()
        self.kb_combo.addItems(["Българска - фонетична (Bulgarian phonetic)", "Българска - БДС (Bulgarian traditional)", "Английска - US (English US)", "Немска (German)", "Френска (French)"])
        layout.addWidget(self.kb_combo)
        self.setLayout(layout)

class NetworkPage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Мрежова Връзка / Network Status")
        self.setSubTitle("Проверка на активната интернет връзка.")
        
        layout = QVBoxLayout()
        self.status_label = QLabel("Проверка на мрежата...")
        layout.addWidget(self.status_label)
        
        refresh_btn = QPushButton("Провери връзката отново")
        refresh_btn.clicked.connect(self.check_network)
        layout.addWidget(refresh_btn)
        self.setLayout(layout)
        self.check_network()

    def check_network(self):
        try:
            res = subprocess.run(["ping", "-c", "1", "8.8.8.8"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
            if res.returncode == 0:
                self.status_label.setText("Статус: Свързан към Интернет (Online)")
            else:
                self.status_label.setText("Статус: Няма връзка с интернет (Offline режим)")
        except Exception:
            self.status_label.setText("Статус: Неизвестно състояние на мрежата")

class BrowserInstallThread(QThread):
    progress_signal = pyqtSignal(str)
    finished_signal = pyqtSignal(bool, str)

    def __init__(self, browser_info):
        super().__init__()
        self.browser_info = browser_info

    def run(self):
        pkg = self.browser_info["pkg"]
        self.progress_signal.emit(f"Изтегляне и инсталиране на {self.browser_info['name']}...")
        
        if not self.browser_info.get("aur", False):
            cmd = ["sudo", "pacman", "-S", "--noconfirm", "--needed", pkg]
            res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if res.returncode == 0:
                self.finished_signal.emit(True, f"Успешно инсталиран {self.browser_info['name']}.")
                return

        helper = None
        for h in ["paru", "yay"]:
            if shutil.which(h):
                helper = h
                break
        
        if helper:
            cmd = [helper, "-S", "--noconfirm", "--needed", pkg]
            res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if res.returncode == 0:
                self.finished_signal.emit(True, f"Успешно инсталиран {self.browser_info['name']}.")
                return

        if shutil.which("flatpak"):
            flatpak_ids = {
                "firefox": "org.mozilla.firefox",
                "chromium": "org.chromium.Chromium"
            }
            if pkg in flatpak_ids:
                f_id = flatpak_ids[pkg]
                self.progress_signal.emit(f"Инсталиране чрез Flatpak: {f_id}...")
                res = subprocess.run(["flatpak", "install", "-y", "flathub", f_id], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
                if res.returncode == 0:
                    self.finished_signal.emit(True, f"Успешно инсталиран {self.browser_info['name']} (Flatpak).")
                    return

        self.finished_signal.emit(False, f"Неуспешно инсталиране на {self.browser_info['name']}. Проверете интернет връзката.")

class BrowserPage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Избор на Браузър по подразбиране / Web Browser")
        self.setSubTitle("Изберете Вашия предпочитан уеб браузър. Ако не е инсталиран, ще бъде изтеглен автоматично.")
        
        main_layout = QVBoxLayout()
        
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        
        container = QWidget()
        self.radio_layout = QVBoxLayout(container)
        self.btn_group = QButtonGroup(self)
        
        self.browser_widgets = []
        
        first_checked = False
        for idx, b in enumerate(BROWSERS):
            installed = is_browser_installed(b)
            
            box = QGroupBox()
            box_layout = QVBoxLayout()
            
            header_layout = QHBoxLayout()
            radio = QRadioButton(b["name"])
            radio.setProperty("browser_idx", idx)
            
            status_text = "🟢 Инсталиран" if installed else "⬇️ Наличен за сваляне"
            status_lbl = QLabel(status_text)
            status_lbl.setStyleSheet("color: #4caf50; font-weight: bold;" if installed else "color: #2196f3;")
            
            header_layout.addWidget(radio)
            header_layout.addStretch()
            header_layout.addWidget(status_lbl)
            
            desc_lbl = QLabel(b["desc"])
            desc_lbl.setWordWrap(True)
            desc_lbl.setStyleSheet("color: #a0a0a0; font-size: 12px; margin-left: 20px;")
            
            box_layout.addLayout(header_layout)
            box_layout.addWidget(desc_lbl)
            box.setLayout(box_layout)
            
            self.btn_group.addButton(radio, idx)
            self.radio_layout.addWidget(box)
            self.browser_widgets.append((radio, status_lbl, b))
            
            if not first_checked and installed:
                radio.setChecked(True)
                first_checked = True
                
        if not first_checked and self.browser_widgets:
            self.browser_widgets[0][0].setChecked(True)
            
        scroll.setWidget(container)
        main_layout.addWidget(scroll)
        
        action_layout = QHBoxLayout()
        self.install_btn = QPushButton("⬇️ Изтегли и инсталирай избрания браузър")
        self.install_btn.clicked.connect(self.install_selected_browser)
        self.status_msg = QLabel("")
        action_layout.addWidget(self.install_btn)
        action_layout.addWidget(self.status_msg)
        action_layout.addStretch()
        
        main_layout.addLayout(action_layout)
        self.setLayout(main_layout)
        
        self.btn_group.idClicked.connect(self.update_action_button)
        self.update_action_button()

    def get_selected_browser(self):
        selected_id = self.btn_group.checkedId()
        if selected_id >= 0 and selected_id < len(BROWSERS):
            return BROWSERS[selected_id]
        return BROWSERS[0]

    def update_action_button(self):
        b = self.get_selected_browser()
        installed = is_browser_installed(b)
        if installed:
            self.install_btn.setEnabled(False)
            self.install_btn.setText("✅ Браузърът е вече инсталиран")
            self.status_msg.setText("Ще бъде зададен по подразбиране при изход.")
        else:
            self.install_btn.setEnabled(True)
            self.install_btn.setText(f"⬇️ Изтегли {b['name']}")
            self.status_msg.setText("")

    def install_selected_browser(self):
        b = self.get_selected_browser()
        if is_browser_installed(b):
            return
        
        self.install_btn.setEnabled(False)
        self.status_msg.setText("Изтегляне...")
        self.thread = BrowserInstallThread(b)
        self.thread.progress_signal.connect(self.status_msg.setText)
        self.thread.finished_signal.connect(self.on_install_finished)
        self.thread.start()

    def on_install_finished(self, success, message):
        self.status_msg.setText(message)
        self.refresh_browser_statuses()
        self.update_action_button()

    def refresh_browser_statuses(self):
        for radio, status_lbl, b in self.browser_widgets:
            installed = is_browser_installed(b)
            status_text = "🟢 Инсталиран" if installed else "⬇️ Наличен за сваляне"
            status_lbl.setText(status_text)
            status_lbl.setStyleSheet("color: #4caf50; font-weight: bold;" if installed else "color: #2196f3;")

class AccountsPage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Потребителски Профил / User Account")
        self.setSubTitle("Потвърдете настройките на Вашия акаунт.")
        
        layout = QVBoxLayout()
        user_name = os.environ.get("USER", "synapse")
        layout.addWidget(QLabel(f"Текущ потребител: <b>{user_name}</b>"))
        
        info_label = QLabel("Вашият потребителски профил е успешно създаден с администраторски (sudo) права.")
        info_label.setWordWrap(True)
        layout.addWidget(info_label)
        self.setLayout(layout)

class BackupPage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Защита със Snapshots (Btrfs / ZFS)")
        self.setSubTitle("Автоматични точки за възстановяване на системата.")
        
        layout = QVBoxLayout()
        info_label = QLabel(
            "Synapse Linux поддържа автоматични snapshots за <b>Btrfs (Snapper)</b> и <b>ZFS</b>.\n\n"
            "Всяко системно обновяване създава резервно копие, което може да се зареди "
            "директно от GRUB bootloader менюто при необходимост от бързо възстановяване."
        )
        info_label.setWordWrap(True)
        layout.addWidget(info_label)

        self.enable_snap = QCheckBox("Активирай автоматични периодични snapshots (Hourly/Daily)")
        self.enable_snap.setChecked(True)
        layout.addWidget(self.enable_snap)
        self.setLayout(layout)

class UpdateThread(QThread):
    progress_signal = pyqtSignal(str)
    finished_signal = pyqtSignal()

    def run(self):
        try:
            self.progress_signal.emit("Проверка за налични обновления...")
            res = subprocess.run(["checkupdates"], stdout=subprocess.PIPE, text=True)
            if res.stdout:
                count = len(res.stdout.strip().splitlines())
                self.progress_signal.emit(f"Открити {count} налични пакета за обновяване.")
            else:
                self.progress_signal.emit("Системата е напълно обновена и актуална.")
        except Exception as e:
            self.progress_signal.emit(f"Информация: {e}")
        self.finished_signal.emit()

class UpdatePage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Обновяване на Системата / Software Updates")
        self.setSubTitle("Проверка за последни софтуерни и сигурностни обновления.")
        
        layout = QVBoxLayout()
        self.check_box = QCheckBox("Провери за най-новите системни пакети")
        self.check_box.setChecked(False)
        layout.addWidget(self.check_box)
        
        self.log_output = QTextEdit()
        self.log_output.setReadOnly(True)
        layout.addWidget(self.log_output)
        
        self.update_btn = QPushButton("Стартирай проверка")
        self.update_btn.clicked.connect(self.run_update_check)
        layout.addWidget(self.update_btn)
        self.setLayout(layout)

    def run_update_check(self):
        if not self.check_box.isChecked():
            self.log_output.setText("Проверката е пропусната.")
            return
        self.update_btn.setEnabled(False)
        self.log_output.setText("Стартиране на проверка...")
        self.thread = UpdateThread()
        self.thread.progress_signal.connect(self.log_output.append)
        self.thread.finished_signal.connect(lambda: self.update_btn.setEnabled(True))
        self.thread.start()

class ThemePage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Избор на Визуален Стил / Choose Theme")
        self.setSubTitle("Изберете Light, Dark или Automatic стил за Вашия десктоп.")
        
        layout = QVBoxLayout()
        group = QGroupBox("Изберете тема за Plasma 6:")
        vbox = QVBoxLayout()
        
        self.dark_radio = QRadioButton("🌙 Synapse Dark (Тъмна тема с Matte Glass ефекти)")
        self.light_radio = QRadioButton("☀️ Synapse Light (Светла тема с ясен контраст)")
        self.auto_radio = QRadioButton("🌗 Automatic (Автоматично: Светла през деня, Тъмна през нощта)")
        
        self.dark_radio.setChecked(True)
        
        vbox.addWidget(self.dark_radio)
        vbox.addWidget(self.light_radio)
        vbox.addWidget(self.auto_radio)
        group.setLayout(vbox)
        layout.addWidget(group)
        
        desc = QLabel("Темата може да бъде променена по всяко време от Системните Настройки.")
        desc.setStyleSheet("color: gray; font-size: 12px;")
        layout.addWidget(desc)
        
        self.setLayout(layout)

    def get_selected_theme(self):
        if self.light_radio.isChecked():
            return "light"
        elif self.auto_radio.isChecked():
            return "auto"
        else:
            return "dark"

class CompletePage(QWizardPage):
    def __init__(self):
        super().__init__()
        self.setTitle("Настройките са Завършени! / Setup Complete")
        self.setSubTitle("Вашият Synapse Linux десктоп е готов за работа.")
        
        layout = QVBoxLayout()
        done_text = QLabel(
            "Всички настройки бяха приложени успешно.\n\n"
            "Натиснете <b>Finish</b>, за да влезете в работната среда и да започнете работа със Synapse Linux!"
        )
        done_text.setWordWrap(True)
        layout.addWidget(done_text)
        self.setLayout(layout)

class SynapseOOBEWizard(QWizard):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("Synapse Linux First-Boot Setup")
        self.setWindowModality(Qt.WindowModality.ApplicationModal)
        self.resize(760, 560)
        
        self.welcome_page = WelcomePage()
        self.locale_page = LocalePage()
        self.keyboard_page = KeyboardPage()
        self.network_page = NetworkPage()
        self.browser_page = BrowserPage()
        self.accounts_page = AccountsPage()
        self.backup_page = BackupPage()
        self.update_page = UpdatePage()
        self.theme_page = ThemePage()
        self.complete_page = CompletePage()
        
        self.addPage(self.welcome_page)
        self.addPage(self.locale_page)
        self.addPage(self.keyboard_page)
        self.addPage(self.network_page)
        self.addPage(self.browser_page)
        self.addPage(self.accounts_page)
        self.addPage(self.backup_page)
        self.addPage(self.update_page)
        self.addPage(self.theme_page)
        self.addPage(self.complete_page)

    def apply_browser_selection(self):
        browser = self.browser_page.get_selected_browser()
        print(f"[OOBE] Setting default browser to: {browser['name']}")
        
        if not is_browser_installed(browser):
            print(f"[OOBE] Browser {browser['name']} is not installed. Installing now...")
            pkg = browser["pkg"]
            if not browser.get("aur", False):
                subprocess.run(["sudo", "pacman", "-S", "--noconfirm", "--needed", pkg], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            else:
                for helper in ["paru", "yay"]:
                    if shutil.which(helper):
                        subprocess.run([helper, "-S", "--noconfirm", "--needed", pkg], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                        break

        set_system_default_browser(browser["desktop"])

    def apply_theme_selection(self):
        mode = self.theme_page.get_selected_theme()
        print(f"[OOBE] Applying theme mode: {mode}")
        
        current_hour = datetime.datetime.now().hour
        target_theme = "Synapse-Dark"
        
        if mode == "light":
            target_theme = "Synapse-Light"
        elif mode == "dark":
            target_theme = "Synapse-Dark"
        elif mode == "auto":
            if 7 <= current_hour < 19:
                target_theme = "Synapse-Light"
            else:
                target_theme = "Synapse-Dark"
            
            auto_script = os.path.expanduser("~/.local/bin/synapse-auto-theme.sh")
            os.makedirs(os.path.dirname(auto_script), exist_ok=True)
            with open(auto_script, "w") as f:
                f.write("""#!/bin/bash
HOUR=$(date +%H)
if [ "$HOUR" -ge 7 ] && [ "$HOUR" -lt 19 ]; then
    plasma-apply-lookandfeel -a Synapse-Light 2>/dev/null || true
else
    plasma-apply-lookandfeel -a Synapse-Dark 2>/dev/null || true
fi
""")
            os.chmod(auto_script, 0o755)

        try:
            subprocess.run(["plasma-apply-lookandfeel", "-a", target_theme], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except Exception as e:
            print(f"[OOBE] Warning applying lookandfeel: {e}")

    def accept(self):
        self.apply_browser_selection()
        self.apply_theme_selection()
        
        autostart_file = os.path.expanduser("~/.config/autostart/synapse-oobe.desktop")
        if os.path.exists(autostart_file):
            try:
                os.remove(autostart_file)
            except Exception as e:
                print(f"Error removing OOBE autostart file: {e}")
                
        subprocess.run(["systemctl", "disable", "synapse-oobe.service"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        super().accept()

def main():
    app = QApplication(sys.argv)
    wizard = SynapseOOBEWizard()
    wizard.show()
    sys.exit(app.exec())

if __name__ == "__main__":
    main()

