#!/bin/sh
# Install the Futist Limine look (needs sudo): wallpaper onto the ESP, options into /boot/limine.conf.
# Build first with make-limine.py [THEME]. Undo: sudo cp /boot/limine.conf.pre-futist /boot/limine.conf
set -e
D=$(dirname "$(readlink -f "$0")")
[ -f "$D/futist-limine.png" ] && [ -f "$D/futist-limine.conf" ] || { echo "run $D/make-limine.py first"; exit 1; }
sudo install -m 644 "$D/futist-limine.png" /boot/futist-limine.png
echo "global options now in /boot/limine.conf:"
sudo python3 "$D/patch-conf.py" /boot/limine.conf "$D/futist-limine.conf" /boot/futist-limine.png
# a config checksum enrolled into the Limine binary must be refreshed after any edit
if grep -qs '^ENABLE_ENROLL_LIMINE_CONFIG=yes' /etc/default/limine; then sudo limine-enroll-config; fi
echo "Futist Limine menu installed; it shows on the next boot."
