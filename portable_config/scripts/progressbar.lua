-- 播放进度条（底部全宽）
--
-- 功能：在播放器窗口底部显示一条与窗口等宽的进度条：
--   已播放部分为蓝色，未播放部分为白色；
--   只在播放器界面（OSC）自动隐藏后显示，界面显示时隐藏。
--
-- 配置：portable_config/script-opts/progressbar.conf
--   enabled=yes        总开关
--   height=4           进度条高度（像素，OSD 像素）
--   played_color=3A8DFF  已播放颜色（RRGGBB）
--   rest_color=FFFFFF    未播放颜色（RRGGBB）
--   hide_timeout=500   与 OSC 相同的隐藏延时（毫秒）：界面活动后多久算自动隐藏

local mp = require "mp"
local msg = require "mp.msg"
local mp_options = require "mp.options"
local assdraw = require "mp.assdraw"

local options = {
    enabled = "yes",
    height = 4,
    played_color = "3A8DFF",
    rest_color = "FFFFFF",
    hide_timeout = 500,
}
mp_options.read_options(options, "progressbar")

local function to_bool(v, default)
    if type(v) == "boolean" then
        return v
    end
    local s = tostring(v):lower()
    if s == "yes" or s == "true" or s == "on" or s == "1" then
        return true
    end
    if s == "no" or s == "false" or s == "off" or s == "0" then
        return false
    end
    return default
end

local enabled = to_bool(options.enabled, true)
local bar_height = math.max(1, math.floor(tonumber(options.height) or 4))
local hide_timeout_ms = math.max(0, math.floor(tonumber(options.hide_timeout) or 500))

local function parse_color(v, default)
    if type(v) ~= "string" then
        return default
    end
    local s = v:gsub("^#", "")
    if #s ~= 6 or not s:match("^%x%x%x%x%x%x$") then
        return default
    end
    return s:upper()
end

-- ASS 颜色为 &HBBGGRR&
local function bgr(color)
    local r, g, b = color:sub(1, 2), color:sub(3, 4), color:sub(5, 6)
    return b .. g .. r
end

local played_bgr = bgr(parse_color(options.played_color, "3A8DFF"))
local rest_bgr = bgr(parse_color(options.rest_color, "FFFFFF"))

local overlay = mp.create_osd_overlay("ass-events")

-- 记录最近一次“界面活动”时间（鼠标在窗口内移动）
local last_activity = -1e9
local last_mouse_x, last_mouse_y = nil, nil
local shown = false
local tick_timer = nil
local last_draw = ""

local function mark_activity()
    last_activity = mp.get_time()
end

-- 判断 OSC 是否已自动隐藏
local function osc_hidden()
    local vis = mp.get_property_native("user-data/osc/visibility")
    if vis == "always" then
        return false
    end
    if vis == "never" then
        return true
    end
    -- auto：按 OSC 的鼠标活动自动隐藏延时判断
    return (mp.get_time() - last_activity) * 1000.0 >= hide_timeout_ms
end

local function remove_overlay()
    if shown then
        overlay:remove()
        shown = false
        last_draw = ""
    end
end

