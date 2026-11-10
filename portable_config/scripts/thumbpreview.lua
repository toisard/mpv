-- thumbpreview.lua
--
-- 在进度条上悬停时显示视频缩略图预览。
--
-- 版本: 1.16.0（脚本内 VERSION；启动时与 CACHE_VERSION 一起写入日志，
--        可用 script-message thumbpreview-version 查询）
--
-- 工作流程:
--   1. 一次 ffmpeg 调用按固定间隔抽帧，缩放到固定尺寸（`thumb_size` 英寸，按
--      96 DPI 换算像素、高度 16:9；默认 2.5 in = 240×135），视频按比例缩进并
--      居中补边，拼成若干张 sprite sheet，输出为 JPEG 页（体积远小于 BGRA）；
--      同时生成 WebVTT，记录 “时间区间 -> 图片 + #xywh=裁剪坐标”。
--   2. 结果缓存在 ~~/cache/thumbpreview/<key>/，同文件同参数只生成一次；
--      生成中已写出的页可以立即预览，无 VTT 时按 interval 估算映射。
--      keep_cache=no 时，切换视频或退出 mpv 会立即删除本次缓存目录
--      （目录正被其它 mpv 实例使用时跳过删除）。
--   3. 悬停时把当前页的图块交给 overlay-add；默认用进程内的 thumbdec.dll
--      直接解 JPEG 页（首次 ~6–8ms、命中页缓存 ~0.9ms、预取相邻页 ~1.6ms），
--      DLL 不可用时回退到 ffmpeg 子进程（首次 ~75-85ms，其中 ~48ms 是启动），
--      然后再按 offset/stride 裁出图块；生成中每页一份（page_<pid>_<页名>.bgra，保留最近几页）；
--      完整缓存后只用一个 page_<pid>.bgra（换页覆盖、不预解码）；
--      页内移动 0 延迟，鼠标离开立即删除。
--      缩略图上方不再绘制任何文字（不再有时间标签/“生成中…”占位）。
--   4. 监听 mouse-pos / OSC 悬停信息，把鼠标位置换算成时间点；
--      抽帧期间 ffmpeg -progress 写进度文件，脚本轮询后显示 OSD 百分比。
--   5. HDR（PQ/HLG）片源先把抽中的帧映射到 BT.709（libplacebo，失败自动回退 zscale），
--      缓存 key 追加 |hdr=tm1:<曲线>；生成进程默认以 belownormal 优先级运行（仅 Windows）。
--
-- script-message:
--   thumbpreview-reload            清空当前文件缓存并重新生成
--   thumbpreview-toggle            开/关预览（总开关，含生成）
--   thumbpreview-hover [yes|no|toggle]  只开关“悬停时显示图块”（生成与缓存不受影响）
--   thumbpreview-generating [yes|no|toggle]  开关“生成中预览”（只看已完成页）
--   thumbpreview-interval <秒>     临时改抽帧间隔（无需重启）
--   thumbpreview-preview <秒>      在指定秒数处显示一次预览
--   thumbpreview-hide              隐藏预览
--   thumbpreview-version           显示插件与缓存版本
--   thumbpreview-cache-clean       按容量阈值手动清理一次缓存

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local opt = require "mp.options"

local VERSION = "1.16.0"       -- 插件版本（改动行为时递增）

local o = {
    enabled = true,            -- 是否启用
    hover_preview = true,      -- 悬停时是否显示图块；false = 不显示了但仍照常生成/复用缓存
    preview_while_generating = true, -- 生成中是否预览已写出的页；false = 等到全部生成完才显示
    interval = 1,              -- 缩略图间隔（秒）
    thumb_size = 2.5,          -- 缩略图宽度（英寸）；按 96 DPI 换算像素，高度按 16:9 自动计算
    cols = 10,                 -- 每张大图一行放几张
    rows = 10,                 -- 每张大图放几行
    max_height_ratio = 0.30,   -- 预览图高度最多占窗口高度的比例
    margin = 8,                -- 预览图与进度条的间距
    generate_on_load = true,   -- 载入文件后立即在后台生成
    cache_dir = "",            -- 缓存目录；留空 = ~~/cache/thumbpreview（不存在则用系统临时目录）
    cache_limit_mb = 1024,     -- 缓存总大小上限（MB）；达到后按最近访问时间清理
    cache_low_mb = 512,        -- 清理后降到的大小（MB）；0 = 清到空
    keep_cache = true,         -- 是否保留缓存；false = 切视频/退出时立即删除本次缓存目录
    jpeg_quality = 4,          -- 缓存页 JPEG 质量（2~31；越小画质越好、文件越大）
    fast_decode = true,        -- 抽帧加速：跳过环路滤波 + 快速缩放（缩略图尺寸下几乎无差）
    hdr_tonemap = "auto",      -- HDR 色调映射：auto（先用 libplacebo，失败自动回退 zscale）/ off / placebo / zscale
    gen_priority = "belownormal", -- 生成进程优先级（仅 Windows）：normal / belownormal / low
    decoder = "auto",          -- JPEG 页解码器：auto = 有 thumbdec.dll 就用；dll / ffmpeg
    dll_cache_mb = 64,         -- thumbdec.dll 页缓存预算（MB）；实际上限按页大小自适应
    dll_cache_pages = 4,       -- 自适应上限：最多为单页大小的几倍（受 budget 限制）
    dll_prefetch = true,       -- 是否在线程里预解码相邻页（多线程）
    dll_path = "",             -- thumbdec.dll 路径；留空 = ~~/plugins/thumbdec.dll 等默认位置
    ffmpeg = "",               -- ffmpeg 路径；留空 = 自动查找
    fallback = "auto",         -- 没有 OSC 悬停信息时是否用鼠标坐标估算：auto / always / never
    fallback_band = 90,        -- 估算模式下，窗口底部多少像素算作进度条区域
    show_status = true,        -- 生成时显示 OSD 提示
    overlay_id = 63,           -- overlay-add 使用的 id (0..63)
    debug = false,             -- 默认输出调试日志
}
opt.read_options(o, "thumbpreview")

-- MJPEG 4:2:2 要求宽度为偶数（高度可以是奇数，如 135）。
local function even(n)
    return n + n % 2
end

local CACHE_VERSION = 7     -- 缓存格式版本，改动生成逻辑时请 +1

-- 缓存页格式：MJPEG。同样内容下比 BGRA 小一个数量级，代价是显示前需要解码。
local PAGE_EXT = "jpg"
local PAGE_QUALITY = 4      -- mjpeg -q:v 的默认值（可被 jpeg_quality 覆盖）

-- 悬停解码页：每页一个文件、带进程号，永不复写已显示的页。
-- 文件名里带页名，overlay-add 读某个页时不会被同页的另一次解码覆盖，
-- 也不会因为预取/切页的删除动作而突然消失（旧实现在此产生大量
-- “overlay-add: could not open or read” 报错）。多开同一视频时两个实例
-- 也不会互相干扰。
local PID = (utils.getpid and utils.getpid())
    or math.floor(mp.get_property_number("pid") or 0)
local PAGE_PREFIX = string.format("page_%d_", PID)
local SINGLE_FILE = string.format("page_%d.bgra", PID)  -- 完整缓存后的唯一临时图块
local PAGE_KEEP = 4          -- 生成期间保留的临时页数量（超出按最久未用淘汰）

local function page_file(page)
    return PAGE_PREFIX .. page .. ".bgra"
end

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
    msg.warn(string.format("thumb_size 需填写英寸（如 2.5），当前值 %q 已忽略，使用默认 2.5",
        tostring(o.thumb_size)))
end
-- 先限幅宽度，再用最终宽度算高度，保证任何输入下都是 16:9；宽度取偶数供 4:2:2 编码
THUMB_W = even(math.max(64, math.min(1920, THUMB_W)))
THUMB_H = math.max(2, math.min(1920, math.floor(THUMB_W * 9 / 16 + 0.5)))
o.cache_limit_mb = math.max(0, math.floor(tonumber(o.cache_limit_mb) or 1024))
o.cache_low_mb = math.max(0, math.floor(tonumber(o.cache_low_mb) or 512))
if o.cache_low_mb > o.cache_limit_mb then o.cache_low_mb = o.cache_limit_mb end
if type(o.keep_cache) ~= "boolean" then o.keep_cache = true end
o.jpeg_quality = math.max(2, math.min(31, math.floor(tonumber(o.jpeg_quality) or PAGE_QUALITY)))
if type(o.fast_decode) ~= "boolean" then o.fast_decode = true end
if o.decoder ~= "dll" and o.decoder ~= "ffmpeg" then o.decoder = "auto" end
o.dll_cache_mb = math.max(8, math.min(1024, math.floor(tonumber(o.dll_cache_mb) or 64)))
o.dll_cache_pages = math.max(1, math.min(32, math.floor(tonumber(o.dll_cache_pages) or 4)))
if type(o.dll_prefetch) ~= "boolean" then o.dll_prefetch = true end

-- 每页网格范围：1–20。
-- 20×20 在 240×135 下已经是 13MP（BGRA 约 52MB），再大只会增加解码/内存压力，
-- 而不会提高进度条上的实际分辨率（一页覆盖的时间跨度只会变短）。
local MIN_GRID, MAX_GRID = 1, 20

