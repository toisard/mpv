local mp = require "mp"

local os_name = mp.get_property("platform")

local function divmod(a, b)
    return a / b, a % b
end

-- 复制当前时间到剪贴板
local function copyTime()
    local time_pos = mp.get_property_number("time-pos")
    local total_minutes, remainder = divmod(time_pos, 60)
    local hours, minutes = divmod(total_minutes, 60)
    local seconds = math.floor(remainder)
    local milliseconds = math.floor((remainder - seconds) * 1000)
    local time = string.format("%02d:%02d:%02d.%03d", hours, minutes, seconds, milliseconds)
    mp.commandv("run", "powershell", "set-clipboard", table.concat({'"', time, '"'}))
    mp.osd_message(string.format("当前时间已复制到剪贴板: %s", time))
end

-- 复制当前视频时长到剪贴板
local function copyDuration()
    local duration = string.format("%s", mp.get_property_osd("duration"))
    mp.commandv("run", "powershell", "set-clipboard", table.concat({'"', duration, '"'}))
    mp.osd_message(string.format("当前视频时长已复制到剪贴板: %s", duration))
end

-- 复制当前文件名到剪贴板
local function copyFilename()
    local filename = string.format("%s", mp.get_property_osd("filename"))
    local extension = string.match(filename, "%.(%w+)$")
    if not extension then
        filename = mp.get_property_osd("path")
    end
    mp.commandv("run", "powershell", "set-clipboard", table.concat({'"', filename, '"'}))
    mp.osd_message(string.format("当前文件名已复制到剪贴板: %s", filename))
end

-- 复制当前文件的完整路径到剪贴板
local function copyFullPath()
    local full_path = mp.get_property_osd("path")
    mp.commandv("run", "powershell", "set-clipboard", table.concat({'"', full_path, '"'}))
    mp.osd_message(string.format("当前文件的完整路径已复制到剪贴板: %s", full_path))
end

-- 复制当前显示的字幕到剪贴板
local function copySubtitle()
    local subtitle = string.format("%s", mp.get_property_osd("sub-text"))
    if subtitle == "" then
        mp.osd_message("当前没有显示的字幕")
        return
    end
    mp.commandv("run", "powershell", "set-clipboard", table.concat({'"', subtitle, '"'}))
    mp.osd_message(string.format("当前字幕已复制到剪贴板: %s", subtitle))
end

-- 非Windows系统不支持
if not os_name or os_name ~= "windows" then
    mp.msg.error("非Windows系统不支持该功能")
    return
end

mp.add_key_binding("Ctrl+t", "copyTime", copyTime)
mp.add_key_binding("Ctrl+d", "copyDuration", copyDuration)
mp.add_key_binding("Ctrl+f", "copyFilename", copyFilename)
mp.add_key_binding("Ctrl+p", "copyFullPath", copyFullPath)
mp.add_key_binding("Ctrl+s", "copySubtitle", copySubtitle)

mp.register_script_message("copyTime", copyTime)
mp.register_script_message("copyDuration", copyDuration)
mp.register_script_message("copyFilename", copyFilename)
mp.register_script_message("copyFullPath", copyFullPath)
mp.register_script_message("copySubtitle", copySubtitle)
