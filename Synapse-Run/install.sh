#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

echo "Installing Synapse Run..."
sudo install -Dm755 "$SCRIPT_DIR/synapse-run" /usr/bin/synapse-run
sudo install -Dm644 "$SCRIPT_DIR/synapse-run.desktop" \
    /usr/share/applications/synapse-run.desktop
sudo install -Dm644 "$SCRIPT_DIR/org.gisrocket.synapse_run.metainfo.xml" \
    /usr/share/metainfo/org.gisrocket.synapse_run.metainfo.xml
sudo install -Dm644 "$SCRIPT_DIR/LICENSE" \
    /usr/share/licenses/synapse-run/LICENSE

echo "Synapse Run is installed."
