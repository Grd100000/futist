local mainMod = "SUPER"
local noctCall = "noctalia msg "
local launchPrefix = "uwsm app -- " -- if you are not using UWSM, make this empty (e.g. "")

-- AZERTY fix: the number-row keys emit symbols (& é " ' ...) without Shift, so
-- binding to the digit characters fails. Bind by physical keycode instead.
-- Digit d -> evdev keycode: 1..9 => 10..18, 0 => 19
local function digitCode(d)
    return "code:" .. (d == 0 and 19 or (9 + d))
end

---------------------------
---- WINDOW MANAGEMENT ----
---------------------------

-- Window manipulation
hl.bind(mainMod .. " + CONTROL + Escape", hl.dsp.exec_cmd("hyprctl kill"))   -- click a window to force-kill it
hl.bind(mainMod .. " + Escape",      hl.dsp.exec_cmd("futist-screensaver preview"))  -- Futist screensaver now
hl.bind(mainMod .. " + SHIFT + G",   hl.dsp.exec_cmd("futist-gamemode toggle"))      -- game mode by hand (auto with games)
hl.bind(mainMod .. " + ALT + G",     hl.dsp.exec_cmd("futist-gaming toggle"))        -- gaming output: Steam on the NVIDIA card, or back into a running game
hl.bind(mainMod .. " + ALT + SHIFT + G", hl.dsp.exec_cmd("futist-gaming stop"))      -- quit gaming output (in a game: Ctrl+Alt+F1 first)
hl.bind(mainMod .. " + Q",           hl.dsp.window.close())
hl.bind(mainMod .. " + ALT + Space", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mainMod .. " + D",           hl.dsp.window.fullscreen({ mode = 1 }))
hl.bind(mainMod .. " + F",           hl.dsp.window.fullscreen())
hl.bind(mainMod .. " + J",           hl.dsp.layout("togglesplit"))

-- Change focus
hl.bind(mainMod .. " + Left",  hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + Right", hl.dsp.focus({ direction = "right" }))
hl.bind(mainMod .. " + Up",    hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + Down",  hl.dsp.focus({ direction = "down" }))
hl.bind("ALT + Tab",           hl.dsp.window.cycle_next())
hl.bind(mainMod .. " + Tab",         hl.dsp.exec_cmd("qs -c futist-bar ipc call switcher next"))   -- Futist switcher: hold SUPER,
hl.bind(mainMod .. " + SHIFT + Tab", hl.dsp.exec_cmd("qs -c futist-bar ipc call switcher prev"))   -- tap Tab, release to switch

-- Move active window around workspaces & monitors
hl.bind(mainMod .. " + SHIFT + Up",                   hl.dsp.window.move({ direction = "u" }))
hl.bind(mainMod .. " + SHIFT + Right",                hl.dsp.window.move({ direction = "r" }))
hl.bind(mainMod .. " + SHIFT + Left",                 hl.dsp.window.move({ direction = "l" }))
hl.bind(mainMod .. " + SHIFT + Down",                 hl.dsp.window.move({ direction = "d" }))
hl.bind(mainMod .. " + SHIFT + " .. digitCode(1),     hl.dsp.window.move({ monitor = MONITOR1 }))
hl.bind(mainMod .. " + SHIFT + " .. digitCode(2),     hl.dsp.window.move({ monitor = MONITOR2 }))
hl.bind(mainMod .. " + SHIFT + " .. digitCode(3),     hl.dsp.window.move({ monitor = MONITOR3 }))
hl.bind(mainMod .. " + SHIFT + mouse_up",             hl.dsp.window.move({ monitor   = "-1" }))
hl.bind(mainMod .. " + SHIFT + mouse_down",           hl.dsp.window.move({ monitor   = "+1" }))
-- Carry the window to the next/previous desktop. The ring is this monitor's
-- desktops that are in use (or persistent) plus ONE new empty desktop after
-- the last one, so carrying right off the last desktop opens a new one first
-- and only the next press wraps to the start (left from the first desktop
-- lands on that new one).
WSRING = {}
function WSRING.target(step)
    local win = hl.get_active_window()
    if not win or not win.workspace or not win.workspace.id or win.workspace.id < 1 then return nil end
    local cur = win.workspace.id
    local mon = win.workspace.monitor and win.workspace.monitor.name
    local ring, top = {}, 0
    for _, ws in ipairs(hl.get_workspaces()) do
        if ws.id and ws.id > 0 and not ws.special and ws.monitor and ws.monitor.name == mon then
            local others = ws.windows - ((ws.id == cur) and 1 or 0)
            if others > 0 or ws.is_persistent then
                ring[#ring + 1] = ws.id
                if ws.id > top then top = ws.id end
            end
        end
    end
    ring[#ring + 1] = top + 1
    table.sort(ring)
    if step > 0 then
        for _, id in ipairs(ring) do if id > cur then return id end end
        return ring[1]
    else
        for i = #ring, 1, -1 do if ring[i] < cur then return ring[i] end end
        return ring[#ring]
    end
end
function WSRING.move(step)
    local id = WSRING.target(step)
    if id then hl.dispatch(hl.dsp.window.move({ workspace = id })) end
end
hl.bind(mainMod .. " + CONTROL + SHIFT + Right",      function() WSRING.move(1) end)
hl.bind(mainMod .. " + CONTROL + SHIFT + Left",       function() WSRING.move(-1) end)
hl.bind(mainMod .. " + CONTROL + SHIFT + mouse_up",   hl.dsp.window.move({ workspace = "m-1" }))
hl.bind(mainMod .. " + CONTROL + SHIFT + mouse_down", hl.dsp.window.move({ workspace = "m+1" }))
for i = 1, NUM_WPM do
    local key = i % 10
    hl.bind(mainMod .. " + SHIFT + CONTROL + " .. digitCode(key), hl.dsp.window.move({ workspace = "m~" .. i }))
end
for i = 1, NUM_WPM do
    local key = i % 10
    hl.bind(mainMod .. " + SHIFT + ALT + " .. digitCode(key), hl.dsp.window.move({ workspace = "m~" .. i, follow = false }))
end

-- Move & Resize with mouse
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag())
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize())

-- Zoom
local function zoomfunction(value)
    local zoomvalue = hl.get_config("cursor:zoom_factor")
    if (zoomvalue + value) > 3.0 then
        hl.config({ cursor = { zoom_factor = 3.0 } })
    elseif (zoomvalue + value) < 1.0 then
        hl.config({ cursor = { zoom_factor = 1.0 } })
    else
        hl.config({ cursor = { zoom_factor = zoomvalue + value } })
    end
end
hl.bind(mainMod .. " + Minus", function() zoomfunction(-0.3) end, { repeating = true})
hl.bind(mainMod .. " + Plus", function() zoomfunction(0.3) end, { repeating = true })

--# Zoom with keypad
hl.bind(mainMod .. " + code:82", function() zoomfunction(-0.3) end, { repeating = true })
hl.bind(mainMod .. " + code:86", function() zoomfunction(0.3) end, { repeating = true })


------------------
---- LAUNCHER ----
------------------

hl.bind(mainMod .. " + Return",     hl.dsp.exec_cmd(launchPrefix .. TERMINAL))
hl.bind(mainMod .. " + E",          hl.dsp.exec_cmd(launchPrefix .. FILE_MANAGER))
hl.bind(mainMod .. " + T",          hl.dsp.exec_cmd(launchPrefix .. EDITOR))
hl.bind(mainMod .. " + C",          hl.dsp.exec_cmd(launchPrefix .. CALCULATOR))
hl.bind("XF86Calculator",           hl.dsp.exec_cmd(launchPrefix .. CALCULATOR))
hl.bind(mainMod .. " + W",          hl.dsp.exec_cmd(launchPrefix .. BROWSER))
hl.bind("CONTROL + SHIFT + Escape", hl.dsp.exec_cmd(launchPrefix .. TERMINAL .. " -e btop"))
hl.bind(mainMod .. " + Z",          hl.dsp.exec_cmd(noctCall .. "settings-toggle"))
hl.bind(mainMod .. " + X",          hl.dsp.exec_cmd("qs -c futist-bar ipc call control toggle"))
hl.bind(mainMod .. " + Space",      hl.dsp.exec_cmd("qs -c futist-bar ipc call launcher toggle"))
hl.bind(mainMod .. " + period",     hl.dsp.exec_cmd("qs -c futist-bar ipc call launcher search '/emo '"))   -- Futist launcher, emoji mode
hl.bind(mainMod .. " + L",          hl.dsp.exec_cmd("qs -c futist-bar ipc call lock lock"))   -- Futist lock (Lock.qml)
hl.bind(mainMod .. " + ALT + C",    hl.dsp.exec_cmd("qs -c futist-bar ipc call session toggle"))
hl.bind(mainMod .. " + comma",      hl.dsp.exec_cmd("qs -c futist-bar ipc call settings toggle"))   -- Futist SETTINGS (futist.toml)
hl.bind(mainMod .. " + SHIFT + T",  hl.dsp.exec_cmd(noctCall .. "theme-mode-toggle"))
-- Futist themes: browse and pick (THEMES panel), then cycle through the selected ones
hl.bind(mainMod .. " + CTRL + T",         hl.dsp.exec_cmd("qs -c futist-bar ipc call themes toggle"))
hl.bind(mainMod .. " + ALT + T",          hl.dsp.exec_cmd("futist-theme next"))
hl.bind(mainMod .. " + ALT + SHIFT + T",  hl.dsp.exec_cmd("futist-theme prev"))

---------------------------
---- HARDWARE CONTROLS ----
---------------------------

-- Audio
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd(noctCall .. "volume-up"),   { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd(noctCall .. "volume-down"), { locked = true, repeating = true })
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd(noctCall .. "volume-mute"), { locked = true })
hl.bind("XF86AudioMicMute",     hl.dsp.exec_cmd(noctCall .. "mic-mute"),    { locked = true })

-- Lock keys: passed through to apps as normal (non_consuming); this only tells Futist's OSD to look
-- (futist-bar/Toggles.qml; Hyprland has no lock-key event)
hl.bind("Caps_Lock", hl.dsp.exec_cmd("qs -c futist-bar ipc call keys locks"), { locked = true, non_consuming = true })
hl.bind("Num_Lock",  hl.dsp.exec_cmd("qs -c futist-bar ipc call keys locks"), { locked = true, non_consuming = true })

-- Media
hl.bind("XF86AudioPlay",  hl.dsp.exec_cmd(noctCall .. "media toggle"),   { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd(noctCall .. "media toggle"),   { locked = true })
hl.bind("XF86AudioNext",  hl.dsp.exec_cmd(noctCall .. "media next"),     { locked = true })
hl.bind("XF86AudioPrev",  hl.dsp.exec_cmd(noctCall .. "media previous"), { locked = true })

-- Brightness
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd(noctCall .. "brightness-up"),   { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(noctCall .. "brightness-down"), { locked = true, repeating = true })

-------------------
---- UTILITIES ----
-------------------

-- Screen Capture
hl.bind(mainMod .. " + P",     hl.dsp.exec_cmd("hyprpicker -a -n"))
hl.bind("Print",               hl.dsp.exec_cmd("qs -c futist-bar ipc call shot region"))   -- Futist selector (Shot.qml)
hl.bind(mainMod .. " + Print", hl.dsp.exec_cmd(noctCall .. "screenshot-fullscreen"))

-- Theming and Wallpaper
hl.bind(mainMod .. " + SHIFT + W", hl.dsp.exec_cmd(noctCall .. "panel-toggle wallpaper"))

-- Clipboard
-- Futist launcher, clipboard mode (cliphist + futist-clipboard.service); Noctalia's panel until cliphist is installed
hl.bind(mainMod .. " + V", hl.dsp.exec_cmd("sh -c 'command -v cliphist >/dev/null && qs -c futist-bar ipc call launcher search \"/clip \" || noctalia msg panel-toggle clipboard'"))

-- Notifications
hl.bind(mainMod .. " + A", hl.dsp.exec_cmd("qs -c futist-bar ipc call control page notifications"))

-------------------------------
---- WORKSPACES & MONITORS ----
-------------------------------

-- Focus on monitors
hl.bind(mainMod .. " + " .. digitCode(1), hl.dsp.focus({ monitor = MONITOR1 }))
hl.bind(mainMod .. " + " .. digitCode(2), hl.dsp.focus({ monitor = MONITOR2 }))
hl.bind(mainMod .. " + " .. digitCode(3), hl.dsp.focus({ monitor = MONITOR3 }))

-- Focus on workspace number
-- Absolute
for i = 1, NUM_WPM do
    local key = i % 10
    hl.bind(mainMod .. " + ALT + " .. digitCode(key), hl.dsp.focus({ workspace = i }))
end
-- Relative
for i = 1, NUM_WPM do
    local key = i % 10
    hl.bind(mainMod .. " + CONTROL + " .. digitCode(key), hl.dsp.focus({ workspace = "m~" .. i }))
end

-- Move to adjacent workspaces and next empty on a given monitor
hl.bind(mainMod .. " + CONTROL + Right",       hl.dsp.focus({ workspace = "m+1" }))
hl.bind(mainMod .. " + CONTROL + Left",        hl.dsp.focus({ workspace = "m-1" }))
hl.bind(mainMod .. " + CONTROL + Down",        hl.dsp.focus({ workspace = "emptym" }))

-- Scroll through existing workspaces & monitors
hl.bind(mainMod .. " + mouse_down",           hl.dsp.focus({ workspace = "m-1" }))
hl.bind(mainMod .. " + mouse_up",             hl.dsp.focus({ workspace = "m+1" }))
hl.bind(mainMod .. " + CONTROL + mouse_up",   hl.dsp.focus({ workspace = "m-1" }))
hl.bind(mainMod .. " + CONTROL + mouse_down", hl.dsp.focus({ workspace = "m+1" }))

-- Special workspace (scratchpad)
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.window.move({ workspace = "special" }))
hl.bind(mainMod .. " + S",         hl.dsp.workspace.toggle_special())
