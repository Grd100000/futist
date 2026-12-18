#!/usr/bin/env bash
# Runs after Noctalia re-renders the Futist colour scheme (any scheme change, every dark/light switch),
# right after futist/colors/resolve.py has written ~/.local/state/futist/palette.json:
# redraw what is drawn from the colours (only when they changed), then point everything at this mode.
state="$HOME/.local/state/futist"
futist="$HOME/.config/noctalia/futist"
read -r mode source sum < <(python3 -c '
import hashlib, json, sys
try:
    p = json.load(open(sys.argv[1]))
    s = hashlib.sha1(json.dumps([p["dark"], p["light"]], sort_keys=True).encode()).hexdigest()
    print(p.get("mode", "dark"), p.get("source", "custom"), s)
except Exception:
    print("dark custom -")' "$state/palette.json")
case "$mode" in light|dark) ;; *) mode=dark ;; esac

# ---- redraw from the colours, only when they changed (a dark/light switch alone redraws nothing)
changed=
if [ "$sum" != "-" ] && [ "$sum" != "$(cat "$state/built.sum" 2>/dev/null)" ]; then
    changed=1
    python3 "$futist/make-wallpapers.py" >/dev/null 2>&1         # fast (~0.1 s): before it is set
fi

# ---- wallpaper: the Futist board, unless the colours come from the wallpaper. Then the user's own
# wallpaper stays (setting the board would make the colours follow the board, the board the colours).
if [ "$source" != "wallpaper" ]; then
    noctalia msg wallpaper-set "$HOME/Pictures/Wallpapers/Futist/$mode/futist.png" >/dev/null 2>&1
fi
hyprctl reload >/dev/null 2>&1                                                       # borders
systemctl --user kill --kill-whom=main -s USR1 futist-portrait.service >/dev/null 2>&1  # portrait panel
qs -c futist-bar ipc call theme refresh >/dev/null 2>&1                                # Futist bar
systemctl --user kill --kill-whom=main -s USR1 futist-keys.service >/dev/null 2>&1    # keyboard lighting

# ---- icons (folders, file types, sidebar icons) for this mode (futist/icons/make-icons.py)
icons="Futist-${mode^}"
if [ -n "$changed" ] || [ ! -f "$HOME/.local/share/icons/$icons/index.theme" ]; then
    python3 "$futist/icons/make-icons.py" >/dev/null 2>&1
    # running GTK apps only reload icons when the theme name changes: bounce it
    if [ "$(gsettings get org.gnome.desktop.interface icon-theme)" = "'$icons'" ]; then
        gsettings set org.gnome.desktop.interface icon-theme Adwaita >/dev/null 2>&1
        sleep 0.3
    fi
fi
gsettings set org.gnome.desktop.interface icon-theme "$icons" >/dev/null 2>&1

# ---- the slow part in the background: lock screens (~3 s), Cider (only while it is closed;
# otherwise ~/.local/bin/cider applies the colours on its next start)
lock_set() { noctalia msg config-set lockscreen.wallpaper "\"$futist/lock/lock-$mode.png\"" >/dev/null 2>&1; }
if [ -n "$changed" ]; then
    (
        flock 9
        python3 "$futist/lock/make-lock.py" >/dev/null 2>&1
        lock_set
        if ! pgrep -x Cider >/dev/null; then
            bash "$futist/cider/install.sh" >/dev/null 2>&1 &&
                cat "$state/cider-colors.css" "$futist/cider/futist.css" > "$state/cider-installed.css"   # same stamp as ~/.local/bin/cider
        fi
        echo "$sum" > "$state/built.sum"
    ) 9>"$state/rebuild.lock" >/dev/null 2>&1 &
else
    lock_set
fi
