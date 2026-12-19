#!/bin/sh
# Go back to the previous login screen (Noctalia's): sudo ~/.config/noctalia/futist/greeter/uninstall.sh
set -eu
[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
C=/etc/greetd/config.toml
if [ -f "$C.pre-futist" ]; then cp -p "$C.pre-futist" "$C"; rm -f "$C.pre-futist"
else
    printf '[terminal]\nvt = 1\n\n[default_session]\ncommand = "/usr/bin/noctalia-greeter-session"\nuser = "greeter"\n' > "$C"
fi
rm -rf /usr/local/share/futist-greeter
rm -f /usr/local/bin/futist-greeter-session /usr/local/bin/futist-greeter-apply
echo "Previous login screen restored; it shows at the next login."
