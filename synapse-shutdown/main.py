#!/usr/bin/env python3
"""Windows 11-inspired Alt+F4 session dialog for Linux desktops."""

from __future__ import annotations

import os
import platform
import signal
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

from PySide6.QtCore import QObject, QLocale, QTimer, Slot
from PySide6.QtDBus import QDBusConnection
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import (
    QApplication,
    QComboBox,
    QDialog,
    QHBoxLayout,
    QLabel,
    QMessageBox,
    QPushButton,
    QVBoxLayout,
    QWidget,
)


@dataclass(frozen=True)
class Action:
    key: str
    label: str


ACTIONS = [
    Action("switch_user", "switch_user"),
    Action("sign_out", "sign_out"),
    Action("sleep", "sleep"),
    Action("hibernate", "hibernate"),
    Action("shutdown", "shutdown"),
    Action("restart", "restart"),
]

TEXTS = {
    "bg": {
        "switch_user": "Смяна на потребител",
        "sign_out": "Излизане от профила",
        "sleep": "Заспиване",
        "hibernate": "Хибернация",
        "shutdown": "Изключване",
        "restart": "Рестартиране",
        "dialog_title": "Изключване на {os_name}",
        "prompt": "Какво искате да направи компютърът?",
        "cancel": "Отказ",
        "demo_title": "Демо режим",
        "demo_message": "Избрано действие: {action}\nСистемата не е променена.",
        "missing_qdbus_title": "Липсва qdbus",
        "missing_qdbus": "Инсталирайте Qt 6 D-Bus инструмента (обикновено qdbus6), за да използвате Plasma интеграцията.",
        "action_failed": "KDE действието не бе изпълнено",
        "unknown_dbus_error": "Неизвестна D-Bus грешка.",
        "error": "Грешка",
        "action_error": "KDE действието не може да бъде изпълнено.\n{error}",
    },
    "en": {
        "switch_user": "Switch user",
        "sign_out": "Sign out",
        "sleep": "Sleep",
        "hibernate": "Hibernate",
        "shutdown": "Shut down",
        "restart": "Restart",
        "dialog_title": "Shut down {os_name}",
        "prompt": "What do you want the computer to do?",
        "cancel": "Cancel",
        "demo_title": "Demo mode",
        "demo_message": "Selected action: {action}\nThe system was not changed.",
        "missing_qdbus_title": "qdbus is missing",
        "missing_qdbus": "Install the Qt 6 D-Bus tool (usually qdbus6) to use Plasma integration.",
        "action_failed": "KDE action failed",
        "unknown_dbus_error": "Unknown D-Bus error.",
        "error": "Error",
        "action_error": "The KDE action could not be completed.\n{error}",
    },
}


def get_system_language() -> str:
    for variable in ("LC_ALL", "LC_MESSAGES", "LANG"):
        value = os.environ.get(variable, "").split(".")[0].split("@")[0]
        if value and value.upper() not in {"C", "POSIX"}:
            return value.split("_")[0].lower()
    return QLocale.system().name().split("_")[0].lower()


SYSTEM_LANGUAGE = get_system_language()


def tr(key: str, **values: str) -> str:
    language = TEXTS.get(SYSTEM_LANGUAGE, TEXTS["en"])
    template = language.get(key, TEXTS["en"].get(key, key))
    return template.format(**values)


DEMO_MODE = False
DBUS_SERVICE = "org.synapse.Shutdown"
DBUS_PATH = "/Shutdown"
DBUS_INTERFACE = "org.synapse.Shutdown"


def get_os_identity() -> tuple[str, QIcon]:
    release = platform.freedesktop_os_release()
    name = release.get("PRETTY_NAME") or release.get("NAME") or "Linux"
    logo_name = release.get("LOGO", "")
    distro_id = release.get("ID", "")

    icon = QIcon()
    for candidate in (logo_name, f"distributor-logo-{distro_id}" if distro_id else "", "distributor-logo"):
        if candidate:
            icon = QIcon.fromTheme(candidate)
            if not icon.isNull():
                break

    if icon.isNull() and logo_name:
        for folder in (Path("/usr/share/pixmaps"), Path("/usr/share/icons/hicolor/scalable/apps")):
            for suffix in (".svg", ".png", ".xpm"):
                image = folder / f"{logo_name}{suffix}"
                if image.is_file():
                    icon = QIcon(str(image))
                    break
            if not icon.isNull():
                break

    if icon.isNull():
        icon = QIcon.fromTheme("computer")
    return name, icon


def get_power_icon() -> QIcon:
    icon = QIcon.fromTheme("system-shutdown")
    if not icon.isNull():
        return icon

    theme_name = QIcon.themeName()
    candidates = []
    if theme_name:
        candidates.extend(Path("/usr/share/icons").glob(f"{theme_name}/actions/*/system-shutdown.svg"))
    candidates.extend(Path("/usr/share/icons/breeze/actions").glob("*/system-shutdown.svg"))
    for path in candidates:
        if path.is_file():
            return QIcon(str(path))
    return icon