local function update_overlay()
    if not enabled then
        remove_overlay()
        return
    end
    if mp.get_property_bool("idle-active") then
        remove_overlay()
        return
    end
    if not osc_hidden() then
        remove_overlay()
        return
    end
    local dims = mp.get_property_native("osd-dimensions")
    if type(dims) ~= "table" then
        remove_overlay()
        return
    end
    local w, h = dims.w, dims.h
    local par = dims.par
    if type(par) ~= "number" or par <= 0 then
        par = 1
    end
    if not w or w <= 0 or not h or h <= 0 then
        remove_overlay()
        return
    end
    local duration = mp.get_property_number("duration", 0) or 0
    if duration <= 0 then
        -- 无时长（直播流等）：不显示进度条
        remove_overlay()
        return
    end
    local pos = mp.get_property_number("percent-pos", -1)
    if pos == nil or pos < 0 then
        local tpos = mp.get_property_number("time-pos", 0) or 0
        pos = math.max(0, math.min(100, tpos / duration * 100.0))
    end
    if pos < 0 then pos = 0 end
    if pos > 100 then pos = 100 end

    local height = math.max(1, math.min(h, math.floor(bar_height * par + 0.5)))
    local y = h - height
    local played_w = math.floor(w * pos / 100.0 + 0.5)
    if played_w > w then played_w = w end
    if played_w < 0 then played_w = 0 end

    local ass = assdraw.ass_new()

    -- 已播放部分（蓝色）
    if played_w > 0 then
        ass:new_event()
        ass:append(string.format("{\\an7\\bord0\\shad0\\pos(0,%d)\\1c&H%s&\\1a&H00&}", y, played_bgr))
        ass:draw_start()
        ass:rect_cw(0, 0, played_w, height)
        ass:draw_stop()
    end
    -- 未播放部分（白色）
    if played_w < w then
        ass:new_event()
        ass:append(string.format("{\\an7\\bord0\\shad0\\pos(%d,%d)\\1c&H%s&\\1a&H00&}", played_w, y, rest_bgr))
        ass:draw_start()
        ass:rect_cw(0, 0, w - played_w, height)
        ass:draw_stop()
    end

    local data = ass.text
    if data == last_draw and shown then
        return
    end
    msg.verbose(string.format("progressbar: draw %dx%d pos=%.2f%% played=%dpx height=%d data=%s",
        w, h, pos, played_w, height, data:gsub("\n", " | ")))
    overlay.res_x = w
    overlay.res_y = h
    overlay.z = 5000
    overlay.data = data
    overlay.hidden = false
    local r = overlay:update()
    if r == nil or r == false then
        msg.warn("progressbar: overlay update failed")
    end
    shown = true
    last_draw = data
end

local function tick()
    if not enabled then
        remove_overlay()
        return
    end
    update_overlay()
end

local function on_mouse_pos(_, pos)
    if type(pos) ~= "table" then
        return
    end
    if not pos.hover then
        -- 鼠标离开窗口：OSC 会被立即隐藏，视为界面活动结束
        last_mouse_x, last_mouse_y = nil, nil
        mark_activity()
        return
    end
    if pos.x == nil or pos.y == nil then
        return
    end
    if last_mouse_x == pos.x and last_mouse_y == pos.y then
        return
    end
    last_mouse_x, last_mouse_y = pos.x, pos.y
    mark_activity()
end

-- 界面活动只依靠鼠标在窗口内移动（与 OSC 的 show/hide 触发一致）；
-- 点击/滚轮不另加键绑定，避免影响 input.conf 的原有绑定。

-- 只观察播放状态与时间，驱动进度条刷新
mp.observe_property("time-pos", "number", tick)
mp.observe_property("percent-pos", "number", tick)
mp.observe_property("pause", "bool", tick)
mp.observe_property("seeking", "bool", tick)
mp.observe_property("duration", "number", tick)
mp.observe_property("osd-dimensions", "native", tick)
mp.observe_property("idle-active", "bool", tick)
mp.observe_property("mouse-pos", "native", on_mouse_pos)
mp.observe_property("user-data/osc/visibility", "native", tick)

mp.register_event("file-loaded", function()
    mark_activity()
    if not tick_timer then
        tick_timer = mp.add_periodic_timer(0.25, tick)
    end
    tick()
end)

mp.register_event("end-file", remove_overlay)
mp.register_event("shutdown", remove_overlay)

mp.register_script_message("progressbar-activity", mark_activity)
mp.register_script_message("progressbar-toggle", function(arg)
    if arg == nil or arg == "" or arg == "toggle" then
        enabled = not enabled
    else
        enabled = to_bool(arg, enabled)
    end
    if enabled then
        tick()
    else
        remove_overlay()
    end
    mp.osd_message("progressbar: " .. (enabled and "enabled" or "disabled"), 1500)
end)

msg.info(string.format("progressbar loaded: enabled=%s height=%d hide_timeout=%d played=%s rest=%s",
    tostring(enabled), bar_height, hide_timeout_ms,
    parse_color(options.played_color, "3A8DFF"),
    parse_color(options.rest_color, "FFFFFF")))
