#!/bin/sh
# Install the Futist login screen (needs sudo):  sudo ~/.config/noctalia/futist/greeter/install.sh
# Puts the login screen in /usr/local/share/futist-greeter, two small programs in /usr/local/bin, and
# points greetd at it (the old /etc/greetd/config.toml is kept as config.toml.pre-futist).
# Undo: sudo ~/.config/noctalia/futist/greeter/uninstall.sh
# If it ever fails to start, futist-greeter-session falls back to Noctalia's login screen; and a text login
# is always on Ctrl+Alt+F2.
set -eu
[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
U="${SUDO_USER:?run with sudo from your own account}"
UH="$(getent passwd "$U" | cut -d: -f6)"
HERE="$(cd "$(dirname "$0")" && pwd)"
BAR="$UH/.config/quickshell/futist-bar"
S=/usr/local/share/futist-greeter
command -v greetd >/dev/null && getent passwd greeter >/dev/null || { echo "needs greetd and its greeter user" >&2; exit 1; }

echo "building the look as $U..."
STAGE="$(sudo -u "$U" python3 "$HERE/make-assets.py")"

install -d -m 755 "$S" "$S/qml" "$S/assets"
install -m 644 "$HERE"/qml/*.qml "$S/qml/"
for f in Slant Glitch HudButton; do install -m 644 "$BAR/$f.qml" "$S/qml/"; done
kb="$(sed -n 's/.*kb_layout *= *"\([^"]*\)".*/\1/p' "$UH/.config/hypr/config/inputs.lua" 2>/dev/null | head -1)"
sed "s/@KB_LAYOUT@/${kb:-us}/" "$HERE/hyprland.lua" > "$S/hyprland.lua"; chmod 644 "$S/hyprland.lua"
gpu="$(sed -n 's/^desktop_gpu *= *"\([0-9a-fA-F:.]*\)".*/\1/p' "$UH/.config/futist/futist.toml" 2>/dev/null | head -1)"
# the monitor input of the desktop GPU, when the gaming output (two cables) is set up
din=""
if [ -f /etc/systemd/system/futist-gaming.service ]; then
    din="$(sed -n 's/^DESKTOP_INPUT=\(0x[0-9a-fA-F]*\).*/\1/p' "$UH/.config/futist/gaming.conf" 2>/dev/null | head -1)"
    din="${din:-0x11}"
fi
printf 'DESKTOP_GPU=%s\nDESKTOP_INPUT=%s\n' "$gpu" "$din" > "$S/env"; chmod 644 "$S/env"
install -m 755 "$HERE/futist-greeter-session" /usr/local/bin/futist-greeter-session
install -m 755 "$HERE/futist-greeter-apply" /usr/local/bin/futist-greeter-apply
/usr/local/bin/futist-greeter-apply "$STAGE" >/dev/null

echo "checking the compositor config..."
# as the greeter user, with a throwaway runtime folder (Hyprland refuses to run without one; greetd's
# login gives the real one)
rt="$(mktemp -d)"; chown greeter: "$rt"; chmod 700 "$rt"
out="$(cd / && sudo -u greeter env XDG_RUNTIME_DIR="$rt" Hyprland --verify-config -c "$S/hyprland.lua" 2>&1)"
rm -rf "$rt"
printf '%s\n' "$out" | grep -q "config ok" || {
    printf '%s\n' "$out" | tail -5 >&2
    echo "Hyprland rejected $S/hyprland.lua; greetd left unchanged" >&2; exit 1; }

C=/etc/greetd/config.toml
[ -f "$C.pre-futist" ] || cp -p "$C" "$C.pre-futist"
cat > "$C" <<CONF
# Futist login screen (~/.config/noctalia/futist/greeter). Previous config: $C.pre-futist
[terminal]
vt = 1

[default_session]
command = "/usr/local/bin/futist-greeter-session"
user = "greeter"
CONF
echo "Futist login screen installed (keyboard: ${kb:-us}, desktop GPU: ${gpu:-default})."
echo "It shows at the next login. Undo: sudo $HERE/uninstall.sh"
