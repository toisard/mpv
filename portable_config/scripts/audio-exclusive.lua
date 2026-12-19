-- 音频输出共享/独占动态切换（运行时重载 WASAPI 输出）
--
-- 快捷键（input.conf）：
--   Alt+e script-message-to audio_exclusive audio-exclusive-toggle
--
-- 用法（input.conf 或命令控制台）：
--   script-message-to audio_exclusive audio-exclusive-toggle [yes|no|toggle]
--   script-message-to audio_exclusive audio-exclusive-exclusive
--   script-message-to audio_exclusive audio-exclusive-shared
--   script-message-to audio_exclusive audio-exclusive-status
--
-- 说明：独占模式仅 wasapi 等少数 AO 支持；切换时 mpv 会自动重载音频输出。

local mp = require "mp"
local msg = require "mp.msg"

-- OSD 消息显示时长（秒）；mp.osd_message 的第二个参数单位为秒
local OSD_SECONDS = 2

local function is_exclusive()
    local v = mp.get_property_native("audio-exclusive", nil)
    if type(v) == "boolean" then
        return v
    end
    local s = tostring(mp.get_property("audio-exclusive", "no")):lower()
    return s == "yes" or s == "true" or s == "1" or s == "on"
end

local function fmt_state(prefix)
    local excl = is_exclusive()
    local ao = mp.get_property("current-ao")
    local mode = excl and "独占" or "共享"
    local text
    if ao and ao ~= "" then
        text = string.format("音频输出：%s（%s）", mode, ao)
        if excl and ao ~= "wasapi" then
            text = text .. " · 当前 AO 不支持独占"
        end
    else
        text = string.format("音频输出：%s（下次输出生效）", mode)
    end
    if prefix then
        text = prefix .. " " .. text
    end
    return text
end

local function show_status(prefix)
    local text = fmt_state(prefix)
    mp.osd_message(text, OSD_SECONDS)
    msg.info(text)
end

local function set_mode(want, quiet)
    want = want and true or false
    if is_exclusive() == want then
        if not quiet then
            show_status()
        end
        return
    end
    local ok, err = pcall(function()
        mp.set_property("audio-exclusive", want and "yes" or "no")
    end)
    if not ok then
        local text = "切换音频独占失败：" .. tostring(err)
        mp.osd_message(text, 3)
        msg.error(text)
        return
    end
    -- AO 重载是异步的，稍后再读取 current-ao 显示结果
    mp.add_timeout(0.2, function()
        show_status()
    end)
end

local function parse_arg(arg, current)
    if arg == nil or arg == "" then
        return not current
    end
    local s = tostring(arg):lower()
    if s == "toggle" then
        return not current
    end
    if s == "yes" or s == "true" or s == "on" or s == "1" or s == "exclusive" then
        return true
    end
    if s == "no" or s == "false" or s == "off" or s == "0" or s == "shared" then
        return false
    end
    return not current
end

mp.register_script_message("audio-exclusive-toggle", function(arg)
    set_mode(parse_arg(arg, is_exclusive()))
end)
mp.register_script_message("audio-exclusive-exclusive", function()
    set_mode(true)
end)
mp.register_script_message("audio-exclusive-shared", function()
    set_mode(false)
end)
mp.register_script_message("audio-exclusive-status", function()
    show_status()
end)

-- 简短消息别名
mp.register_script_message("toggle", function(arg)
    set_mode(parse_arg(arg, is_exclusive()))
end)
mp.register_script_message("exclusive", function()
    set_mode(true)
end)
mp.register_script_message("shared", function()
    set_mode(false)
end)
mp.register_script_message("status", function()
    show_status()
end)

msg.info(string.format("loaded (audio-exclusive=%s, ao=%s)",
    is_exclusive() and "yes" or "no",
    tostring(mp.get_property("current-ao") or "none")))
