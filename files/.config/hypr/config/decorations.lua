-- Look and feel configuration

hl.config({
    general = {
        gaps_in = 3,
        gaps_out = 8,
        border_size = 1,
        extend_border_grab_area = 10,
        resize_on_border = true,
        -- Built-in magnetic snapping (to other windows / near edges) is off: windows only snap
        -- when dropped on a screen edge, handled by config/snap.lua
        snap = {
            enabled = false,
            window_gap = 12,
            monitor_gap = 12,
            border_overlap = false,
            respect_gaps = true,
        },
        col = {
            active_border = {
                colors = { CACHYLGREEN, CACHYDGREEN },
                angle = 45,
            },
            inactive_border = CACHYGRAY,
        },
    },
    group = {
        col = {
            border_active = CACHYLBLUE,
            border_inactive = CACHYGRAY,
            border_locked_active = CACHYDBLUE,
            border_locked_inactive = CACHYGRAY,
        },
        groupbar = {
            col = {
                active = CACHYLGREEN,
                inactive = CACHYGRAY,
                locked_active = CACHYDBLUE,
                locked_inactive = CACHYGRAY,
            },
        },
    },
    decoration = {
        dim_special = 0.3,
        rounding = 0, -- Futist: square frames
        active_opacity = 1.0,
        inactive_opacity = 0.94,
        fullscreen_opacity = 1,
        shadow = { enabled = false }, -- Futist: flat, no glow
        blur = {
            size = 5,
            passes = 4,
            special = true,
        },
    },
})
