function isApplicationWindow(window) {
    return window && !window.deleted && (
        window.normalWindow || window.dialog || window.utility || window.toolbar
    );
}

function handleAltF4() {
    const active = workspace.activeWindow;

    // The installer gives this script ownership of Alt+F4 because KWin's
    // built-in Window Close shortcut would otherwise win the conflict.
    // Preserve the familiar behavior explicitly, then show the dialog only
    // when the desktop has no ordinary active window.
    if (isApplicationWindow(active)) {
        active.closeWindow();
        return;
    }

    // On the desktop, only open the dialog after every application window has
    // gone away (including minimized windows and windows on other desktops).
    const windows = workspace.stackingOrder;
    const hasOpenApplication = windows.some(isApplicationWindow);
    if (hasOpenApplication) {
        return;
    }

    callDBus(
        "org.synapse.Shutdown",
        "/Shutdown",
        "org.synapse.Shutdown",
        "OpenDialog"
    );
}

registerShortcut(
    "Synapse Shutdown",
    "Open shutdown options when no application windows are open; otherwise close the active window",
    "Alt+F4",
    handleAltF4
);
