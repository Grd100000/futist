-- New windows float when the window you were in floats
--
-- Hyprland always draws floating windows above tiled ones, so a new tiled window would open
-- hidden behind them. If the window you were focused on (on the same workspace) is floating,
-- the new window floats too, centred and on top. From a tiled window, new windows tile as usual.
-- Dialogs and apps with their own float rules are untouched (they already float).

local SIZE_W, SIZE_H = 0.55, 0.62 -- share of the monitor for a window floated this way

-- The window that had focus before `new` opened: the lowest focus-history id other than `new`
local function previous_focus(new)
    local ref = nil
    for _, o in ipairs(hl.get_windows()) do
        if o.address ~= new.address and o.mapped and not o.hidden and o.focus_history_id ~= nil
            and o.focus_history_id >= 0
            and (ref == nil or o.focus_history_id < ref.focus_history_id) then
            ref = o
        end
    end
    return ref
end

hl.on("window.open", function(w)
    if w == nil or w.floating or (w.fullscreen or 0) ~= 0 or w.workspace == nil then return end
    local ref = previous_focus(w)
    if ref == nil or not ref.floating or ref.workspace == nil then return end
    if ref.workspace.id ~= w.workspace.id then return end -- e.g. games sent to their own workspace

    local sel = "address:" .. w.address
    hl.dispatch(hl.dsp.window.float({ action = "enable", window = sel }))
    local m = w.monitor
    if m ~= nil then
        hl.dispatch(hl.dsp.window.resize({
            x = math.floor(m.width * SIZE_W), y = math.floor(m.height * SIZE_H), window = sel,
        }))
    end
    hl.dispatch(hl.dsp.window.center({ window = sel }))
end)
