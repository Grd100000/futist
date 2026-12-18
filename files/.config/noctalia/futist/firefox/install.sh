#!/usr/bin/env bash
# Link the Futist Firefox skin into the default Firefox profile and turn on custom stylesheets.
# Safe to re-run. Firefox has to be restarted to pick the files up.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$HOME/.config/mozilla/firefox"
[ -d "$root" ] || root="$HOME/.mozilla/firefox"
# the profile the installed Firefox actually opens (installs.ini), else profiles.ini's default
rel="$(awk -F= '/^Default=/{print $2; exit}' "$root/installs.ini" 2>/dev/null || true)"
[ -n "$rel" ] || rel="$(awk -F= '/^Path=/{p=$2} /^Default=1/{print p; exit}' "$root/profiles.ini")"
prof="$root/$rel"
[ -d "$prof" ] || { echo "no Firefox profile found" >&2; exit 1; }
mkdir -p "$prof/chrome"
for f in userChrome.css userContent.css; do
  if [ -e "$prof/chrome/$f" ] && [ ! -L "$prof/chrome/$f" ]; then mv "$prof/chrome/$f" "$prof/chrome/$f.bak"; fi
  ln -sfn "$here/$f" "$prof/chrome/$f"
done
# the colours, generated from the active Noctalia scheme (futist/colors/resolve.py)
state="$HOME/.local/state/futist"
[ -f "$state/futist-colors.css" ] || python3 "$here/../colors/resolve.py"
for f in futist-colors.css futist-content-colors.css; do ln -sfn "$state/$f" "$prof/chrome/$f"; done
pref='user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);'
grep -qxF "$pref" "$prof/user.js" 2>/dev/null || echo "$pref" >> "$prof/user.js"
echo "Futist skin linked into $prof (restart Firefox to load it)"
