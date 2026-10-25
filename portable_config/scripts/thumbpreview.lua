-- thumbpreview.lua
--
-- 在进度条上悬停时显示视频缩略图预览。
--
-- 版本: 1.5.1（脚本内 VERSION；启动时与 CACHE_VERSION 一起写入日志，
--        可用 script-message thumbpreview-version 查询）
--
-- 工作流程:
--   1. 一次 ffmpeg 调用按固定间隔抽帧，缩放到固定尺寸（`thumb_size` 英寸，按
--      96 DPI 换算像素、高度 16:9；默认 2.5 in = 240×135），视频按比例缩进并
--      居中补边，拼成若干张 sprite sheet，直接输出 BGRA 原始像素页
--      （overlay-add 可直接读取，无需 PNG 中转）；
--      同时生成 WebVTT，记录 “时间区间 -> 图片 + #xywh=裁剪坐标”；
--      抽帧期间 ffmpeg -progress 写进度文件，脚本轮询后显示 OSD 百分比。
--   2. 悬停时按 VTT 裁出对应图块显示（误差 ≤ interval，无需额外解码）。
--   3. 监听 mouse-pos / OSC 悬停信息，把鼠标位置换算成时间点。
--   4. 用 overlay-add 按 offset/stride 裁出图块显示。
--
-- 结果缓存在 ~~/cache/thumbpreview/<key>/，同文件同参数只生成一次。
--
-- script-message:
--   thumbpreview-reload            清空当前文件缓存并重新生成
--   thumbpreview-toggle            开/关预览
--   thumbpreview-interval <秒>     临时改抽帧间隔（无需重启）
--   thumbpreview-preview <秒>      在指定秒数处显示一次预览
--   thumbpreview-hide              隐藏预览
--   thumbpreview-version           显示插件与缓存版本

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local opt = require "mp.options"

local VERSION = "1.5.1"     -- 插件版本（改动行为时递增）

local o = {
    enabled = true,           -- 是否启用
    interval = 1,              -- 缩略图间隔（秒）
    thumb_size = 2.5,          -- 缩略图宽度（英寸）；按 96 DPI 换算像素，高度按 16:9 自动计算
    cols = 10,                 -- 每张大图一行放几张
    rows = 4,                  -- 每张大图放几行
    max_height_ratio = 0.30,   -- 预览图高度最多占窗口高度的比例
    margin = 8,                -- 预览图与进度条的间距
    generate_on_load = true,   -- 载入文件后立即在后台生成
    cache_dir = "",            -- 缓存目录；留空 = ~~/cache/thumbpreview（不存在则用系统临时目录）
    ffmpeg = "",               -- ffmpeg 路径；留空 = 自动查找
    fallback = "auto",         -- 没有 OSC 悬停信息时是否用鼠标坐标估算：auto / always / never
    fallback_band = 90,        -- 估算模式下，窗口底部多少像素算作进度条区域
    show_time = false,         -- 在预览图上方额外显示时间
    show_status = true,        -- 生成时显示 OSD 提示
    overlay_id = 63,           -- overlay-add 使用的 id (0..63)
    debug = false,              -- 默认输出调试日志
}
opt.read_options(o, "thumbpreview")

local CACHE_VERSION = 6     -- 缓存格式版本，改动生成逻辑时请 +1
local ASS_OVERLAY_Z = 1100  -- 时间标签的 OSD 层级（OSC 是 1000）

-- 参数校验 ---------------------------------------------------------------

o.interval = math.max(0.25, tonumber(o.interval) or 1)

-- 缩略图尺寸：填宽度（英寸），按 96 DPI 换算为像素，高度按 16:9 自动计算。
-- 例：2.5 → 240×135；3.0 → 288×162。
local PX_PER_INCH = 96
local THUMB_W, THUMB_H = 240, 135
local thumb_in = tonumber(o.thumb_size)
if thumb_in and thumb_in > 0 then
    THUMB_W = math.floor(thumb_in * PX_PER_INCH + 0.5)
else
    msg.warn("thumb_size 需填写英寸（如 2.5），当前值 %q 已忽略，使用默认 2.5",
        tostring(o.thumb_size))
end
-- 先限幅宽度，再用最终宽度算高度，保证任何输入下都是 16:9
THUMB_W = math.max(64, math.min(1920, THUMB_W))
THUMB_H = math.max(2, math.min(1920, math.floor(THUMB_W * 9 / 16 + 0.5)))
o.cols = math.max(1, math.min(50, math.floor(tonumber(o.cols) or 10)))
o.rows = math.max(1, math.min(50, math.floor(tonumber(o.rows) or 4)))
o.overlay_id = math.max(0, math.min(63, math.floor(tonumber(o.overlay_id) or 63)))
if o.fallback ~= "always" and o.fallback ~= "never" then o.fallback = "auto" end

-- 小工具 -----------------------------------------------------------------

local function dbg(fmt, ...)
    if o.debug then msg.warn(string.format(fmt, ...)) end
