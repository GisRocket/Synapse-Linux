# Synapse Linux Run 🚀

The fast, lightweight Windows-like Run dialog (`Win+R`) from Synapse Linux written in PyQt6 for KDE Plasma / Linux desktop.

## Features
- **Window Shortcuts:** `cmd` -> Konsole, `taskmgr` -> System Monitor, `calc` -> KCalc, `notepad` -> KWrite.
- **Auto-completion:** System binaries and filesystem path autocompletion with full `~` support.
- **Multitasking:** Automatically opens folder paths in a new Dolphin window.
- **Memory** Synapse-Run remembers your commands in txt file.
- **Elevated Privileges:** Native `sudo` checkbox integration.

## Installation

### Option 1: Direct Script Installation
```bash
git clone [https://github.com/GisRocket/Synapse-Linux.git](https://github.com/GisRocket/Synapse-Linux.git)
cd Synapse-Linux/Synapse-Run
chmod +x install.sh
./install.sh

### Option 2: Arch Linux (Local PKGBUILD)
```bash
    git clone [https://github.com/GisRocket/Synapse-Linux.git](https://github.com/GisRocket/Synapse-Linux.git)
    cd Synapse-Linux/Synapse-Run
    makepkg -si