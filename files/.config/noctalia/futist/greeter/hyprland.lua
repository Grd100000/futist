-- Futist login screen compositor: a bare Hyprland that only shows the login screen (qml/shell.qml).
-- Started by futist-greeter-session as the greeter user; install.sh copies this to
-- /usr/local/share/futist-greeter/hyprland.lua and fills in the keyboard layout.
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })

hl.config({
    input = {
        kb_layout = "@KB_LAYOUT@",
        accel_profile = "flat",
    },
    general = { border_size = 0, gaps_in = 0, gaps_out = 0 },
    animations = { enabled = false },
    ecosystem = { no_update_news = true, no_donation_nag = true },
    misc = {
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        force_default_wallpaper = 0,
        disable_watchdog_warning = true,   -- started directly, not through start-hyprland
    },
})

hl.on("hyprland.start", function ()
    -- runs the login screen; when it quits (after starting your session, or a crash) this Hyprland exits
    hl.exec_cmd("/usr/local/bin/futist-greeter-session --inner")
end)
