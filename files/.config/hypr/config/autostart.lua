-- Auto-start config
-- if you dont use UWSM add your auto start programs here, otherwise use XDG autostart https://wiki.archlinux.org/title/XDG_Autostart

hl.on("hyprland.start", function ()
    hl.exec_cmd("dbus-update-activation-environment --systemd --all")
    hl.exec_cmd("noctalia")
    -- theme picked in the Futist installer, applied once Noctalia is up (first login only)
    hl.exec_cmd("sh -c 'f=$HOME/.local/state/futist/pending-theme; [ -f \"$f\" ] || exit 0; sleep 4; \"$HOME/.local/bin/futist-theme\" set \"$(cat \"$f\")\" && rm -f \"$f\"'")
    hl.exec_cmd("sh -c 'command -v easyeffects >/dev/null && exec easyeffects --gapplication-service'") -- equalizer, if installed
    -- monitor with two inputs (gaming output): make sure it shows the desktop after login
    hl.exec_cmd("sh -c 'command -v futist-gaming >/dev/null && exec futist-gaming desktop'")
end)