end

dbg("thumbpreview %s 已加载（CACHE_VERSION=%d）", VERSION, CACHE_VERSION)

local function error_osd(text, duration)
    mp.osd_message(text, duration or 4)
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function round(v)
    return math.floor(v + 0.5)
end

local function expand(p)
    return mp.command_native({"expand-path", p})
end

local function join(...)
    local r = nil
    for i = 1, select("#", ...) do
        local p = select(i, ...)
        if p ~= nil and p ~= "" then
            r = r == nil and p or utils.join_path(r, p)
        end
    end
    return r
end

local IS_WINDOWS = package.config:sub(1, 1) == "\\"

-- 用 mpv 自己的 subprocess 执行外部命令。
-- 不能用 os.execute：mpv 是 GUI 程序（无控制台），os.execute 每调一次
-- 都会弹出一个 cmd 窗口再消失（生成缩略图时会闪好几次）。
-- mpv 的 subprocess 在 Windows 下是 CREATE_NO_WINDOW 启动的，不会闪窗。
local function run_hidden(args)
    local r = mp.command_native({
        _name = "subprocess",
        args = args,
        capture_stdout = true,
        capture_stderr = true,
        capture_size = 4096,
        playback_only = false,
    })
    if not r then
        dbg("外部命令启动失败: %s", table.concat(args, " "))
        return false
    end
    if r.status ~= 0 then
        dbg("外部命令返回 %s: %s err=[%s]", tostring(r.status),
            table.concat(args, " "), (tostring(r.stderr or ""):gsub("%s+$", "")))
        return false
    end
    return true
end

local function mkdir_p(path)
    local info = utils.file_info(path)
    if info and info.is_dir then return true end
    if IS_WINDOWS then
        -- cmd 的 mkdir 会自己创建中间的目录
        -- 注意 gsub 返回两个值，必须括号包起来，否则会被当成多余参数
        run_hidden({"cmd", "/c", "mkdir", (path:gsub("/", "\\"))})
    else
        run_hidden({"mkdir", "-p", path})
    end
    info = utils.file_info(path)
    return info ~= nil and info.is_dir == true
end

