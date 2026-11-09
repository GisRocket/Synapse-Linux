#!/bin/sh
set -e

echo "Installing Synapse Linux Run Window..."


sudo cp synapse_run.py /usr/bin/synapse-run
sudo chmod +x /usr/bin/synapse-run


if [ -f synapse-run.desktop ]; then
    sudo cp synapse-run.desktop /usr/share/applications/
fi


if [ -f org.gisrocket.synapse_run.metainfo.xml ]; then
    sudo mkdir -p /usr/share/metainfo
    sudo cp org.gisrocket.synapse_run.metainfo.xml /usr/share/metainfo/
fi

echo "Done! Synapse Run is now integrated with your system and KDE Discover."