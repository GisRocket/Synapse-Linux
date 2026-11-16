# Synapse Run

Synapse Run is a PyQt6 command launcher for KDE Plasma. It supports command and
path completion, recent command history, opening files and folders, and an
optional elevated launch.

## Install from this repository

```sh
git clone https://github.com/GisRocket/Synapse-Linux.git
cd Synapse-Linux/Synapse-Run
chmod +x install.sh
./install.sh
```

## Build an Arch package

```sh
makepkg -si
```

The launcher requires Python, PyQt6, Dolphin, and Konsole.