local function read_file(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

-- 先写临时文件再改名，避免中断后留下半截 VTT/meta
local function write_file_atomic(path, data)
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return false end
    local ok = f:write(data)
    f:close()
    if not ok then os.remove(tmp); return false end
    os.remove(path)
    local renamed = os.rename(tmp, path)
    if not renamed then os.remove(tmp) end
    return renamed and true or false
end

local function hash32(s)
    local h = 5381
    for i = 1, #s do
        h = (h * 33 + s:byte(i)) % 4294967296
    end
    return h
end

local function sanitize(s)
    s = s:gsub("%.[%w]+$", "")
    s = s:gsub("[^%w%-_]+", "_"):gsub("_+", "_")
    s = s:gsub("^_+", ""):gsub("_+$", "")
    s = s:sub(1, 40)
    if s == "" then s = "video" end
    return s
end

local function fmt_ts(t)
    if not t or t < 0 then t = 0 end
    local ms = math.floor(t * 1000 + 0.5)
    local h = math.floor(ms / 3600000)
    local m = math.floor(ms / 60000) % 60
    local s = math.floor(ms / 1000) % 60
    local r = ms % 1000
    return string.format("%02d:%02d:%02d.%03d", h, m, s, r)
end

local function fmt_num(x)
    -- 保证小数点是 "."，不受 locale 影响
    return (string.format("%.3f", x):gsub(",", "."))
end

-- 状态 -------------------------------------------------------------------

local S = {
    session = nil,   -- { path, dir, key, duration, tw, th, interval }
    meta = nil,      -- { sheet_width, thumb_width, thumb_height, cols, rows, ... }
    cues = nil,      -- VTT 解析结果
    ready = false,
    hover = nil,     -- { time = 秒, anchor = 预览图底边 y }
    showing = false,
    sig = nil,       -- 上一次 overlay 的签名，避免重复 overlay-add
    label_shown = false,
    scale_ok = true, -- 当前 mpv 的 overlay-add 是否支持 dw/dh
    last_cue = nil,  -- 上一次打印调试日志的 cue，避免鼠标移动时刷屏
}

local gen = {
    token = 0,
    proc = nil,
    ffmpeg = nil,
}

local ass_overlay = mp.create_osd_overlay("ass-events")

-- 前置声明（update_hover 会用到）
local ensure_generated, generate

-- VTT --------------------------------------------------------------------

local function ts_to_sec(s)
    if not s then return nil end
    local parts = {}
    for p in s:gmatch("[^:]+") do parts[#parts + 1] = p end
    if #parts == 0 then return nil end
    local last = tonumber(parts[#parts])
    if not last then return nil end
    local min = tonumber(parts[#parts - 1]) or 0
    local hour = tonumber(parts[#parts - 2]) or 0
    return hour * 3600 + min * 60 + last
end

-- 解析 WebVTT: 时间区间 -> 图片 URL + #xywh=x,y,z,w,h
local function parse_vtt(text)
    local cues = {}
    -- 直接按“时间行 + 下一行内容”匹配，保留行结构（空行不参与）
    for a, b, payload in text:gmatch(
            "([%d:%.]+)%s*%-%->%s*([%d:%.]+)[^\r\n]*\r?\n%s*([^\r\n]+)") do
        local start_t = ts_to_sec(a)
        local end_t = ts_to_sec(b)
        payload = payload:gsub("^%s+", ""):gsub("%s+$", "")

        local file, x, y, w, h =
            payload:match("^(.-)#xywh=(%d+),(%d+),(%d+),(%d+)$")
        if start_t and file then
            cues[#cues + 1] = {
                start = start_t,
                ["end"] = end_t or start_t,
                page = file:gsub("%.[%w]+$", ""),
                x = tonumber(x), y = tonumber(y),
                w = tonumber(w), h = tonumber(h),
            }
        end
    end

    table.sort(cues, function(p, q) return p.start < q.start end)
    return cues
end

local function cue_for_time(t)
    local cues = S.cues
    if not cues or #cues == 0 then return nil end
    local lo, hi = 1, #cues
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if cues[mid].start <= t then lo = mid else hi = mid - 1 end
    end
    if cues[lo].start > t then return cues[1] end
    return cues[lo]
end

-- 显示 / 隐藏 -------------------------------------------------------------

local function remove_label()
    if S.label_shown then
        ass_overlay:remove()
        S.label_shown = false
    end
end

local function hide_preview()
    if S.showing then
        mp.command_native({"overlay-remove", tostring(o.overlay_id)})
        S.showing = false
        S.sig = nil
    end
    remove_label()
end

local function update_label(dim, px, py, dw, dh, time)
    if not o.show_time then
        remove_label()
        return
    end

    local text = mp.format_time(time)
    local escaped = mp.command_native({"escape-ass", text}) or text
    local fs = clamp(math.floor(dh * 0.16), 12, 32)

    local lx = px + dw / 2
    local ly = py - 4
    local an = 2 -- 底边居中，文字在预览图上方
    if ly < fs + 4 then
        -- 上方放不下就放到图片下方
        ly = py + dh + 4
        an = 8
    end

    ass_overlay.data = string.format("{\\an%d\\pos(%.1f,%.1f)\\fs%d\\bord2\\shad0}%s",
        an, lx, ly, fs, escaped)
    ass_overlay.res_x = dim.w
    ass_overlay.res_y = dim.h
    ass_overlay.z = ASS_OVERLAY_Z
    ass_overlay:update()
    S.label_shown = true
end

local function preview_anchor_from_dim(dim)
    return math.max(0, dim.h - math.max(1, o.fallback_band))
end

local function render_preview()
    local hov = S.hover
    if not hov or not S.ready or not o.enabled then return end

    local dim = mp.get_property_native("osd-dimensions")
    if not dim or not dim.w or dim.w <= 0 or not dim.h or dim.h <= 0 then
        hide_preview()
        return
    end

    local cue = cue_for_time(hov.time)
    if not cue then hide_preview(); return end

    local meta = S.meta
    if not meta or not meta.sheet_width then hide_preview(); return end

    -- 按窗口大小限制预览尺寸（只缩小，不放大）
    local scale = 1
    local max_h = math.max(1, math.floor(dim.h * o.max_height_ratio))
    if meta.thumb_height > max_h then
        scale = max_h / meta.thumb_height
    end
    local max_w = math.max(1, math.floor(dim.w * 0.8))
    if meta.thumb_width * scale > max_w then
        scale = max_w / meta.thumb_width
    end
    local dw = math.max(1, round(meta.thumb_width * scale))
    local dh = math.max(1, round(meta.thumb_height * scale))

    -- 水平跟随鼠标，垂直贴在进度条上方
    local mouse = mp.get_property_native("mouse-pos")
    local mx = mouse and mouse.x or (dim.w / 2)
    local px = clamp(round(mx - dw / 2), 2, math.max(2, dim.w - dw - 2))
    local py = clamp(round(hov.anchor - dh - o.margin), 2, math.max(2, dim.h - dh - 2))

    local sheet_w = meta.sheet_width
    local src = cue.page
    local raw = join(S.session.dir, cue.page .. ".bgra")
    local offset = (cue.y * sheet_w + cue.x) * 4
    local w, h = cue.w, cue.h
    local stride = sheet_w * 4

    local sig = table.concat({src, offset, px, py, dw, dh}, ":")
    if S.last_cue ~= cue then
        S.last_cue = cue
        dbg("预览: t=%ss 页=%s 图块=%d,%d offset=%d 显示=%dx%d",
            fmt_num(hov.time), cue.page, cue.x, cue.y, offset, dw, dh)
    end
    if sig == S.sig and S.showing then
        update_label(dim, px, py, dw, dh, hov.time)
        return
    end

    local cmd = {
        _name = "overlay-add",
        id = o.overlay_id,
        x = px, y = py,
        file = raw,
        offset = offset,
        fmt = "bgra",
        w = w, h = h,
        stride = stride,
    }
    if S.scale_ok then
        cmd.dw, cmd.dh = dw, dh
    end

    local _, err = mp.command_native(cmd)
    if err then
        -- 个别 mpv 版本不支持 dw/dh，退回 1:1 显示
        if cmd.dw and S.scale_ok then
            msg.warn("overlay-add(dw/dh) 失败，改用原始尺寸: " .. tostring(err))
            S.scale_ok = false
            cmd.dw, cmd.dh = nil, nil
            _, err = mp.command_native(cmd)
        end
        if err then
            msg.error("overlay-add 失败: " .. tostring(err))
            hide_preview()
            return
        end
    end

    S.showing = true
    S.sig = sig
    update_label(dim, px, py, dw, dh, hov.time)
end

-- 悬停 -------------------------------------------------------------------

local function osc_hover_enabled()
    -- 内置 OSC 会提供 user-data/osc/* 悬停数据；
    -- 如果它存在，就不要再拿鼠标坐标去猜，否则整条底边都会触发。
    return mp.get_property_bool("options/osc", false)
end

local function fallback_hover()
    if o.fallback == "never" then return nil end
    if o.fallback == "auto" and osc_hover_enabled() then return nil end

    local mouse = mp.get_property_native("mouse-pos")
    if not mouse or not mouse.hover then return nil end
    local dim = mp.get_property_native("osd-dimensions")
    if not dim or not dim.w or dim.w <= 0 or not dim.h or dim.h <= 0 then return nil end

    local anchor = preview_anchor_from_dim(dim)
    if mouse.y < anchor then return nil end

    local duration = S.session and S.session.duration or 0
    if duration <= 0 then return nil end

    local x0 = dim.ml or 0
    local x1 = dim.w - (dim.mr or 0)
    if x1 <= x0 then return nil end

    local frac = clamp((mouse.x - x0) / (x1 - x0), 0, 1)
    return { time = frac * duration, anchor = anchor }
end

local function update_hover()
    if not o.enabled then
        S.hover = nil
        hide_preview()
        return
    end

    local dim = mp.get_property_native("osd-dimensions")
    if not dim or not dim.w or dim.w <= 0 then
        S.hover = nil
        hide_preview()
        return
    end

    -- 首选：内置 OSC 给出的悬停时间 + 预览框底边
    local dp = mp.get_property_native("user-data/osc/draw-preview")
    local hov = nil
    if dp and dp["hover-sec"] ~= nil then
        local h = tonumber(dp.h) or 0
        hov = {
            time = tonumber(dp["hover-sec"]),
            anchor = (tonumber(dp.y) or 0) + math.max(1, h),
        }
    end

    -- 次选：只拿到悬停时间（OSC 还没算出预览框）
    if not hov then
        local hs = mp.get_property_number("user-data/osc/hover-sec")
        if hs ~= nil then
            hov = { time = hs, anchor = preview_anchor_from_dim(dim) }
        end
    end

    -- 兜底：没有 OSC 悬停信息时，直接根据鼠标坐标估算
    if not hov then
        hov = fallback_hover()
    end

    if not hov then
        S.hover = nil
        hide_preview()
        return
    end

    S.hover = hov

    if not S.ready then
        ensure_generated()
        return
    end

    render_preview()
end

-- 生成 -------------------------------------------------------------------

local function default_cache_root()
    local cfg = expand("~~/")
    if cfg and cfg ~= "" then
        local cache = utils.join_path(cfg, "cache")
        local info = utils.file_info(cache)
        if info and info.is_dir then
            return utils.join_path(cache, "thumbpreview")
        end
        return utils.join_path(cfg, "thumbpreview")
    end
    local tmp = os.getenv("TEMP") or os.getenv("TMP") or os.getenv("XDG_CACHE_HOME")
        or os.getenv("HOME") or "."
    return utils.join_path(tmp, "mpv-thumbpreview")
end

local function cache_root()
    if o.cache_dir ~= "" then
        local p = o.cache_dir
        if p:sub(1, 2) == "~~" then
            p = expand(p) or p
        end
        return p
    end
    return default_cache_root()
end

local function ffmpeg_candidates()
    if o.ffmpeg ~= "" then return {o.ffmpeg} end

    local list = {}
    local cfg = expand("~~/")
    if cfg and cfg ~= "" then
        local exe = IS_WINDOWS and "ffmpeg.exe" or "ffmpeg"
        local parent = cfg:gsub("[\\/]+$", "") .. "/.."
        list[#list + 1] = utils.join_path(cfg, exe)       -- 和配置放一起
        list[#list + 1] = utils.join_path(parent, exe)    -- 和 mpv.exe 放一起
    end
    list[#list + 1] = IS_WINDOWS and "ffmpeg.exe" or "ffmpeg"  -- PATH
    return list
end

local function resolve_ffmpeg()
    if gen.ffmpeg then return gen.ffmpeg end

    local candidates = ffmpeg_candidates()
    for _, cand in ipairs(candidates) do
        local has_sep = cand:find("[/\\]") ~= nil
        local info = utils.file_info(cand)
        if not has_sep or (info and info.is_file) then
            local r = mp.command_native({
                _name = "subprocess",
                args = {cand, "-version"},
                capture_stdout = true,
                capture_stderr = true,
                capture_size = 8192,
                playback_only = false,
            })
            if r and r.status == 0 then
                dbg("使用 ffmpeg: %s", cand)
                gen.ffmpeg = cand
                return cand
            end
        end
    end
    return nil
end

-- 从 ffmpeg 的 showinfo 输出里读出实际抽帧时间戳
local function parse_showinfo(stderr)
    local times = {}
    for line in stderr:gmatch("[^\r\n]+") do
        local n = line:match("^%s*%[Parsed_showinfo[^%]]*%]%s*n:%s*(%d+)")
        if n then
            local t = line:match("pts_time:%s*(%-?%d+%.?%d*)")
            if t then
                times[#times + 1] = tonumber(t)
            end
        end
    end
    return times
end

local function build_vtt(session, times)
    local n = #times
    local per_sheet = o.cols * o.rows
    local tw, th = session.tw, session.th
    local duration = session.duration

    local out = {
        "WEBVTT",
        "",
        string.format("NOTE thumbpreview: interval=%ss tile=%dx%d grid=%dx%d frames=%d",
            fmt_num(session.interval), tw, th, o.cols, o.rows, n),
        "",
    }

    for i = 1, n do
        local start_t = times[i]
        local end_t = times[i + 1] or (start_t + session.interval)
        if duration and end_t > duration then end_t = duration end
        if end_t <= start_t then end_t = start_t + 0.001 end

        local page = math.floor((i - 1) / per_sheet)
        local idx = (i - 1) % per_sheet
        local col = idx % o.cols
        local row = math.floor(idx / o.cols)

        out[#out + 1] = fmt_ts(start_t) .. " --> " .. fmt_ts(end_t)
        out[#out + 1] = string.format("sheet_%03d.bgra#xywh=%d,%d,%d,%d",
            page, col * tw, row * th, tw, th)
        out[#out + 1] = ""
    end

    return table.concat(out, "\n")
end

local function meta_text(session, pages, frames)
    return table.concat({
        "version=" .. CACHE_VERSION,
        "key=" .. session.key,
        "interval=" .. fmt_num(session.interval),
        "thumb_width=" .. session.tw,
        "thumb_height=" .. session.th,
        "cols=" .. o.cols,
        "rows=" .. o.rows,
        "per_sheet=" .. (o.cols * o.rows),
        "sheet_width=" .. (o.cols * session.tw),
        "sheet_height=" .. (o.rows * session.th),
        "pages=" .. pages,
        "frames=" .. frames,
        "duration=" .. fmt_num(session.duration),
        "",
    }, "\n")
end

local function parse_meta(text)
    local meta = {}
    for k, v in text:gmatch("([%w_]+)=([^\r\n]*)") do
        meta[k] = tonumber(v) or v
    end
    return meta
end

local function activate(session, meta, cues)
    S.session = session
    S.meta = meta
    S.cues = cues
    S.ready = true
    dbg("已就绪: %s (%d 条 cue)", session.dir, #cues)
    if S.hover then
        render_preview()
    else
        update_hover()
    end
end

local function load_cache(session)
    local meta = read_file(join(session.dir, "meta.txt"))
    if not meta then return nil end
    meta = parse_meta(meta)

    if meta.version ~= CACHE_VERSION or meta.key ~= session.key then return nil end
    if not meta.sheet_width or not meta.sheet_height or not meta.thumb_width or not meta.pages then
        return nil
    end

    local vtt = read_file(join(session.dir, "thumbs.vtt"))
    if not vtt then return nil end

    local cues = parse_vtt(vtt)
    if #cues == 0 then return nil end

    -- 检查每页的 raw 文件是否都存在且大小正确
    local page_bytes = meta.sheet_width * meta.sheet_height * 4
    for i = 0, meta.pages - 1 do
        local raw = utils.file_info(join(session.dir,
            string.format("sheet_%03d.bgra", i)))
        if not raw or raw.size ~= page_bytes then
            return nil
        end
    end

    return meta, cues
end

-- 未就绪时才做事：先读已有缓存，确实没有才生成（避免开开关/首次悬停时白白重建）
ensure_generated = function()
    if S.ready or gen.proc or not S.session then return end
    local meta, cues = load_cache(S.session)
    if meta then
        dbg("命中缓存: %s", S.session.dir)
        activate(S.session, meta, cues)
        return
    end
    generate(S.session)
end

-- 命中缓存就直接就绪；否则按配置决定是否立即生成
local function activate_or_generate(session, force)
    local meta, cues = load_cache(session)
    if meta then
        dbg("命中缓存: %s", session.dir)
        activate(session, meta, cues)
        return true
    end
    if force or o.generate_on_load then
        generate(session)
    end
    return false
end

-- 一个 key 目录只对应一组参数。开新任务前清掉上一次（可能中断）留下的结果；
-- meta.txt 最后写入，它存在就代表缓存完整。
local function clean_session_dir(dir)
    os.remove(join(dir, "meta.txt"))
    os.remove(join(dir, "thumbs.vtt"))
    os.remove(join(dir, "progress.txt"))
    local names = utils.readdir(dir, "files") or {}
    for _, name in ipairs(names) do
        if name:match("^sheet_%d+%.bgra$") then
            os.remove(join(dir, name))
        end
    end
end

-- ffmpeg -progress 会不断追加 “key=value” 块，取最后一个 out_time_us
local progress = { timer = nil }

local function stop_progress()
    if progress.timer then
        progress.timer:kill()
        progress.timer = nil
    end
end

local function start_progress(session, path)
    stop_progress()
    if not o.show_status then return end
    local last_pct = -1
    progress.timer = mp.add_periodic_timer(1.0, function()
        local txt = read_file(path)
        if not txt then return end
        local us
        for v in txt:gmatch("out_time_us=(%d+)") do us = tonumber(v) end
        if not us then
            for v in txt:gmatch("out_time_ms=(%d+)") do us = tonumber(v) end
        end
        if not us or session.duration <= 0 then return end
        local pct = math.floor(clamp(us / 1e6 / session.duration, 0, 1) * 100)
        if pct == last_pct then return end
        last_pct = pct
        mp.osd_message(string.format("正在生成进度条缩略图 %d%%", pct), 2)
    end)
end

local function run_ffmpeg(args, token, cb)
    gen.proc = mp.command_native_async({
        _name = "subprocess",
        args = args,
        capture_stdout = false,
        capture_stderr = true,
        capture_size = 32 * 1024 * 1024,
        playback_only = false,
    }, function(success, result)
        if token ~= gen.token then return end
        gen.proc = nil
        cb(success and result and result.status == 0 or false, result)
    end)
end

generate = function(session)
    if gen.proc then return end

    local ff = resolve_ffmpeg()
    if not ff then
        msg.error("找不到 ffmpeg，请把 ffmpeg 放到 mpv.exe 同目录，或在 thumbpreview.conf 里设置 ffmpeg=")
        error_osd("进度条缩略图: 找不到 ffmpeg")
        return
    end

    if not mkdir_p(session.dir) then
        msg.error("无法创建缓存目录: " .. tostring(session.dir))
        error_osd("进度条缩略图: 无法创建缓存目录")
        return
    end

    clean_session_dir(session.dir)

    gen.token = gen.token + 1
    local token = gen.token

    local t_start = mp.get_time()

    local raw_pat = join(session.dir, "sheet_%03d.bgra")
    local prog_file = join(session.dir, "progress.txt")

    local scale_pad = string.format(
        "scale=%d:%d:force_original_aspect_ratio=decrease:force_divisible_by=2," ..
        "pad=%d:%d:(ow-iw)/2:(oh-ih)/2,setsar=1",
        session.tw, session.th, session.tw, session.th)

    -- 一次 ffmpeg 完成：抽帧 -> 缩放/补边 -> 拼图 -> BGRA
    --
    -- 用 select 而不是 fps：fps（round=near）会整体推迟采样点，
    -- 实测 interval=5 时输出 “t=5” 实际取到 7.4s 的帧。
    -- showinfo 放在 scale/pad 之后：此时 Dolby Vision 等 side data 已被丢弃，
    -- 日志很小，能直接拿真实时间戳写 VTT。
    -- format=bgra + tile 放在最后：ffmpeg 直接把最终的 sprite 页写成 BGRA，
    -- 不再产生逐帧 PNG / 页 PNG 中间文件（省掉一轮 PNG 编码与数百次小文件写入）。
    local vf = string.format(
        "select='isnan(prev_selected_t)+gte(t-prev_selected_t,%s)',%s," ..
        "showinfo,format=bgra,tile=%dx%d:padding=0:margin=0",
        fmt_num(session.interval), scale_pad, o.cols, o.rows)

    local args = {ff, "-hide_banner", "-nostdin", "-nostats",
        "-loglevel", "info", "-progress", prog_file}
    for _, a in ipairs({"-i", session.path, "-map", "0:V:0", "-vf", vf,
        "-fps_mode", "passthrough", "-f", "image2", "-c:v", "rawvideo",
        "-start_number", "0", "-y", raw_pat}) do
        args[#args + 1] = a
    end

    local function fail(text, result)
        stop_progress()
        os.remove(prog_file)
        local err = result and result.stderr or ""
        msg.error(string.format("%s（已耗时 %.2fs）\n%s", text, mp.get_time() - t_start,
            tostring(err):sub(-1200)))
        error_osd("进度条缩略图生成失败，详见日志")
    end

    if o.show_status then
        mp.osd_message("正在生成进度条缩略图…", 3)
    end
    start_progress(session, prog_file)
    dbg("ffmpeg 抽帧: %s", table.concat(args, " "))

    run_ffmpeg(args, token, function(ok, res)
        if not ok then
            return fail("ffmpeg 抽帧失败 (status=" .. tostring(res and res.status) .. ")", res)
        end

        local times = parse_showinfo(res and res.stderr or "")
        if #times == 0 then
            return fail("无法从 ffmpeg 输出中解析抽帧时间戳", res)
        end

        local n = #times
        local per_sheet = o.cols * o.rows
        local pages = math.ceil(n / per_sheet)
        local sheet_w = o.cols * session.tw
        local sheet_h = o.rows * session.th
        local page_bytes = sheet_w * sheet_h * 4
        local elapsed = mp.get_time() - t_start
        dbg("抽帧/拼图完成: %d 帧 -> %d 页（耗时 %.2fs，解码速率 %.2fx 实时，单页 %dx%d）",
            n, pages, elapsed, elapsed > 0 and session.duration / elapsed or 0,
            sheet_w, sheet_h)

        for i = 0, pages - 1 do
            local raw = utils.file_info(join(session.dir,
                string.format("sheet_%03d.bgra", i)))
            if not raw or raw.size ~= page_bytes then
                return fail("生成的预览大图尺寸不正确: page " .. i, res)
            end
        end

        stop_progress()
        os.remove(prog_file)

        -- 先写 VTT，最后写 meta（meta 存在即视为完整）
        if not write_file_atomic(join(session.dir, "thumbs.vtt"),
                build_vtt(session, times)) then
            return fail("无法写入 WebVTT: " .. tostring(join(session.dir, "thumbs.vtt")))
        end
        if not write_file_atomic(join(session.dir, "meta.txt"),
                meta_text(session, pages, n)) then
            return fail("无法写入 meta.txt")
        end

        local meta = {
            version = CACHE_VERSION,
            key = session.key,
            interval = session.interval,
            thumb_width = session.tw,
            thumb_height = session.th,
            cols = o.cols,
            rows = o.rows,
            per_sheet = per_sheet,
            sheet_width = sheet_w,
            sheet_height = sheet_h,
            pages = pages,
            frames = n,
            duration = session.duration,
        }
        local vtt = read_file(join(session.dir, "thumbs.vtt"))
        local cues = vtt and parse_vtt(vtt) or {}
        if #cues == 0 then
            return fail("生成的 WebVTT 解析失败")
        end

        activate(session, meta, cues)
        dbg("缩略图生成完成: %d 帧, %d 页, 间隔 %ss, 单张 %dx%d, 总耗时 %.2fs",
            n, pages, fmt_num(session.interval), session.tw, session.th,
            mp.get_time() - t_start)
        if o.show_status then
            mp.osd_message("进度条缩略图已就绪", 1.5)
        end
    end)
end

-- 文件加载 ---------------------------------------------------------------

local function reset_state()
    gen.token = gen.token + 1
    stop_progress()
    if gen.proc then
        mp.abort_async_command(gen.proc)
        gen.proc = nil
    end
    hide_preview()
    S.session = nil
    S.meta = nil
    S.cues = nil
    S.ready = false
    S.hover = nil
    S.sig = nil
    S.label_shown = false
    S.last_cue = nil
end

local function current_media()
    local path = mp.get_property("path")
    if not path or path == "" then return nil end
    if path:find("^%a[%w+.-]*://") then return nil end -- 网络流不处理
    local info = utils.file_info(path)
    if not info or not info.is_file then return nil end
    return path, info
end

local function prepare_session()
    local path, info = current_media()
    if not path then return nil end

    local duration = mp.get_property_number("duration")
    if not duration or duration <= 0 then return nil end

    local track = mp.get_property_native("current-tracks/video")
    if not track or track.albumart then return nil end

    -- 固定尺寸：视频按比例缩进宽×高框内、居中补边，横竖屏高度一致。
    local tw, th = THUMB_W, THUMB_H

    -- 严格按配置的间隔取帧
    local interval = o.interval

    dbg("会话: duration=%ss interval=%ss 预计 %d 张, 单张 %dx%d（%s 英寸宽）",
        fmt_num(duration), fmt_num(interval), math.floor(duration / interval) + 1,
        tw, th, fmt_num(tw / PX_PER_INCH))

    local key_src = table.concat({
        CACHE_VERSION, path, tostring(info.size or 0), tostring(info.mtime or 0),
        fmt_num(interval), tw, th, o.cols, o.rows,
    }, "|")
    local _, name = utils.split_path(path)
    name = name or "video"
    local key = string.format("v%d_%s_%08x", CACHE_VERSION, sanitize(name), hash32(key_src))

    return {
        path = path,
        key = key,
        dir = utils.join_path(cache_root(), key),
        duration = duration,
        tw = tw,
        th = th,
        interval = interval,
    }
end

local function on_file_loaded()
    local session = prepare_session()

    -- loop-file / 同一文件重新加载：不要重置状态，否则会把正在进行的生成打断，
    -- 每次循环重新抽一遍帧（文件比生成时间短时永远生成不完）。
    if session and S.session and S.session.key == session.key and (S.ready or gen.proc) then
        dbg("同一文件重新加载，沿用当前缩略图状态（避免重复生成）")
        S.session = session
        if S.ready then
            if S.hover then render_preview() else update_hover() end
        end
        return
    end

    reset_state()

    if not session then
        dbg("当前文件不支持缩略图预览（无视频轨/无时长/非本地文件）")
        return
    end
    S.session = session

    if not o.enabled then return end

    if activate_or_generate(session) then return end
    if not o.generate_on_load then
        dbg("已载入 %s，悬停时再生成", session.path)
    end
end

-- 事件 -------------------------------------------------------------------

mp.register_event("start-file", function()
    -- 注意：只有换了文件才重置。loop-file / 同一文件重新加载时若 reset_state()，
    -- 会把正在进行的生成中止，导致每次循环都从头抽一遍帧。
    S.hover = nil
    hide_preview()
    local path = mp.get_property("path")
    if not (S.session and path == S.session.path) then
        reset_state()
    end
end)
mp.register_event("file-loaded", on_file_loaded)
mp.register_event("end-file", function()
    S.hover = nil
    hide_preview()
end)
mp.register_event("shutdown", function()
    gen.token = gen.token + 1
    stop_progress()
    if gen.proc then mp.abort_async_command(gen.proc) end
    hide_preview()
end)

mp.observe_property("mouse-pos", "native", function(_, mouse)
    if mouse and mouse.hover == false then
        -- 鼠标离开窗口
        S.hover = nil
        hide_preview()
        return
    end
    -- 位置与悬停时间一起重算：有 OSC 数据时用 OSC 的 hover-sec，
    -- 没有时按鼠标坐标估算（fallback）；只调 render_preview 则 fallback 下时间不会变
    if o.enabled then update_hover() end
end)

mp.observe_property("user-data/osc/draw-preview", "native", update_hover)
mp.observe_property("user-data/osc/hover-sec", "number", update_hover)
mp.observe_property("osd-dimensions", "native", function()
    if S.hover then render_preview() end
end)

mp.register_script_message("thumbpreview-reload", function()
    -- 重新生成：这里的语义是“丢弃缓存重建”，所以直接走 generate（它会先清理目录）
    local session = S.session
    if not session then return end
    reset_state()
    S.session = session
    generate(session)
end)

mp.register_script_message("thumbpreview-toggle", function()
    o.enabled = not o.enabled
    if not o.enabled then
        S.hover = nil
        hide_preview()
    else
        ensure_generated()
        update_hover()
    end
    mp.osd_message(o.enabled and "进度条缩略图: 开" or "进度条缩略图: 关", 1)
end)

mp.register_script_message("thumbpreview-interval", function(sec)
    local v = tonumber(sec)
    if not v or v <= 0 then
        mp.osd_message("用法: script-message thumbpreview-interval <秒>", 3)
        return
    end
    o.interval = math.max(0.25, v)
    -- 间隔变了就是另一套缓存，重新计算会话并走缓存/生成流程
    reset_state()
    local session = prepare_session()
    if not session then
        mp.osd_message("缩略图间隔 = " .. fmt_num(o.interval) .. " 秒（当前文件不支持预览）", 3)
        return
    end
    S.session = session
    if activate_or_generate(session, true) then
        mp.osd_message(string.format("缩略图间隔 = %s 秒（命中缓存）", fmt_num(o.interval)), 2)
    else
        mp.osd_message(string.format("缩略图间隔 = %s 秒（重新生成中）", fmt_num(o.interval)), 3)
    end
end)

mp.register_script_message("thumbpreview-preview", function(sec)
    local t = tonumber(sec)
    if not t then return end
    if not S.ready then ensure_generated() end
    local dim = mp.get_property_native("osd-dimensions")
    if not dim or not dim.w or dim.w <= 0 then return end
    S.hover = { time = t, anchor = preview_anchor_from_dim(dim) }
    render_preview()
end)

mp.register_script_message("thumbpreview-hide", function()
    S.hover = nil
    hide_preview()
end)

mp.register_script_message("thumbpreview-version", function()
    local text = string.format("thumbpreview %s（CACHE_VERSION=%d）", VERSION, CACHE_VERSION)
    mp.osd_message(text, 2)
    msg.warn(text)
end)
