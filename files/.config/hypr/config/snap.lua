-- Drag-to-edge snapping for floating windows (like Windows / GNOME)
--
-- Drop a window with the cursor on:
--   the left / right edge   left / right half
--   a corner                that quarter
--   the top edge            fill the screen (keeps the gaps and the bar; not fullscreen)
-- Drag a snapped window off the edge and it gets its old size back.
-- Works with SUPER + drag and with dragging by the title bar. SUPER + drag on a tiled window
-- floats it first (see lift()), so every drag is a free move that only snaps at the edges.
--
-- Hyprland has no "drag finished" event, so this watches the left mouse button: on press it
-- remembers where the floating windows are, on release it checks whether the active window
-- was moved and where the cursor ended up. Both binds let the click through to apps.
-- No preview while dragging: Hyprland's Lua cannot draw one.

local EDGE   = 4   -- px from the screen edge that counts as "on the edge"
local CORNER = 150 -- px from a corner that counts as "in the corner"
local CLICK  = 20  -- cursor travel below this is a click, not a drag

local pressed = nil -- { cursor = {x, y}, at = { [address] = {x, y, w, h} } }
local restore = {}  -- [address] = {w, h}: size before the window was snapped

-- Usable area of a monitor in global coordinates: minus the bar, the outer gaps and the border
local function work_area(m)
    local res  = m.reserved
    local gout = hl.get_config("general:gaps_out")
    local b    = hl.get_config("general:border_size")
    local x    = m.x + res.left + gout.left + b
    local y    = m.y + res.top + gout.top + b
    return {
        x = x,
        y = y,
        w = m.width - res.left - res.right - gout.left - gout.right - 2 * b,
        h = m.height - res.top - res.bottom - gout.top - gout.bottom - 2 * b,
    }
end

-- Rectangle for a named zone on monitor m
local function zone_rect(m, zone)
    local a    = work_area(m)
    local gin  = hl.get_config("general:gaps_in")
    local b    = hl.get_config("general:border_size")
    local midx = gin.left + gin.right + 2 * b -- space between two windows side by side
    local midy = gin.top + gin.bottom + 2 * b
    local lw   = math.floor((a.w - midx) / 2)
    local th   = math.floor((a.h - midy) / 2)
    local cols = {
        left  = { x = a.x,             w = lw },
        right = { x = a.x + lw + midx, w = a.w - lw - midx },
        full  = { x = a.x,             w = a.w },
    }
    local rows = {
        top    = { y = a.y,             h = th },
        bottom = { y = a.y + th + midy, h = a.h - th - midy },
        full   = { y = a.y,             h = a.h },
    }
    local layout = {
        left         = { "left",  "full" },
        right        = { "right", "full" },
        maximize     = { "full",  "full" },
        top_left     = { "left",  "top" },
        top_right    = { "right", "top" },
        bottom_left  = { "left",  "bottom" },
        bottom_right = { "right", "bottom" },
    }
    local l = layout[zone]
    if l == nil then return nil end
    local c, r = cols[l[1]], rows[l[2]]
    return { x = c.x, y = r.y, w = c.w, h = r.h }
end

-- Which zone the cursor is in, or nil
local function zone_at(m, c)
    local left   = c.x <= m.x + EDGE
    local right  = c.x >= m.x + m.width - 1 - EDGE
    local top    = c.y <= m.y + EDGE
    local bottom = c.y >= m.y + m.height - 1 - EDGE
    local nearL  = c.x <= m.x + CORNER
    local nearR  = c.x >= m.x + m.width - CORNER
    local nearT  = c.y <= m.y + CORNER
    local nearB  = c.y >= m.y + m.height - CORNER

    if (left and nearT) or (top and nearL) then return "top_left" end
    if (right and nearT) or (top and nearR) then return "top_right" end
    if (left and nearB) or (bottom and nearL) then return "bottom_left" end
    if (right and nearB) or (bottom and nearR) then return "bottom_right" end
    if left then return "left" end
    if right then return "right" end
    if top then return "maximize" end
    return nil
end

local function place(address, x, y, w, h)
    local sel = "address:" .. address
    hl.dispatch(hl.dsp.window.resize({ x = w, y = h, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = x, y = y, window = sel }))
end

