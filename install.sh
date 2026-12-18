#!/bin/sh
# Futist installer: opens the setup wizard (installer/shell.qml). Nothing changes until you press INSTALL.
cd "$(dirname "$0")" || exit 1
if ! command -v qs >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
    echo "The Futist installer needs Quickshell and Python first."
    command -v pacman >/dev/null 2>&1 && echo "    sudo pacman -S --needed quickshell python"
    exit 1
fi
if [ -z "$WAYLAND_DISPLAY$DISPLAY" ]; then
    echo "Run this from a desktop session (any desktop works)."
    echo "Without one: python3 installer/futist-install.py --help"
    exit 1
fi
exec qs -p installer/shell.qml
