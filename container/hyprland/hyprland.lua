-- Hyprland's config in the hyprland image (d_target=hyprland): /etc/vnc-hyprland/hyprland.lua,
-- used unless the home has ~/.config/hypr/hyprland.lua (Hyprland 0.57 reads Lua only;
-- its full example is /usr/share/hypr/hyprland.lua). Tuned for VNC: no animations, blur
-- or shadows (every changed pixel goes over the network), a plain background.

-- The one output: Hyprland's window in the headless labwc, $VNC_RESOLUTION in size
hl.monitor({ output = "", mode = "preferred", position = "0x0", scale = 1 })

hl.config({
    general = { gaps_in = 3, gaps_out = 6, border_size = 2, layout = "dwindle" },
    decoration = { rounding = 6, blur = { enabled = false }, shadow = { enabled = false } },
    animations = { enabled = false },
    misc = {
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        force_default_wallpaper = 0,
        background_color = "rgb(2e3440)",
        -- started directly (the session ends when Hyprland does), not by start-hyprland
        disable_watchdog_warning = true,
    },
    -- The pointer: software cursors (1). Nested in labwc, Hyprland's default (2, auto)
    -- picks a "hardware" cursor that labwc draws: moving it doesn't redraw Hyprland's
    -- output, so wayvnc sends no update and the pointer (drawn into the frames by
    -- wayvnc -r) is missing or jumps when something else repaints. And as it's the
    -- only pointer, don't hide it on key presses.
    cursor = { no_hardware_cursors = 1, hide_on_key_press = false },
    ecosystem = { no_update_news = true, no_donation_nag = true },
    input = { kb_layout = "us", follow_mouse = 1 },
})

local mod = "SUPER"
hl.bind(mod .. " + Return", hl.dsp.exec_cmd("foot"))
hl.bind(mod .. " + Q", hl.dsp.exec_cmd("foot"))
hl.bind(mod .. " + B", hl.dsp.exec_cmd("chromium"))
hl.bind(mod .. " + R", hl.dsp.exec_cmd("fuzzel"))
hl.bind(mod .. " + C", hl.dsp.window.close())
hl.bind(mod .. " + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mod .. " + F", hl.dsp.window.fullscreen())
-- Exit: ends the session, which stops the container
hl.bind(mod .. " + M", hl.dsp.exit())
hl.bind(mod .. " + SHIFT + E", hl.dsp.exit())
for _, d in ipairs({ "left", "right", "up", "down" }) do
    hl.bind(mod .. " + " .. d, hl.dsp.focus({ direction = d }))
end
for i = 1, 10 do
    local key = i % 10
    hl.bind(mod .. " + " .. key, hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i }))
end
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- A terminal, so a new session isn't an empty screen
hl.on("hyprland.start", function()
    hl.exec_cmd("foot")
end)