-- Snap a window to a zone; remembers its size so dragging it away restores it
local function snap(w, m, zone)
    local r = zone_rect(m, zone)
    if r == nil then return end
    if restore[w.address] == nil then
        restore[w.address] = { w = w.size.x, h = w.size.y }
    end
    place(w.address, r.x, r.y, r.w, r.h)
end

local function on_press()
    local c = hl.get_cursor_pos()
    if c == nil then return end
    local at = {}
    for _, w in ipairs(hl.get_windows({ floating = true })) do
        at[w.address] = { x = w.at.x, y = w.at.y, w = w.size.x, h = w.size.y }
    end
    pressed = { cursor = { x = c.x, y = c.y }, at = at }
end

local function on_release()
    local p = pressed
    pressed = nil
    if p == nil then return end

    local c = hl.get_cursor_pos()
    if c == nil then return end
    if math.abs(c.x - p.cursor.x) + math.abs(c.y - p.cursor.y) < CLICK then return end

    local w = hl.get_active_window()
    if w == nil or not w.floating or w.fullscreen ~= 0 then return end

    -- Only a move counts: same size, new position (a resize changes the size)
    local before = p.at[w.address]
    if before == nil or before.w ~= w.size.x or before.h ~= w.size.y then return end
    if before.x == w.at.x and before.y == w.at.y then return end

    local m = hl.get_monitor_at(c.x, c.y)
    if m == nil then return end

    local zone = zone_at(m, c)
    if zone ~= nil then
        snap(w, m, zone)
    elseif restore[w.address] ~= nil then
        -- Dragged off an edge: old size back, centred under the cursor
        local r = restore[w.address]
        restore[w.address] = nil
        place(w.address, math.floor(c.x - r.w / 2), w.at.y, r.w, r.h)
    end
end

-- SUPER + drag on a tiled window: lift it out of the tiling first, so it floats under the cursor
-- instead of Hyprland shuffling it between tiles. It then only snaps if dropped on a screen edge.
local LIFT = 0.6 -- a lifted window is at most this share of the work area

local function lift_window()
    local c = hl.get_cursor_pos()
    local ws = hl.get_active_workspace()
    if c == nil or ws == nil then return end
    local tiled = nil
    for _, w in ipairs(hl.get_workspace_windows(ws.id)) do
        local inside = c.x >= w.at.x and c.x < w.at.x + w.size.x and c.y >= w.at.y and c.y < w.at.y + w.size.y
        if inside and w.mapped and not w.hidden then
            if w.floating or w.fullscreen ~= 0 then return end -- already floating (on top) or fullscreen
            tiled = w
        end
    end
    if tiled == nil then return end
    local a  = work_area(tiled.monitor)
    local nw = math.min(tiled.size.x, math.floor(a.w * LIFT))
    local nh = math.min(tiled.size.y, math.floor(a.h * LIFT))
    -- keep the grab point under the cursor (same relative spot in the smaller window)
    local fx = (c.x - tiled.at.x) / tiled.size.x
    local fy = (c.y - tiled.at.y) / tiled.size.y
    hl.dispatch(hl.dsp.window.float({ action = "enable", window = "address:" .. tiled.address }))
    place(tiled.address, math.floor(c.x - fx * nw), math.floor(c.y - fy * nh), nw, nh)
end

-- The drag bind consumes the click, so record the press here too (snapping on release needs it)
local function lift()
    lift_window()
    on_press()
end

-- Re-bind SUPER + LMB so the lift runs before Hyprland starts the drag (binds fire in order)
local mod = mainMod or "SUPER"
hl.unbind(mod .. " + mouse:272")
hl.bind(mod .. " + mouse:272", lift, { non_consuming = true })
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag())

hl.bind("mouse:272", on_press,   { non_consuming = true, ignore_mods = true })
hl.bind("mouse:272", on_release, { non_consuming = true, ignore_mods = true, release = true })

hl.on("window.close", function(w)
    if w ~= nil and w.address ~= nil then restore[w.address] = nil end
end)

-- For scripts and testing: hyprctl eval 'SNAP.active("left")'
SNAP = {
    zone_rect = zone_rect,
    zone_at   = zone_at,
    lift      = lift,
    active    = function(zone)
        local w = hl.get_active_window()
        if w ~= nil and w.floating then snap(w, w.monitor, zone) end
    end,
}