local function clamp_grid(name, value, default)
    local raw = tonumber(value)
    if not raw then
        msg.warn(string.format("%s 需填写数字，当前值 %q 已忽略，使用默认 %d",
            name, tostring(value), default))
        return default
    end
    local n = math.floor(raw)
    if n < MIN_GRID then
        msg.warn(string.format("%s=%s 小于下限 %d，已按 %d 使用",
            name, tostring(value), MIN_GRID, MIN_GRID))
        return MIN_GRID
    elseif n > MAX_GRID then
        msg.warn(string.format("%s=%s 超过上限 %d，已按 %d 使用",
            name, tostring(value), MAX_GRID, MAX_GRID))
        return MAX_GRID
    end
    return n
end

o.cols = clamp_grid("cols", o.cols, 10)
o.rows = clamp_grid("rows", o.rows, 10)
o.overlay_id = math.max(0, math.min(63, math.floor(tonumber(o.overlay_id) or 63)))
if o.fallback ~= "always" and o.fallback ~= "never" then o.fallback = "auto" end

-- 单页 BGRA 大小 = (cols×tw) × (rows×th) × 4；太大时解码/临时文件都会变重
local sheet_mb = (o.cols * THUMB_W) * (o.rows * THUMB_H) * 4 / (1024 * 1024)
if sheet_mb > 32 then
    msg.warn(string.format(
        "缩略图网格 %dx%d → 单页 BGRA 约 %.0f MB；建议降低 cols/rows 或 thumb_size",
        o.cols, o.rows, sheet_mb))
end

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

-- 进程内 JPEG 解码（thumbdec.dll）-----------------------------------------
--
-- 只做一件事：JPEG 页 -> 240×135 BGRA 图块。以前的路径是每次悬停都启动
-- 一个 ffmpeg.exe（启动 ~48ms + 解码 ~16ms）；本 DLL 在同一进程内解码，
-- 首次约 7ms，命中页缓存后约 0.9ms（主要是原子写图块）。
-- 加载失败 / decoder=ffmpeg / 非 LuaJIT 构建时自动走原来的 ffmpeg 路径。
local dll            -- ffi 载入后的库；nil = 不可用
local dll_fails = 0

