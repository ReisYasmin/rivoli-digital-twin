#!/usr/bin/env bash
# Rebuild the SUMO network after editing rivoli.nod.xml or rivoli.edg.xml (macOS / Linux).
# Windows: use build_network.bat
set -e
cd "$(dirname "$0")"
netconvert --node-files rivoli.nod.xml --edge-files rivoli.edg.xml --output-file rivoli.net.xml
echo "rivoli.net.xml rebuilt."
