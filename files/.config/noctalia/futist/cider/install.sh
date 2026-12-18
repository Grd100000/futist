#!/usr/bin/env bash
# Put the Futist stylesheet into Cider's custom CSS (visual.customCSS in spa-config.yml).
# Cider must be closed: it rewrites its config on exit. Safe to re-run after editing futist.css.
# ~/.local/bin/cider re-runs it before Cider starts whenever the Futist colours have changed.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cfg="${XDG_CONFIG_HOME:-$HOME/.config}/sh.cider.genten/spa-config.yml"
if pgrep -x Cider >/dev/null; then
  echo "Close Cider first (it would overwrite the change on exit)." >&2; exit 1
fi
cp "$cfg" "$cfg.bak-futist"
# colours first (generated from the active Noctalia scheme by futist/colors/resolve.py), then shapes
colors="$HOME/.local/state/futist/cider-colors.css"
[ -f "$colors" ] || python3 "$here/../colors/resolve.py"
python3 - "$cfg" "$colors" "$here/futist.css" <<'EOF'
import json, re, sys
cfg, css = sys.argv[1], open(sys.argv[2]).read() + "\n" + open(sys.argv[3]).read()
lines = open(cfg).read().split("\n")
section, done = None, False
for i, l in enumerate(lines):
    if l and not l.startswith(" "):
        section = l.split(":")[0]
    # the top-level visual.customCSS (two-space indent), kept on one line as a JSON-style string
    if section == "visual" and l.startswith("  customCSS:"):
        # Cider itself saves the value as a multi-line block; drop its continuation lines
        # (anything indented deeper than the key) before writing the new one-line value
        end = i + 1
        while end < len(lines) and (lines[end].strip() == "" or re.match(r"^ {3,}", lines[end])):
            end += 1
        lines[i:end] = ["  customCSS: " + json.dumps(css)]
        done = True
        break
if not done:
    sys.exit("visual.customCSS not found in " + cfg)
open(cfg, "w").write("\n".join(lines))
EOF
echo "Futist CSS installed into Cider (backup: $cfg.bak-futist). Start Cider to see it."
