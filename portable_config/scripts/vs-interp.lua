-- VapourSynth 插帧控制器
-- 由 input.conf 通过 script-message-to vs_interp 调用

local mp = require "mp"
local msg = require "mp.msg"

local PRESETS = {
    lq = { file = "~~/vs/60fps-mvtools-lq.vpy", label = "MVTools LQ", opts = "buffered-frames=8" },
    mq = { file = "~~/vs/60fps-mvtools-mq.vpy", label = "MVTools MQ", opts = "buffered-frames=8" },
    hq = { file = "~~/vs/60fps-mvtools-hq.vpy", label = "MVTools HQ", opts = "buffered-frames=8" },
    svp = { file = "~~/vs/60fps-svpflow-mq.vpy", label = "SVPFlow MQ", opts = "buffered-frames=8" },
}

local active = nil
local saved_interpolation = nil
local check_timer = nil

-- OSD 提示时长（毫秒）：普通提示尽量短，出错信息稍长便于看清
local OSD_MS = 1000
local OSD_ERR_MS = 2000

local function has_video()
    local vid = mp.get_property("vid")
    return vid ~= nil and vid ~= "no"
end

local function vf_contains_vs()
    local vf = mp.get_property("vf") or ""
    return vf:find("vapoursynth", 1, true) ~= nil
end

local function remove_vs()
    if not vf_contains_vs() then
        return
    end
    mp.commandv("vf", "remove", "@vs")
    if vf_contains_vs() then
        mp.commandv("vf", "remove", "vapoursynth")
    end
end

local function restore_interpolation()
    if saved_interpolation ~= nil then
        mp.set_property("interpolation", saved_interpolation)
        saved_interpolation = nil
    end
end

local function disable(silent)
    remove_vs()
    active = nil
    restore_interpolation()
    if not silent then
        mp.osd_message("VS 插帧已关闭", OSD_MS)
    end
end

local function schedule_check()
    if check_timer then
        mp.cancel_timer(check_timer)
    end
    check_timer = mp.add_timeout(0.8, function()
        check_timer = nil
        if active and not vf_contains_vs() then
            active = nil
            restore_interpolation()
            msg.error("VS 插帧滤镜没有成功挂载")
            mp.osd_message(
                "VS 插帧加载失败：请确认已运行 installer/install-vapoursynth.ps1，并查看 mpv 日志",
                OSD_ERR_MS
            )
        end
    end)
end

local function apply(key)
    local preset = PRESETS[key]
    if not preset then
        return
    end

    if not has_video() then
        mp.osd_message("当前文件没有视频轨，无法开启 VS 插帧", OSD_MS)
        return
    end

    remove_vs()

    if saved_interpolation == nil then
        saved_interpolation = mp.get_property("interpolation")
        mp.set_property("interpolation", "no")
    end

    mp.commandv(
        "vf",
        "add",
        string.format(
            '@vs:vapoursynth="%s":%s',
            preset.file,
            preset.opts or "buffered-frames=8"
        )
    )
    active = key

    msg.info("启用 VS 插帧：" .. preset.label)
    mp.osd_message(
        string.format("VS 插帧：%s → %d fps", preset.label, 60),
        OSD_MS
    )
    schedule_check()
end

local function status()
    if active and vf_contains_vs() then
        mp.osd_message("VS 插帧：已启用（" .. PRESETS[active].label .. "）", OSD_MS)
    elseif vf_contains_vs() then
        mp.osd_message("VS 插帧：已启用（外部滤镜）", OSD_MS)
    else
        mp.osd_message("VS 插帧：已关闭", OSD_MS)
    end
end

mp.register_script_message("lq", function()
    apply("lq")
end)

mp.register_script_message("mq", function()
    apply("mq")
end)

mp.register_script_message("hq", function()
    apply("hq")
end)

mp.register_script_message("svp", function()
    apply("svp")
end)

mp.register_script_message("off", function()
    disable(false)
end)

mp.register_script_message("toggle", function()
    if active or vf_contains_vs() then
        disable(false)
    else
        apply("mq")
    end
end)

mp.register_script_message("status", status)

mp.register_event("file-loaded", function()
    mp.add_timeout(0.3, function()
        if not has_video() then
            if active or vf_contains_vs() then
                disable(true)
                mp.osd_message("当前文件没有视频轨，已关闭 VS 插帧", OSD_MS)
            end
        elseif active and not vf_contains_vs() then
            apply(active)
        end
    end)
end)