class ShutdownDialog(QDialog):
    def __init__(self, parent=None) -> None:
        super().__init__(parent)
        os_name, os_icon = get_os_identity()
        self.setWindowTitle(tr("dialog_title", os_name=os_name))
        self.setModal(True)
        self.setMinimumSize(560, 260)

        layout = QVBoxLayout(self)
        layout.setContentsMargins(20, 18, 20, 16)
        layout.setSpacing(14)

        header = QHBoxLayout()
        logo = QLabel()
        logo.setFixedSize(76, 76)
        if not os_icon.isNull():
            logo.setPixmap(os_icon.pixmap(76, 76))
        header.addWidget(logo)
        os_label = QLabel(os_name)
        os_font = os_label.font()
        os_font.setBold(True)
        os_font.setPointSize(os_font.pointSize() + 6)
        os_label.setFont(os_font)
        header.addWidget(os_label)
        header.addStretch(1)
        layout.addLayout(header)

        prompt = QLabel(tr("prompt"))
        layout.addWidget(prompt)

        self.combo = QComboBox()
        for action in ACTIONS:
            self.combo.addItem(tr(action.label), action.key)
        self.combo.setCurrentIndex(4)
        layout.addWidget(self.combo)

        buttons = QHBoxLayout()
        buttons.addStretch(1)
        cancel = QPushButton(tr("cancel"))
        cancel.clicked.connect(self.reject)
        ok = QPushButton("OK")
        ok.setObjectName("primary")
        ok.clicked.connect(self.accept)
        buttons.addWidget(cancel)
        buttons.addWidget(ok)
        layout.addLayout(buttons)
        self.resize(620, 300)
        self.accepted.connect(self.run_selected_action)

    def run_selected_action(self) -> None:
        run_action(self.combo.currentData(), self)


class ShutdownService(QObject):
    """Фонова услуга, която слуша за заявки по D-Bus от глобален шорткът."""

    def __init__(self) -> None:
        super().__init__()
        self.dialog: ShutdownDialog | None = None

    @Slot()
    def OpenDialog(self) -> None:
        # Keep one reusable dialog. Closing it hides the window; it must not
        # destroy the session service or leave a stale hidden widget behind.
        if self.dialog is None:
            self.dialog = ShutdownDialog()
        self.dialog.show()
        self.dialog.raise_()
        self.dialog.activateWindow()


def run_action(key: str, parent: QWidget) -> None:
    if DEMO_MODE:
        label_key = next((action.label for action in ACTIONS if action.key == key), key)
        QMessageBox.information(parent, tr("demo_title"), tr("demo_message", action=tr(label_key)))
        return

    if key == "shutdown":
        kde_call("org.kde.Shutdown", "/Shutdown", "org.kde.Shutdown.logoutAndShutdown", parent)
    elif key == "restart":
        kde_call("org.kde.Shutdown", "/Shutdown", "org.kde.Shutdown.logoutAndReboot", parent)
    elif key == "sleep":
        kde_call("org.kde.Solid.PowerManagement", "/org/kde/Solid/PowerManagement/Actions/SuspendSession", "org.kde.Solid.PowerManagement.Actions.SuspendSession.suspendToRam", parent)
    elif key == "hibernate":
        kde_call("org.kde.Solid.PowerManagement", "/org/kde/Solid/PowerManagement/Actions/SuspendSession", "org.kde.Solid.PowerManagement.Actions.SuspendSession.suspendToDisk", parent)
    elif key == "sign_out":
        kde_call("org.kde.Shutdown", "/Shutdown", "org.kde.Shutdown.logout", parent)
    elif key == "switch_user":
        seat = os.environ.get("XDG_SEAT", "seat0").capitalize()
        kde_call("org.freedesktop.DisplayManager", f"/org/freedesktop/DisplayManager/{seat}", "org.freedesktop.DisplayManager.Seat.SwitchToGreeter", parent, system_bus=True)


def kde_call(service: str, path: str, method: str, parent: QWidget, *, system_bus: bool = False) -> None:
    qdbus = next((shutil.which(name) for name in ("qdbus6", "qdbus-qt6", "qdbus") if shutil.which(name)), None)
    if not qdbus:
        QMessageBox.warning(parent, tr("missing_qdbus_title"), tr("missing_qdbus"))
        return
    args = (["--system"] if system_bus else []) + [service, path, method]
    try:
        result = subprocess.run([qdbus, *args], capture_output=True, text=True, timeout=8, check=False)
        if result.returncode != 0:
            detail = result.stderr.strip() or result.stdout.strip() or tr("unknown_dbus_error")
            QMessageBox.warning(parent, tr("action_failed"), detail)
    except (OSError, subprocess.TimeoutExpired) as exc:
        QMessageBox.critical(parent, tr("error"), tr("action_error", error=str(exc)))


def main() -> int:
    global DEMO_MODE
    DEMO_MODE = "--demo" in sys.argv
    dbus_service_mode = "--dbus-service" in sys.argv
    for flag in ("--demo", "--dbus-service"):
        if flag in sys.argv:
            sys.argv.remove(flag)

    app = QApplication(sys.argv)
    app.setApplicationName("Synapse Shutdown")
    app.setDesktopFileName("synapse-shutdown")
    app.setWindowIcon(get_power_icon())

    if dbus_service_mode:
        # Режим на фонова услуга (daemon)
        app.setQuitOnLastWindowClosed(False)
        bus = QDBusConnection.sessionBus()
        
        if not bus.registerService(DBUS_SERVICE):
            # If started manually while the autostart daemon is already up,
            # forward the request to it and exit this duplicate process.
            qdbus = next(
                (shutil.which(name) for name in ("qdbus6", "qdbus-qt6", "qdbus") if shutil.which(name)),
                None,
            )
            if qdbus:
                subprocess.run(
                    [qdbus, DBUS_SERVICE, DBUS_PATH, f"{DBUS_INTERFACE}.OpenDialog"],
                    check=False,
                    timeout=5,
                )
            return 0

        service = ShutdownService()
        if not bus.registerObject(DBUS_PATH, DBUS_INTERFACE, service, QDBusConnection.RegisterOption.ExportAllSlots):
            return 1
    else:
        # Нормален еднократен старт (ако се пусне директно през терминал)
        dialog = ShutdownDialog()
        dialog.finished.connect(app.quit)
        dialog.show()

    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