local function init_dll()
    if o.decoder == "ffmpeg" then return end
    local ok, ffi = pcall(require, "ffi")
    if not ok then
        if o.decoder == "dll" then
            dbg("thumbdec: 当前 mpv 没有 LuaJIT ffi，无法使用 DLL，改用 ffmpeg")
        end
        return
    end

    -- 依次尝试：显式路径 / ~~/plugins / ~~ 根目录 / 脚本目录的上一级。
    -- 注意不能放在 scripts/ 下：mpv 会把那里的 .dll 当成 cplugin 加载并报错。
    local candidates = {}
    if o.dll_path ~= "" then
        candidates[#candidates + 1] = expand(o.dll_path) or o.dll_path
    end
    for _, rel in ipairs({ "~~/plugins/thumbdec.dll", "~~/thumbdec.dll" }) do
        local p = expand(rel)
        if p then candidates[#candidates + 1] = p end
    end
    local src = debug.getinfo(1, "S").source
    if src:sub(1, 1) == "@" then src = src:sub(2) end
    local script_dir = src:match("^(.*)[/\\][^/\\]+$")
    if script_dir then
        candidates[#candidates + 1] = script_dir .. "/../plugins/thumbdec.dll"
        candidates[#candidates + 1] = script_dir .. "/../thumbdec.dll"
    end

    local path
    for _, p in ipairs(candidates) do
        local info = utils.file_info(p)
        if info and info.is_file then path = p break end
    end
    if not path then
        if o.decoder == "dll" then
            dbg("thumbdec: 找不到 thumbdec.dll，改用 ffmpeg")
        else
            dbg("thumbdec: 未安装 DLL，使用 ffmpeg")
        end
        return
    end
    -- 脚本热重载时 cdef 会重复定义，忽略即可
    pcall(ffi.cdef, [[
        int32_t td_render_tile(const char* page, int32_t x, int32_t y,
                               int32_t w, int32_t h, const char* out);
        int32_t td_preload(const char* page);
        int32_t td_preload_async(const char* page);
        void    td_clear(void);
        void    td_set_limits(int32_t budget_mb, int32_t max_pages);
        int64_t td_cache_bytes(void);
        int32_t td_cache_pages(void);
        int32_t td_api_version(void);
        const char* td_version(void);
    ]])
    local loaded, lib = pcall(ffi.load, path)
    if not loaded then
        dbg("thumbdec: 加载失败: %s", tostring(lib))
        return
    end
    -- API 版本不符（旧 DLL）时放弃，避免调用签名不匹配
    local api_ok, api = pcall(function() return lib.td_api_version() end)
    if not api_ok or api < 2 then
        dbg("thumbdec: DLL 版本过旧（需要 API 2），改用 ffmpeg")
        return
    end
    dll = lib
    pcall(function() lib.td_set_limits(o.dll_cache_mb, o.dll_cache_pages) end)
    local ver = "thumbdec"
    pcall(function() ver = ffi.string(lib.td_version()) end)
    dbg("解码器: %s（%s）", ver, path)
end

init_dll()

-- 相邻页预解码（DLL 内部开线程；单张 JPEG 本身无法并行）
local function prefetch_neighbors(session, page)
    if not (dll and o.dll_prefetch) then return end
    local idx = tonumber(page:match("^sheet_(%d+)$"))
    if not idx then return end
    for _, delta in ipairs({ 1, -1 }) do
        local i = idx + delta
        if i >= 0 then
            local src = join(session.dir, string.format("sheet_%03d.%s", i, PAGE_EXT))
            if utils.file_info(src) then dll.td_preload_async(src) end
        end
    end
end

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

-- 只读文件末尾 n 字节（进度文件会一直追加，没必要整读）
local function read_tail(path, n)
    local f = io.open(path, "rb")
    if not f then return nil end
    local size = f:seek("end") or 0
    f:seek("set", math.max(0, size - n))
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

local function hash32(s, seed)
    local h = seed or 5381
    for i = 1, #s do
        h = (h * 33 + s:byte(i)) % 4294967296
    end
    return h
end

-- 目录名里不放视频名：用 64 位哈希（两种种子）区分，避免同名文件互相覆盖
-- 或非法字符；碰撞概率远低于 32 位。
local function cache_hash(s)
    return string.format("%08x%08x", hash32(s), hash32(s, 52711))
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
    meta = nil,      -- { sheet_width, thumb_width, ..., pages, frames }；生成中为参数已知的 proto meta
    cues = nil,      -- VTT 解析结果
    ready = false,
    hover = nil,     -- { time = 秒, anchor = 预览图底边 y }
    showing = false,
    sig = nil,       -- 上一次 overlay 的签名，避免重复 overlay-add
    scale_ok = true, -- 当前 mpv 的 overlay-add 是否支持 dw/dh
    last_cue = nil,  -- 上一次打印调试日志的 cue 键（page:x:y），避免爬鼠标时刷屏
    last_waiting = nil, -- 上一次记录“等待生成”的页名
    retry_timer = nil, -- 生成/解码期间定时重试（避免缩略图卡在上一张）
    gen_started = false, -- 本次会话是否尝试过生成（用于判断残缺缓存）
    page_key = nil,    -- 最近请求的页名（用于判断是否在快速扫动）
    page_change_at = 0, -- 最近一次请求页变化的时间
    prev_change_at = 0, -- 上一次请求页变化的时间
    tile_key = nil,    -- 当前 page_<pid>.bgra 里是哪个图块，避免重复写盘
    prefetch_page = nil, -- 已为哪一页启动过相邻页预解码
    page_bgra = nil,   -- 完整缓存模式：当前页的 BGRA 数据（内存）
    page_bgra_key = nil, -- 内存里是哪一页
    err_pages = {},    -- 已报过错的页（避免鼠标移动时反复刷日志）
}

local gen = {
    token = 0,
    proc = nil,
    ffmpeg = nil,
    failed_key = nil, -- 最近一次生成失败的文件 key
    failed_at = 0,    -- 失败时间（mp.get_time）
}

-- 悬停页解码 / 预取的异步状态
local page_io = {
    token = 0,        -- 主解码世代号
    proc = nil,       -- 主解码进程
    pending = nil,    -- 正在解码的页名
    ready = {},       -- [页名] = 文件字节数（已解码、可直接 overlay-add）
    order = {},       -- 页名数组，最近使用的排在后面，用于淘汰多余文件
    failed_page = nil, -- 最近一次解码失败的页名
    failed_at = 0,    -- 失败时间（mp.get_time），用于短暂冷却
    active = false,   -- 磁盘上是否有本进程的临时页（决定离开时要不要扫目录）
}

-- 失败后悬停触发的自动重试冷却：避免“每次鼠标移动都重起 ffmpeg”
local RETRY_COOLDOWN = 30

-- 生成中悬停在未完成区域时的重试间隔（页写出后鼠标不动也能自动显示）
local RETRY_DELAY = 0.4

-- 快速扫动进度条时不要每换一页就起 ffmpeg（否则解码进程刷屏，播放/预览都卡）：
-- 短时间内多次换页 = 扫动中；鼠标停在同一页 PAGE_SETTLE 秒后才开始解码。
-- 长视频一页只占进度条几像素，移动时换页非常频繁，0.35s 能避免“一页一个进程”。
local SCRUB_WINDOW = 0.5
local PAGE_SETTLE = 0.35

local function mark_failed(session)
    gen.failed_key = session and session.key
    gen.failed_at = mp.get_time()
end

-- 前置声明（update_hover / render_preview 会用到；schedule_retry 与 render_preview 互相引用）
local ensure_generated, generate, ensure_page_bgra, render_preview, schedule_retry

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

local function hide_preview()
    if S.showing then
        mp.command_native({"overlay-remove", tostring(o.overlay_id)})
        S.showing = false
        S.sig = nil
    end
    if S.retry_timer then
        S.retry_timer:kill()
        S.retry_timer = nil
    end
end

-- 生成/解码期间定时重试：目标页写出或解码完成后，即使鼠标不再移动也能刷新
schedule_retry = function(delay)
    if S.retry_timer or not S.hover then return end
    S.retry_timer = mp.add_timeout(delay or RETRY_DELAY, function()
        S.retry_timer = nil
        if S.hover then render_preview() end
    end)
end

-- 删除本进程的临时页文件（鼠标离开 / 切文件 / 退出 / 重建缓存时调）
local function remove_page_files(dir)
    if dir then
        os.remove(join(dir, SINGLE_FILE))
        os.remove(join(dir, SINGLE_FILE .. ".tmp"))
        local names = utils.readdir(dir, "files") or {}
        local plen = #PAGE_PREFIX
        for _, name in ipairs(names) do
            if name:sub(1, plen) == PAGE_PREFIX and name:sub(-5) == ".bgra" then
                os.remove(join(dir, name))
            end
        end
    end
    page_io.ready = {}
    page_io.order = {}
    page_io.failed_page = nil
    page_io.active = false
    S.tile_key = nil
    S.prefetch_page = nil   -- 离开后下次悬停可重新预热相邻页
    S.page_bgra = nil
    S.page_bgra_key = nil
end

-- 取消进行中的解码/预取（切文件、离开、重建时用）
-- 被中止的子进程可能留下半写的页文件，随后的 remove_page_files 会一并删掉。
local function cancel_page_io()
    page_io.token = page_io.token + 1
    if page_io.proc then
        mp.abort_async_command(page_io.proc)
        page_io.proc = nil
    end
    page_io.pending = nil
end

-- 删掉本进程所有临时页；dir 缺省为当前会话目录
-- 鼠标每次离开进度条都会走到这里，无页时直接返回，不做目录扫描。
local function release_all_pages(dir)
    local busy = page_io.active or page_io.proc
        or page_io.pending or next(page_io.ready) ~= nil
        or S.tile_key ~= nil   -- DLL 路径不在 page_io 里，用单文件标记判断
    if not busy then
        S.last_waiting = nil
        return
    end
    cancel_page_io()
    remove_page_files(dir or (S.session and S.session.dir))
    S.last_waiting = nil
end

local function leave_preview()
    hide_preview()
    release_all_pages()
end

local function preview_anchor_from_dim(dim)
    return math.max(0, dim.h - math.max(1, o.fallback_band))
end

-- 生成中还没有 VTT：按 interval 估算采样序号（误差 ≤ 1 帧）
local function predicted_cue(hov, meta, session)
    local per = meta.per_sheet or (o.cols * o.rows)
    if per <= 0 then return nil end
    local idx = math.floor(math.max(0, hov.time) / session.interval)
    local page = math.floor(idx / per)
    local k = idx % per
    return {
        page = string.format("sheet_%03d", page),
        x = (k % o.cols) * session.tw,
        y = math.floor(k / o.cols) * session.th,
        w = session.tw,
        h = session.th,
    }
end

local function resolve_cue(hov)
    local cue = cue_for_time(hov.time)
    if cue then return cue end
    if not S.session or not S.meta then return nil end
    return predicted_cue(hov, S.meta, S.session)
end

-- 预览框位置：跟随鼠标，贴在进度条上方，超窗时自动缩小
local function preview_layout(dim, meta, hov)
    local scale = 1
    local max_h = math.max(1, math.floor(dim.h * o.max_height_ratio))
    if meta.thumb_height > max_h then scale = max_h / meta.thumb_height end
    local max_w = math.max(1, math.floor(dim.w * 0.8))
    if meta.thumb_width * scale > max_w then scale = max_w / meta.thumb_width end
    local dw = math.max(1, round(meta.thumb_width * scale))
    local dh = math.max(1, round(meta.thumb_height * scale))

    local mouse = mp.get_property_native("mouse-pos")
    local mx = mouse and mouse.x or (dim.w / 2)
    local px = clamp(round(mx - dw / 2), 2, math.max(2, dim.w - dw - 2))
    local py = clamp(round(hov.anchor - dh - o.margin), 2, math.max(2, dim.h - dh - 2))
    return px, py, dw, dh
end

-- 完整缓存模式：页 BGRA 在内存（S.page_bgra），每次只把当前图块（约 129KB）
-- 写到唯一的 page_<pid>.bgra；overlay-add 只读这个小文件，不再读整页。
-- 先写 .tmp 再改名（同目录内原子操作）：overlay-add 永远不会读到半写的文件。
local function write_single_tile(cue, sheet_w)
    local data = S.page_bgra
    local dir = S.session and S.session.dir
    if not data or not dir then return nil end
    local stride = sheet_w * 4
    local row = cue.w * 4
    local rows = cue.h
    if row <= 0 or rows <= 0 then return nil end

    local out = join(dir, SINGLE_FILE)
    local key = string.format("%s:%d,%d,%d,%d", cue.page, cue.x, cue.y, cue.w, cue.h)
    if S.tile_key == key then
        local info = utils.file_info(out)
        if info and info.size == row * rows then return out end
        S.tile_key = nil
    end

    local base = cue.y * stride + cue.x * 4
    local parts = {}
    for r = 0, rows - 1 do
        local off = base + r * stride
        parts[r + 1] = data:sub(off + 1, off + row)
    end
    local blob = table.concat(parts)
    if #blob ~= row * rows then return nil end

    local f = io.open(out .. ".tmp", "wb")
    if not f then return nil end
    local ok = f:write(blob)
    f:close()
    if not ok then
        os.remove(out .. ".tmp")
        return nil
    end
    if IS_WINDOWS then os.remove(out) end   -- Windows 的 rename 不覆盖已存在文件
    if not os.rename(out .. ".tmp", out) then
        os.remove(out .. ".tmp")
        return nil
    end
    S.tile_key = key
    return out
end

local function draw_preview(hov, meta, cue, raw, px, py, dw, dh)
    local sheet_w = meta.sheet_width
    local offset = (cue.y * sheet_w + cue.x) * 4
    local sig = table.concat({cue.page, offset, px, py, dw, dh}, ":")
    -- 用字符串比较，生成中的预测 cue 每次都是新表
    local cue_key = string.format("%s:%d:%d", cue.page, cue.x, cue.y)
    if S.last_cue ~= cue_key then
        S.last_cue = cue_key
        dbg("预览: t=%ss 页=%s 图块=%d,%d offset=%d 显示=%dx%d",
            fmt_num(hov.time), cue.page, cue.x, cue.y, offset, dw, dh)
    end
    if sig == S.sig and S.showing then
        return true
    end

    local tile = nil
    if type(raw) == "table" then
        tile = raw.tile
    elseif raw == true then
        tile = write_single_tile(cue, sheet_w)
        if not tile then
            dbg("图块写入失败")
            hide_preview()
            return false
        end
    end
    local cmd = {
        _name = "overlay-add",
        id = o.overlay_id,
        x = px, y = py,
        file = tile or raw,
        offset = tile and 0 or offset,
        fmt = "bgra",
        w = cue.w, h = cue.h,
        stride = tile and (cue.w * 4) or (sheet_w * 4),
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
            return false
        end
    end

    S.showing = true
    S.sig = sig
    return true
end

render_preview = function()
    local hov = S.hover
    if not hov or not o.enabled then return end
    -- 生成中也能预览（只看已写出的页）；关闭 preview_while_generating 时等生成完成
    if not (S.ready or (gen.proc and o.preview_while_generating)) then
        hide_preview()
        return
    end

    local dim = mp.get_property_native("osd-dimensions")
    if not dim or not dim.w or dim.w <= 0 or not dim.h or dim.h <= 0 then
        hide_preview()
        return
    end

    local meta = S.meta
    local session = S.session
    if not meta or not meta.sheet_width or not session then hide_preview(); return end

    local cue = resolve_cue(hov)
    if not cue then hide_preview(); return end

    -- 记录“请求页”的变化时间，用于识别快速扫动
    local now = mp.get_time()
    if cue.page ~= S.page_key then
        S.prev_change_at = S.page_change_at
        S.page_change_at = now
        S.page_key = cue.page
    end

    local px, py, dw, dh = preview_layout(dim, meta, hov)
    local raw, why = ensure_page_bgra(session, meta, cue)
    if not raw then
        if why == "decoding" then
            -- 正在解码：保留上一张避免闪烁；定时重试防止回调丢失后卡住
            schedule_retry()
            return
        elseif why == "settling" then
            -- 正在快速扫动进度条：先不起解码（否则会连续启动 ffmpeg），
            -- 隐藏旧图，等鼠标停在同一页 PAGE_SETTLE 秒后再解码
            local wait = math.max(0.02,
                PAGE_SETTLE - (now - (S.page_change_at or 0)))
            hide_preview()
            schedule_retry(wait)
            return
        elseif why == "waiting" then
            -- 目标页还没写出来：立即隐藏上一张（否则会卡在离开已生成区域时的位置），
            -- 生成中定时重试，页写出来后鼠标不动也能显示
            if S.last_waiting ~= cue.page then
                S.last_waiting = cue.page
                dbg("等待生成: %s", cue.page)
            end
            hide_preview()
            if gen.proc then schedule_retry() end
            return
        end
        hide_preview()
        return
    end
    draw_preview(hov, meta, cue, raw, px, py, dw, dh)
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
    if not o.enabled or not o.hover_preview then
        S.hover = nil
        leave_preview()
        return
    end

    local dim = mp.get_property_native("osd-dimensions")
    if not dim or not dim.w or dim.w <= 0 then
        S.hover = nil
        leave_preview()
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
        leave_preview()   -- 鼠标离开进度条：按需求立即删除临时页
        return
    end

    S.hover = hov

    if not S.ready then ensure_generated() end

    -- 生成中（gen.proc 非空）也渲染：只看已经写出的页；可关闭该行为
    if S.ready or (gen.proc and o.preview_while_generating) then
        render_preview()
    else
        hide_preview()
    end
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

-- 残留临时页 -------------------------------------------------------------
--
-- 生成期是 page_<pid>_*.bgra，完整缓存后是 page_<pid>.bgra；正常退出/切文件/
-- 鼠标离开都会删。进程被强杀或其它实例崩溃时会残留，这里只清理「不是本进程、
-- 且超过 1 小时没动过」的，不影响正在播放的其它 mpv 实例。

local STALE_PAGE_AGE = 3600

-- 前置声明：lock 检查定义在下面（需要 LOCK_STALE）
local cache_dir_busy

local function is_own_page(name)
    return name == SINGLE_FILE or name == SINGLE_FILE .. ".tmp"
        or name:sub(1, #PAGE_PREFIX) == PAGE_PREFIX
end

local function cleanup_stale_pages(dir)
    local names = utils.readdir(dir, "files") or {}
    local now = os.time()
    -- 目录里还有其它实例在用时，不要动它们的页（即使文件 mtime 很旧）
    local busy = cache_dir_busy(dir)
    for _, name in ipairs(names) do
        local is_page = name:match("^page_%d+_.+%.bgra$") or name:match("^page_%d+%.bgra$")
            or name:match("^page_%d+_.+%.bgra%.tmp$") or name:match("^page_%d+%.bgra%.tmp$")
        if is_page and not is_own_page(name) and not busy then
            local info = utils.file_info(join(dir, name))
            if not info or (now - (info.mtime or 0)) > STALE_PAGE_AGE then
                os.remove(join(dir, name))
                dbg("清理残留临时页: %s", name)
            end
        end
    end
end

-- 缓存容量管理 -----------------------------------------------------------
--
-- 每个缓存目录的“最近访问时间”记在 <key>/last_used（epoch 秒）：命中缓存或
-- 生成完成时刷新。Windows 默认关闭 NTFS 的 last access 更新，mpv 的
-- utils.file_info 也不提供 atime，所以用自己的标记；旧缓存缺标记时退回目录 mtime。

local MB = 1024 * 1024

local function is_cache_dir(name)
    return name:match("^v%d+_") ~= nil
end

local function touch_cache(dir)
    local f = io.open(join(dir, "last_used"), "w")
    if f then
        f:write(tostring(os.time()))
        f:close()
    end
end

local function cache_used_at(dir)
    local t = tonumber(read_file(join(dir, "last_used")))
    if t then return t end
    local info = utils.file_info(dir)
    return (info and info.mtime) or 0
end

local function dir_bytes(dir)
    local total = 0
    local names = utils.readdir(dir, "files") or {}
    for _, name in ipairs(names) do
        local info = utils.file_info(join(dir, name))
        if info and info.size then total = total + info.size end
    end
    return total
end

-- 防呆：只允许删除 <root>/v<数字>_xxx 形式的缓存目录，且不能是缓存根本身
local function removable_cache_dir(dir)
    if not dir or dir == "" then return false end
    if dir == cache_root() then return false end
    local trimmed = dir:gsub("[\\/]+$", "")
    local _, name = utils.split_path(trimmed)
    return name ~= nil and name ~= "" and is_cache_dir(name)
end

local function remove_cache_dir(dir)
    if not removable_cache_dir(dir) then
        msg.warn("拒绝删除非缓存目录: " .. tostring(dir))
        return
    end
    local args
    if IS_WINDOWS then
        args = {"cmd", "/c", "rmdir", "/s", "/q", (dir:gsub("/", "\\"))}
    else
        args = {"rm", "-rf", dir}
    end
    -- 异步执行：一次清理多个目录时不会阻塞脚本线程
    mp.command_native_async({
        _name = "subprocess",
        args = args,
        playback_only = false,
        capture_stdout = false,
        capture_stderr = false,
    }, function() end)
end

-- 退出时用：同步删除并重试。mpv 退出时会杀掉异步子进程，所以不能用
-- “延迟独立进程”的方案；这里阻塞最多 ~0.8s，等被 abort 的 ffmpeg 释放句柄。
local function remove_cache_dir_sync(dir, tries)
    if not removable_cache_dir(dir) then
        msg.warn("拒绝删除非缓存目录: " .. tostring(dir))
        return false
    end
    local d = dir:gsub("/", "\\")
    local args
    if IS_WINDOWS then
        args = {"cmd", "/c", "rmdir", "/s", "/q", d}
    else
        args = {"rm", "-rf", dir}
    end
    for _ = 1, tries or 8 do
        if not utils.file_info(dir) then return true end
        mp.command_native({
            _name = "subprocess",
            args = args,
            playback_only = false,
            capture_stdout = false,
            capture_stderr = false,
        })
        if not utils.file_info(dir) then return true end
        local t0 = mp.get_time()
        while mp.get_time() - t0 < 0.1 do end   -- 等句柄释放
    end
    return not utils.file_info(dir)
end

-- 实例占用标记 -----------------------------------------------------------
--
-- 同一视频（同 key）可能被多个 mpv 实例同时使用。keep_cache=no 的实例在退出/
-- 切视频时如果直接删目录，会把另一个实例正在用的页删掉。这里用「带 pid 的
-- 心跳文件」标记占用：正在使用某个缓存目录的实例每 4 秒刷新一次
-- <key>/lock_<pid>（内容是 epoch 秒），删除前先看有没有其它实例的「新鲜」心跳。
-- 超过 15 秒没刷新视为对方已退出（崩溃/被杀），它的标记会顺手删掉。

local LOCK_PREFIX = "lock_"
local LOCK_BEAT = 4        -- 心跳间隔（秒）
local LOCK_STALE = 15      -- 这么久没心跳就算实例已退出

local heartbeat = { timer = nil, dir = nil }

local function own_lock_path(dir)
    return join(dir, LOCK_PREFIX .. tostring(PID))
end

local function write_heartbeat(dir)
    local f = io.open(own_lock_path(dir), "w")
    if f then
        f:write(tostring(os.time()))
        f:close()
    end
end

-- 启动（或切目录）心跳；同一目录重复调用是幂等的
local function start_heartbeat(dir)
    if not dir then return end
    if heartbeat.dir == dir and heartbeat.timer then return end
    local old_dir = heartbeat.dir
    if heartbeat.timer then
        heartbeat.timer:kill()
        heartbeat.timer = nil
    end
    if old_dir and old_dir ~= dir then os.remove(own_lock_path(old_dir)) end
    heartbeat.dir = dir
    write_heartbeat(dir)
    heartbeat.timer = mp.add_periodic_timer(LOCK_BEAT, function()
        if heartbeat.dir then write_heartbeat(heartbeat.dir) end
    end)
end

-- 停止心跳并删掉自己的标记（dir 缺省为当前正在用的目录）
local function stop_heartbeat(dir)
    if heartbeat.timer then
        heartbeat.timer:kill()
        heartbeat.timer = nil
    end
    local d = dir or heartbeat.dir
    heartbeat.dir = nil
    if d then os.remove(own_lock_path(d)) end
end

-- 目录是否被其它实例占用；顺带清理已过期（对方已退出）的标记
cache_dir_busy = function(dir)
    local now = os.time()
    local owners = {}
    for _, name in ipairs(utils.readdir(dir, "files") or {}) do
        local pid = tonumber(name:match("^" .. LOCK_PREFIX .. "(%d+)$"))
        if pid and pid ~= PID then
            local path = join(dir, name)
            local info = utils.file_info(path)
            local ts = tonumber(read_file(path) or "") or (info and info.mtime) or 0
            if now - ts <= LOCK_STALE then
                owners[#owners + 1] = tostring(pid)
            else
                os.remove(path)   -- 过期标记：对方已退出或崩溃
            end
        end
    end
    return #owners > 0, owners
end

-- 删除缓存目录的时机：
--   1) keep_cache=false：切视频 / 退出时删；
--   2) 本次生成没有完成（force=true）：即使 keep_cache=yes 也删，残缺缓存没有复用价值。
-- 先异步删一次；生成/解码进程刚被 abort 时文件句柄可能还没释放，
-- 1 秒后再补删一次（若该目录已被重新载入使用则不删）。
-- 目录被其它实例占用时跳过删除，交给对方退出时自己处理。
local function purge_session_cache(dir, force, sync)
    if not dir then return end
    if o.keep_cache and not force then return end
    stop_heartbeat(dir)   -- 先撤掉自己的心跳，避免自己挡住自己

    local busy, owners = cache_dir_busy(dir)
    if busy then
        dbg("不删除缓存: %s 正被其它实例使用（pid=%s），跳过删除",
            dir, table.concat(owners, ","))
        return
    end

    dbg(force and "缓存未完成: 删除 %s" or "不保留缓存: 删除 %s", dir)
    if sync then
        -- 退出时：同步删除并重试（mpv 退出会杀掉异步子进程）
        remove_cache_dir_sync(dir, 8)
        return
    end

    remove_cache_dir(dir)
    mp.add_timeout(1.0, function()
        if S.session and S.session.dir == dir then return end
        if not utils.file_info(dir) then return end
        if cache_dir_busy(dir) then return end
        remove_cache_dir(dir)
    end)
end

-- 缓存扫描节流：命中缓存时不必每次全量统计，但开始生成前必须检查。
local cache_scan = { at = -1e9 }
local CACHE_SCAN_INTERVAL = 300   -- 秒

-- 总大小达到上限后，按 last_used 从旧到新删，直到降到下限；跳过当前会话目录。
-- 返回删除的目录数与字节数。
local function evict_cache(skip_dir)
    local limit = o.cache_limit_mb * MB
    if limit <= 0 then return 0, 0 end

    local root = cache_root()
    local entries = {}
    local total = 0
    for _, name in ipairs(utils.readdir(root, "dirs") or {}) do
        if is_cache_dir(name) then
            local dir = join(root, name)
            local bytes = dir_bytes(dir)
            total = total + bytes
            entries[#entries + 1] = {
                dir = dir, bytes = bytes, used = cache_used_at(dir),
                busy = cache_dir_busy(dir),
            }
        end
    end
    if total < limit then return 0, 0 end

    table.sort(entries, function(a, b) return a.used < b.used end)

    local low = math.min(o.cache_low_mb, o.cache_limit_mb) * MB
    local removed, freed = 0, 0
    for _, e in ipairs(entries) do
        if total <= low then break end
        if e.dir == skip_dir then
            -- 当前播放的目录永远不删
        elseif e.busy then
            local _, name = utils.split_path(e.dir)
            dbg("缓存清理: 跳过正在使用的 %s", name)
        else
            remove_cache_dir(e.dir)
            local _, name = utils.split_path(e.dir)
            total = total - e.bytes
            freed = freed + e.bytes
            removed = removed + 1
            dbg("缓存清理: 删除 %s（%d MB）", name, math.floor(e.bytes / MB + 0.5))
        end
    end
    if removed > 0 then
        dbg("缓存清理完成: 剩余 %d MB", math.floor(total / MB + 0.5))
    end
    return removed, freed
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

    -- 不再同步执行 ffmpeg -version（实测首次会阻塞 ~0.7s）：
    -- 带路径的候选只检查文件存在；PATH 候选直接返回，交给实际解码验证。
    for _, cand in ipairs(ffmpeg_candidates()) do
        if cand:find("[/\\]") then
            local info = utils.file_info(cand)
            if info and info.is_file then
                dbg("使用 ffmpeg: %s", cand)
                gen.ffmpeg = cand
                return cand
            end
        else
            dbg("使用 ffmpeg: %s（PATH）", cand)
            gen.ffmpeg = cand
            return cand
        end
    end
    return nil
end

-- HDR 色调映射与生成优先级 ------------------------------------------------
--
-- HDR 片源（PQ / HLG）的编码值是 HDR 码值，直接给 swscale 会得到发灰偏淡的缩略图。
-- 两条可用链（只作用于被 select 抽中的帧，长片上额外开销 ≈1%）：
--   libplacebo：与播放器同一套库，颜色最接近；需要 Vulkan（初始化约 1s，短片上不可忽略）
--   zscale    ：纯 CPU，无设备依赖；无 gamut mapping，饱和色略偏艳
-- 两者都输出 BT.709 限幅，再交给 scale/pad 与 JPEG 编码。

local TM_PLACEBO = {
    ["bt.2390"] = "bt.2390", ["bt.2446a"] = "bt.2446a",
    ["st2094-40"] = "st2094-40", ["st2094-10"] = "st2094-10",
    spline = "spline", reinhard = "reinhard", mobius = "mobius",
    hable = "hable", gamma = "gamma", linear = "linear", clip = "clip",
}
-- zscale 的 tonemap 滤镜只支持这几种曲线
local TM_ZSCALE = {
    reinhard = "reinhard", mobius = "mobius", hable = "hable",
    clip = "clip", linear = "linear", gamma = "gamma",
}

-- 只在 gamma 为 pq/hlg 时视为 HDR。BT.2020 原色的 SDR 片源不应重新映射。
local function detect_hdr()
    local gamma = tostring(mp.get_property("video-params/gamma") or ""):lower()
    return gamma == "pq" or gamma == "hlg"
end

-- 当前播放器的色调映射曲线（参与 HDR 缓存 key，换曲线会重新生成）
local function tone_mapping_name()
    return tostring(mp.get_property("tone-mapping") or ""):lower()
end

local hdr_placebo_failed = false   -- 本次运行里 libplacebo 失败过，auto 直接用 zscale

local function hdr_backend()
    local mode = tostring(o.hdr_tonemap or "auto"):lower()
    if mode == "off" then return nil end
    if mode == "placebo" then return "placebo" end
    if mode == "zscale" then return "zscale" end
    if hdr_placebo_failed then return "zscale" end
    return "placebo"   -- auto：先试 GPU 链，失败同一会话内退到 zscale
end

-- 曲线跟随播放器设置（tone-mapping / hdr-contrast-recovery），保持预览与画面一致
local function hdr_filter_chain(session)
    if not session.hdr or not session.hdr_backend then return "" end
    local algo = tone_mapping_name()
    if session.hdr_backend == "placebo" then
        local name = TM_PLACEBO[algo] or "bt.2390"
        local cr = tonumber(mp.get_property_number("hdr-contrast-recovery") or 0) or 0
        cr = clamp(cr, 0, 3)
        return string.format(
            "libplacebo=tonemapping=%s:contrast_recovery=%s:colorspace=bt709:" ..
            "color_primaries=bt709:color_trc=bt709:range=tv,", name, fmt_num(cr))
    end
    local name = TM_ZSCALE[algo] or "hable"
    return string.format(
        "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709," ..
        "tonemap=tonemap=%s:desat=0,zscale=t=bt709:m=bt709:r=tv,", name)
end

-- 生成时降低 ffmpeg 优先级（仅 Windows）。
-- cmd 会重新解析命令行，所以参数里出现 shell 特殊字符时不用包装，直接落回普通启动。
local function wrap_priority(args)
    if not IS_WINDOWS then return args end
    local level = tostring(o.gen_priority or ""):lower()
    if level ~= "low" and level ~= "belownormal" then return args end
    for _, a in ipairs(args) do
        -- cmd 会重新解析命令行：含这些字符时放弃包装（%03d 这种单个 % 不受影响）
        if a:find("[&|<>^\"]") then return args end
    end
    local out = {"cmd", "/c", "start", "", "/b", "/" .. level, "/wait"}
    for _, a in ipairs(args) do out[#out + 1] = a end
    return out
end

-- JPEG 页 → BGRA 临时页 ---------------------------------------------------
--
-- overlay-add 只读 BGRA 文件，而缓存页是 JPEG；悬停时把当前页解码成
-- <cache>/page_<pid>_<页名>.bgra。每页一个文件、永不复写：overlay-add 读取时
-- 不会遇上“正在被覆写”或“刚被删除”的窗口（旧实现只用一个 page_<pid>.bgra，
-- 快速切页时频繁报 overlay-add 失败）。
-- 解码走异步子进程，不阻塞脚本线程；页内移动鼠标不再解码。
--
-- 返回值：
--   path            → 可以显示
--   nil, "decoding" → 解码中（保留上一张）
--   nil, "waiting"  → 目标页还没写出来（生成中，显示“生成中…”）
--   nil             → 真错误，隐藏预览

local function page_decode_args(ff, src, dest)
    return {ff, "-hide_banner", "-loglevel", "error", "-nostdin",
        "-i", src, "-frames:v", "1",
        "-f", "rawvideo", "-pix_fmt", "bgra", "-y", dest}
end

-- 完整缓存模式：直接解码到 stdout，由 Lua 收进内存（不落页文件）
local function page_decode_stdout_args(ff, src)
    return {ff, "-hide_banner", "-loglevel", "error", "-nostdin",
        "-i", src, "-frames:v", "1",
        "-f", "rawvideo", "-pix_fmt", "bgra", "pipe:1"}
end

local function page_err(fmt, ...)
    -- 生成中读到缺页是正常现象：降级为 dbg，不刷 error
    if S.ready then
        msg.error(string.format(fmt, ...))
    else
        dbg(fmt, ...)
    end
end

-- 同一页的错误只报一次，后续降为 dbg（避免每次鼠标移动都刷日志）
local function report_page_error(page, fmt, ...)
    if S.err_pages[page] then
        dbg(fmt, ...)
        return
    end
    S.err_pages[page] = true
    page_err(fmt, ...)
end

-- 页内/页间来回移动时更新使用顺序（只影响淘汰）
local function touch_page(page)
    for i = #page_io.order, 1, -1 do
        if page_io.order[i] == page then table.remove(page_io.order, i) end
    end
    page_io.order[#page_io.order + 1] = page
end

-- 淘汰最久未用的页文件，保留最近 PAGE_KEEP 张（keep 永不删）
local function trim_pages(session, keep)
    local function drop_one()
        for i = 1, #page_io.order do
            local name = page_io.order[i]
            if name ~= keep then
                table.remove(page_io.order, i)
                page_io.ready[name] = nil
                os.remove(join(session.dir, page_file(name)))
                return true
            end
        end
        return false
    end
    while #page_io.order > PAGE_KEEP and drop_one() do end
end

local function record_page(session, page, size)
    page_io.ready[page] = size
    touch_page(page)
    trim_pages(session, page)
end

-- 完整缓存后的单文件模式 ------------------------------------------------
--
-- 页 BGRA 直接解码到内存（不落页文件），悬停时只把当前图块（约 129KB）
-- 写到唯一的 page_<pid>.bgra；overlay-add 只读这个小文件，不再读整页。
local function ensure_single_page(session, meta, page)
    local expect = meta.sheet_width * meta.sheet_height * 4
    if S.page_bgra_key == page and S.page_bgra and #S.page_bgra == expect then
        return true
    end

    if page_io.pending == page or page_io.proc then
        return nil, "decoding"
    end

    local src = join(session.dir, page .. "." .. PAGE_EXT)
    if not utils.file_info(src) then
        report_page_error(page, "缺少缓存页: %s", src)
        return nil, "waiting"
    end

    if page_io.failed_page == page and mp.get_time() - page_io.failed_at < 2 then
        return nil, "decoding"
    end

    -- 快速扫动时先不起解码
    local now = mp.get_time()
    local scrubbing = (S.prev_change_at or 0) > 0
        and (now - S.prev_change_at) < SCRUB_WINDOW
    if scrubbing and (now - (S.page_change_at or 0)) < PAGE_SETTLE then
        return nil, "settling"
    end

    local ff = resolve_ffmpeg()
    if not ff then
        error_osd("进度条缩略图: 找不到 ffmpeg")
        return nil
    end

    local t0 = mp.get_time()
    local token = page_io.token
    page_io.pending = page
    page_io.active = true
    S.page_bgra = nil          -- 先释放旧页，降低内存峰值
    S.page_bgra_key = nil
    S.tile_key = nil
    page_io.proc = mp.command_native_async({
        _name = "subprocess",
        args = page_decode_stdout_args(ff, src),
        capture_stdout = true,
        capture_stderr = true,
        capture_size = expect + 4096,
        playback_only = false,
    }, function(ok, res)
        if token ~= page_io.token then return end
        page_io.proc = nil
        page_io.pending = nil
        local data = res and res.stdout
        if not ok or not res or res.status ~= 0 or not data or #data ~= expect then
            page_io.failed_page, page_io.failed_at = page, mp.get_time()
            report_page_error(page, "页解码失败: %s（%s/%d 字节）",
                tostring(res and res.stderr), data and #data or -1, expect)
            if S.hover then hide_preview() end
            return
        end
        page_io.failed_page = nil
        S.page_bgra = data
        S.page_bgra_key = page
        dbg("页解码(内存): %s.%s（%dx%d，%.0f MB，%.0f ms）",
            page, PAGE_EXT, meta.sheet_width, meta.sheet_height,
            expect / 1048576, (mp.get_time() - t0) * 1000)
        if S.hover then render_preview() end
    end)
    return nil, "decoding"
end

ensure_page_bgra = function(session, meta, cue)
    local page = cue.page

    -- 完整缓存：优先用进程内 DLL 解码（返回 {tile=路径}）
    if S.ready then
        if dll then
            local out = join(session.dir, SINGLE_FILE)
            local key = string.format("%s:%d,%d,%d,%d", page, cue.x, cue.y, cue.w, cue.h)
            if S.tile_key == key then
                local info = utils.file_info(out)
                if info and info.size == cue.w * cue.h * 4 then
                    return { tile = out }
                end
                S.tile_key = nil
            end
            local src = join(session.dir, page .. "." .. PAGE_EXT)
            if not utils.file_info(src) then
                report_page_error(page, "缺少缓存页: %s", src)
                return nil, "waiting"
            end
            local t0 = mp.get_time()
            local rc = dll.td_render_tile(src, cue.x, cue.y, cue.w, cue.h, out)
            if rc == 0 then
                S.tile_key = key
                dll_fails = 0
                dbg("页解码(DLL): %s 图块=%d,%d（%.2f ms）", page, cue.x, cue.y,
                    (mp.get_time() - t0) * 1000)
                if S.prefetch_page ~= page then
                    S.prefetch_page = page
                    prefetch_neighbors(session, page)
                end
                return { tile = out }
            end
            dll_fails = dll_fails + 1
            report_page_error(page, "DLL 解码失败 rc=%d: %s", rc, src)
            if dll_fails >= 3 and o.decoder ~= "dll" then
                dbg("thumbdec 连续失败 %d 次，回退 ffmpeg", dll_fails)
                dll = nil
                S.tile_key = nil
            end
            -- 不走 return：回退到下面的 ffmpeg 路径
        end
        local ok, why = ensure_single_page(session, meta, page)
        if not ok then return nil, why end
        return true
    end

    -- page 是 VTT 里的页名，例如 "sheet_000"
    local expect = meta.sheet_width * meta.sheet_height * 4
    local out = join(session.dir, page_file(page))

    if page_io.ready[page] == expect then
        local info = utils.file_info(out)
        if info and info.size == expect then
            touch_page(page)
            return out
        end
        page_io.ready[page] = nil   -- 记录与实际不符，重新解码
    end

    -- 该页正在解码：等回调重新渲染，避免并发写文件
    if page_io.pending == page then
        return nil, "decoding"
    end

    local src = join(session.dir, page .. "." .. PAGE_EXT)
    if not utils.file_info(src) then
        report_page_error(page, "缺少缓存页: %s", src)
        return nil, "waiting"
    end

    -- 一次只跑一个主解码进程
    if page_io.proc then return nil, "decoding" end

    -- 快速扫动进度条：不要每换一页就起 ffmpeg，等鼠标停在同一页后再解码
    local now = mp.get_time()
    local scrubbing = (S.prev_change_at or 0) > 0
        and (now - S.prev_change_at) < SCRUB_WINDOW
    if scrubbing and (now - (S.page_change_at or 0)) < PAGE_SETTLE then
        return nil, "settling"
    end

    -- 失败冷却：快速滑动时不要每次都重起 ffmpeg
    if page_io.failed_page == page and mp.get_time() - page_io.failed_at < 2 then
        return nil, "decoding"
    end

    local ff = resolve_ffmpeg()
    if not ff then
        error_osd("进度条缩略图: 找不到 ffmpeg")
        return nil
    end

    local t0 = mp.get_time()
    local token = page_io.token
    page_io.pending = page
    page_io.active = true
    page_io.proc = mp.command_native_async({
        _name = "subprocess",
        args = page_decode_args(ff, src, out),
        capture_stdout = false,
        capture_stderr = true,
        capture_size = 65536,
        playback_only = false,
    }, function(ok, res)
        if token ~= page_io.token then return end
        page_io.proc = nil
        page_io.pending = nil
        if not ok or not res or res.status ~= 0 then
            os.remove(out)
            page_io.failed_page, page_io.failed_at = page, mp.get_time()
            report_page_error(page, "页解码失败: %s", tostring(res and res.stderr))
            -- 失败时不要留上一张（否则会卡住直到鼠标离开进度条）
            if S.hover then hide_preview() end
            return
        end
        local info = utils.file_info(out)
        if not info or info.size ~= expect then
            os.remove(out)
            page_io.failed_page, page_io.failed_at = page, mp.get_time()
            report_page_error(page, "页解码尺寸不正确: %s（期望 %d）",
                tostring(info and info.size), expect)
            if S.hover then hide_preview() end
            return
        end

        page_io.failed_page = nil
        record_page(session, page, expect)
        dbg("页解码: %s.%s -> %s（%dx%d，%.0f ms）",
            page, PAGE_EXT, page_file(page), meta.sheet_width, meta.sheet_height,
            (mp.get_time() - t0) * 1000)
        -- 解码期间鼠标可能已换页：重新渲染一次
        if S.hover then render_preview() end
    end)
    return nil, "decoding"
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
        out[#out + 1] = string.format("sheet_%03d.%s#xywh=%d,%d,%d,%d",
            page, PAGE_EXT, col * tw, row * th, tw, th)
        out[#out + 1] = ""
    end

    return table.concat(out, "\n")
end

local function meta_text(session, pages, frames)
    return table.concat({
        "version=" .. CACHE_VERSION,
        "key=" .. session.key,
        "page_format=jpeg",
        "interval=" .. fmt_num(session.interval),
        "thumb_width=" .. session.tw,
        "thumb_height=" .. session.th,
        "cols=" .. o.cols,
        "rows=" .. o.rows,
        "jpeg_quality=" .. o.jpeg_quality,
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
    S.last_waiting = nil
    gen.failed_key = nil
    -- 进入完整缓存：清掉生成期遗留的多页临时文件，改用单文件
    cancel_page_io()
    remove_page_files(session.dir)
    start_heartbeat(session.dir)   -- 标记本实例正在使用这个缓存目录
    touch_cache(session.dir)
    cleanup_stale_pages(session.dir)
    if mp.get_time() - cache_scan.at > CACHE_SCAN_INTERVAL then
        cache_scan.at = mp.get_time()
        evict_cache(session.dir)
    end
    dbg("已就绪: %s（%d 条 cue，每页 %dx%d%s）", session.dir, #cues,
        meta.thumb_width, meta.thumb_height,
        meta.page_format == "jpeg" and "，JPEG 页" or "")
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
    if meta.page_format ~= "jpeg" then return nil end
    if not meta.sheet_width or not meta.sheet_height or not meta.thumb_width or not meta.pages then
        return nil
    end

    local vtt = read_file(join(session.dir, "thumbs.vtt"))
    if not vtt then return nil end

    local cues = parse_vtt(vtt)
    if #cues == 0 then return nil end

    -- 一次 readdir 建名字集合，避免逐页 file_info（88 页也只是 1 次目录读）
    local present = {}
    for _, name in ipairs(utils.readdir(session.dir, "files") or {}) do
        present[name] = true
    end
    for i = 0, meta.pages - 1 do
        if not present[string.format("sheet_%03d.%s", i, PAGE_EXT)] then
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
    os.remove(join(dir, SINGLE_FILE))
    local names = utils.readdir(dir, "files") or {}
    local plen = #PAGE_PREFIX
    for _, name in ipairs(names) do
        if name:match("^sheet_%d+%.jpg$") or name:match("^sheet_%d+%.bgra$")
            or (name:sub(1, plen) == PAGE_PREFIX and name:sub(-5) == ".bgra") then
            os.remove(join(dir, name))
        end
    end
    page_io.ready = {}
    page_io.order = {}
    -- 其它实例的临时页只在明显过期时删，避免误删正在播放的那个
    cleanup_stale_pages(dir)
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
        local txt = read_tail(path, 4096)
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

-- 生成与激活共用的 meta（生成中 pages/frames 为 nil）
local function build_meta(session, pages, frames)
    return {
        version = CACHE_VERSION,
        key = session.key,
        page_format = "jpeg",
        interval = session.interval,
        thumb_width = session.tw,
        thumb_height = session.th,
        cols = o.cols,
        rows = o.rows,
        jpeg_quality = o.jpeg_quality,
        per_sheet = o.cols * o.rows,
        sheet_width = o.cols * session.tw,
        sheet_height = o.rows * session.th,
        pages = pages,
        frames = frames,
        duration = session.duration,
    }
end

generate = function(session, force)
    if gen.proc then return end
    -- 刚失败过：冷却窗口内不再自动重试（reload 用 force=true 绕过）
    if not force and gen.failed_key == session.key
        and mp.get_time() - gen.failed_at < RETRY_COOLDOWN then
        return
    end

    S.gen_started = true   -- 本次会话尝试过生成；未完成时切文件/退出会删目录

    local ff = resolve_ffmpeg()
    if not ff then
        msg.error("找不到 ffmpeg，请把 ffmpeg 放到 mpv.exe 同目录，或在 thumbpreview.conf 里设置 ffmpeg=")
        error_osd("进度条缩略图: 找不到 ffmpeg")
        mark_failed(session)
        return
    end

    if not mkdir_p(session.dir) then
        msg.error("无法创建缓存目录: " .. tostring(session.dir))
        error_osd("进度条缩略图: 无法创建缓存目录")
        mark_failed(session)
        return
    end

    -- 复用的缓存目录里可能留有上次中断的结果，开新任务前先清干净
    clean_session_dir(session.dir)
    release_all_pages(session.dir)   -- 旧页已删，进行中的解码作废
    start_heartbeat(session.dir)     -- 生成期间也占用这个目录

    -- 生成中就能预览：先放一份“参数已知”的 meta（页尺寸/网格），
    -- 此时 S.ready 仍为 false，VTT 也没有，render_preview 会按 interval 估算。
    S.cues = nil
    S.ready = false
    S.meta = build_meta(session)

    -- 写新缓存前先按上限清理一次旧缓存（跳过本视频目录）
    cache_scan.at = mp.get_time()
    evict_cache(session.dir)

    gen.token = gen.token + 1
    local token = gen.token

    local t_start = mp.get_time()

    local raw_pat = join(session.dir, "sheet_%03d." .. PAGE_EXT)
    local prog_file = join(session.dir, "progress.txt")

    local scale_pad = string.format(
        "scale=%d:%d:force_original_aspect_ratio=decrease:force_divisible_by=2," ..
        "pad=%d:%d:(ow-iw)/2:(oh-ih)/2,setsar=1",
        session.tw, session.th, session.tw, session.th)

    -- 一次 ffmpeg 完成：抽帧 -> 缩放/补边 -> 拼图 -> JPEG 页
    --
    -- 用 select 而不是 fps：fps（round=near）会整体推迟采样点，
    -- 实测 interval=5 时输出 “t=5” 实际取到 7.4s 的帧。
    -- showinfo 放在 scale/pad 之后：此时 Dolby Vision 等 side data 已被丢弃，
    -- 日志很小，能直接拿真实时间戳写 VTT。
    -- tile 之后才转 yuvj422p：4:2:2 只约束宽度为偶数，允许单张高度为奇数
    -- （240×135 可以直接保留）；换成 4:2:0 会把奇数高度静默裁掉，
    -- 导致页尺寸与 meta/VTT 对不上。
    -- HDR 片源先做色调映射（只作用于 select 选中的帧），再缩放/补边
    local hdr_chain = hdr_filter_chain(session)

    local vf = string.format(
        "select='isnan(prev_selected_t)+gte(t-prev_selected_t,%s)',%s%s," ..
        "showinfo,tile=%dx%d:padding=0:margin=0,format=yuvj422p",
        fmt_num(session.interval), hdr_chain, scale_pad, o.cols, o.rows)

    local args = {ff, "-hide_banner", "-nostdin", "-nostats",
        "-loglevel", "info", "-progress", prog_file}
    if session.hdr_backend == "placebo" then
        -- libplacebo 滤镜需要显式提供 Vulkan 设备
        for _, a in ipairs({"-init_hw_device", "vulkan=vk",
            "-filter_hw_device", "vk"}) do
            args[#args + 1] = a
        end
    end
    if o.fast_decode then
        -- -skip_loop_filter 是解码器选项，必须放在 -i 之前；240px 输出下去块
        -- 效应基本被缩放平均掉（实测 300s/1080p HEVC 10bit 生成快约 12%）
        for _, a in ipairs({"-skip_loop_filter", "all", "-sws_flags", "fast_bilinear"}) do
            args[#args + 1] = a
        end
    end
    for _, a in ipairs({"-i", session.path, "-map", "0:V:0", "-vf", vf,
        "-fps_mode", "passthrough", "-f", "image2",
        "-c:v", "mjpeg", "-q:v", tostring(o.jpeg_quality),
        "-start_number", "0", "-y", raw_pat}) do
        args[#args + 1] = a
    end

    local function fail(text, result)
        stop_progress()
        os.remove(prog_file)
        mark_failed(session)
        local err = result and result.stderr or ""
        msg.error(string.format("%s（已耗时 %.2fs）\n%s", text, mp.get_time() - t_start,
            tostring(err):sub(-1200)))
        error_osd("进度条缩略图生成失败，详见日志")
    end

    if o.show_status then
        mp.osd_message("正在生成进度条缩略图…", 3)
    end
    start_progress(session, prog_file)
    args = wrap_priority(args)
    dbg("ffmpeg 抽帧: %s", table.concat(args, " "))

    -- libplacebo 不可用（无 Vulkan / 驱动问题 / 其它任意失败）时，同一会话内改用 zscale 重试一次。
    -- 注：包装优先级后 status 是 cmd 的退出码，失败通常表现为“抽不到帧”。
    local function try_hdr_fallback(reason)
        if not session.hdr or session.hdr_backend ~= "placebo" then return false end
        if tostring(o.hdr_tonemap or "auto"):lower() ~= "auto" then return false end
        if session.hdr_retried then return false end
        session.hdr_retried = true
        session.hdr_backend = "zscale"
        hdr_placebo_failed = true   -- 后续 HDR 片源直接用 zscale，不再白付一次失败
        stop_progress()
        os.remove(prog_file)
        dbg("HDR 色调映射：libplacebo 失败（%s），回退 zscale 重试", tostring(reason))
        generate(session, true)
        return true
    end

    run_ffmpeg(args, token, function(ok, res)
        if not ok then
            if try_hdr_fallback("status=" .. tostring(res and res.status)) then return end
            return fail("ffmpeg 抽帧失败 (status=" .. tostring(res and res.status) .. ")", res)
        end

        local times = parse_showinfo(res and res.stderr or "")
        if #times == 0 then
            if try_hdr_fallback("没有抽到帧") then return end
            return fail("无法从 ffmpeg 输出中解析抽帧时间戳", res)
        end

        local n = #times
        local per_sheet = o.cols * o.rows
        local pages = math.ceil(n / per_sheet)
        local sheet_w = o.cols * session.tw
        local sheet_h = o.rows * session.th
        local elapsed = mp.get_time() - t_start
        dbg("抽帧/拼图完成: %d 帧 -> %d 页（耗时 %.2fs，解码速率 %.2fx 实时，单页 %dx%d）",
            n, pages, elapsed, elapsed > 0 and session.duration / elapsed or 0,
            sheet_w, sheet_h)

        for i = 0, pages - 1 do
            local raw = utils.file_info(join(session.dir,
                string.format("sheet_%03d.%s", i, PAGE_EXT)))
            if not raw or raw.size == 0 then
                return fail("生成的预览页缺失或为空: page " .. i, res)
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

        local meta = build_meta(session, pages, n)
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

local function reset_state(keep_dir)
    gen.token = gen.token + 1
    stop_progress()
    if gen.proc then
        mp.abort_async_command(gen.proc)
        gen.proc = nil
    end
    hide_preview()
    release_all_pages()   -- 悬停临时页不属于缓存，切文件时删掉
    if dll then dll.td_clear() end   -- 释放 DLL 内的页缓存
    stop_heartbeat()
    local dir = S.session and S.session.dir
    if dir and not keep_dir then
        -- keep_cache=false，或本次生成本来就没跑完：都删掉残缺目录
        purge_session_cache(dir, S.gen_started and not S.ready)
    end
    S.gen_started = false
    S.session = nil
    S.meta = nil
    S.cues = nil
    S.ready = false
    S.hover = nil
    S.sig = nil
    S.last_cue = nil
    S.last_waiting = nil
    S.page_key = nil
    S.page_change_at = 0
    S.prev_change_at = 0
    S.tile_key = nil
    S.prefetch_page = nil
    S.page_bgra = nil
    S.page_bgra_key = nil
    S.err_pages = {}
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

    -- HDR 色调映射：只对 PQ/HLG 生效，且参与缓存 key（旧的灰度缓存不能复用）
    local hdr = detect_hdr()
    local backend = hdr and hdr_backend() or nil
    hdr = backend ~= nil

    dbg("会话: duration=%ss interval=%ss 预计 %d 张, 单张 %dx%d（%s 英寸宽）%s",
        fmt_num(duration), fmt_num(interval), math.floor(duration / interval) + 1,
        tw, th, fmt_num(tw / PX_PER_INCH),
        hdr and string.format("，HDR 色调映射 %s", backend) or "")

    local key_src = table.concat({
        CACHE_VERSION, path, tostring(info.size or 0), tostring(info.mtime or 0),
        fmt_num(interval), tw, th, o.cols, o.rows,
    }, "|")
    -- 非默认画质才写进 key：默认值保持旧 key，不必重建已有缓存
    if o.jpeg_quality ~= PAGE_QUALITY then
        key_src = key_src .. "|q" .. o.jpeg_quality
    end
    -- 只让 HDR 片源换 key：SDR 的旧缓存继续有效。曲线也进 key（换 tone-mapping 后重生）。
    if hdr then
        key_src = key_src .. "|hdr=tm1:" .. tone_mapping_name()
    end
    local key = string.format("v%d_%s", CACHE_VERSION, cache_hash(key_src))

    return {
        path = path,
        key = key,
        dir = utils.join_path(cache_root(), key),
        duration = duration,
        tw = tw,
        th = th,
        interval = interval,
        hdr = hdr,
        hdr_backend = backend,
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
    release_all_pages()
end)
mp.register_event("shutdown", function()
    gen.token = gen.token + 1
    stop_progress()
    if gen.proc then mp.abort_async_command(gen.proc) end
    hide_preview()
    release_all_pages()   -- 退出时清掉悬停临时页，缓存目录里只留 JPEG 页
    if dll then dll.td_clear() end
    stop_heartbeat()
    if S.session then
        -- keep_cache=false，或本次生成未完成：退出时同步删除（带重试）
        purge_session_cache(S.session.dir, S.gen_started and not S.ready, true)
    end
end)

mp.observe_property("mouse-pos", "native", function(_, mouse)
    if mouse and mouse.hover == false then
        -- 鼠标离开窗口
        S.hover = nil
        leave_preview()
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
    -- 重建会复用同一个缓存目录，交给 generate 里的 clean_session_dir 清，
    -- 不能在这里异步删目录（会与新的生成进程竞争）。
    reset_state(true)
    S.session = session
    generate(session, true)   -- reload：强制重试，忽略失败冷却
end)

mp.register_script_message("thumbpreview-toggle", function()
    o.enabled = not o.enabled
    if not o.enabled then
        S.hover = nil
        hide_preview()
        release_all_pages()
    else
        ensure_generated()
        update_hover()
    end
    mp.osd_message(o.enabled and "进度条缩略图: 开" or "进度条缩略图: 关", 1)
end)

-- 解析 yes/no/toggle（无参数视为 toggle）；参数非法返回 nil
local function parse_toggle(arg, current)
    local v = tostring(arg or "toggle"):lower()
    if v == "yes" or v == "on" or v == "1" then return true end
    if v == "no" or v == "off" or v == "0" then return false end
    if v == "toggle" or v == "" then return not current end
    return nil
end

-- 只开关“悬停时显示图块”：生成/缓存/手动预览（thumbpreview-preview）都不受影响
mp.register_script_message("thumbpreview-hover", function(arg)
    local value = parse_toggle(arg, o.hover_preview)
    if value == nil then
        mp.osd_message("用法: script-message thumbpreview-hover [yes|no|toggle]", 3)
        return
    end
    o.hover_preview = value
    if value then
        update_hover()
    else
        S.hover = nil
        hide_preview()
        release_all_pages()   -- 立即删临时页，不留在磁盘上
    end
    mp.osd_message(value and "悬停缩略图: 开" or "悬停缩略图: 关", 1)
end)

-- 只开关“生成中预览”：关闭后要等整部视频生成完成才显示（保留悬停位置，完成后自动出现）
mp.register_script_message("thumbpreview-generating", function(arg)
    local value = parse_toggle(arg, o.preview_while_generating)
    if value == nil then
        mp.osd_message("用法: script-message thumbpreview-generating [yes|no|toggle]", 3)
        return
    end
    o.preview_while_generating = value
    if value then
        update_hover()
    else
        hide_preview()        -- 立即收起生成中正在显示的页
        release_all_pages()
    end
    mp.osd_message(value and "生成中预览: 开" or "生成中预览: 关", 1)
end)

mp.register_script_message("thumbpreview-interval", function(sec)
    local v = tonumber(sec)
    if not v or v <= 0 then
        mp.osd_message("用法: script-message thumbpreview-interval <秒>", 3)
        return
    end
    if not o.enabled then
        o.interval = math.max(0.25, v)
        mp.osd_message("缩略图已关闭（Alt+t 开启后再改间隔）", 2)
        return
    end
    o.interval = math.max(0.25, v)
    -- 间隔变了就是另一套缓存，重新计算会话并走缓存/生成流程
    local session = prepare_session()
    local old_dir = S.session and S.session.dir
    -- 新会话目录与旧的相同（间隔没变）时不能异步删目录，否则会和新的生成进程竞争
    reset_state(session ~= nil and old_dir == session.dir)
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
    leave_preview()
end)

mp.register_script_message("thumbpreview-version", function()
    local text = string.format("thumbpreview %s（CACHE_VERSION=%d，解码器=%s）",
        VERSION, CACHE_VERSION, dll and "thumbdec DLL" or "ffmpeg")
    mp.osd_message(text, 2)
    msg.warn(text)
end)

mp.register_script_message("thumbpreview-cache-clean", function()
    cache_scan.at = mp.get_time()
    local removed, freed = evict_cache(nil)
    mp.osd_message(string.format("缩略图缓存: 清理 %d 个目录（约 %d MB）",
        removed, math.floor((freed or 0) / MB + 0.5)), 2)
end)
