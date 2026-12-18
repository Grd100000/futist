#!/bin/sh
# Install the Futist boot splash (needs sudo). Undo: sudo plymouth-set-default-theme cachyos && sudo limine-mkinitcpio
set -e
sudo rm -rf /usr/share/plymouth/themes/futist
sudo cp -r "$(dirname "$0")/futist" /usr/share/plymouth/themes/futist
sudo plymouth-set-default-theme futist
sudo limine-mkinitcpio
echo "Futist splash installed; it shows on the next boot."
