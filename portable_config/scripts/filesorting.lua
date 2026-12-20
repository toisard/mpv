-- 目录排序脚本（精简版，参考 TheAMM/mpv_sort_script）
--
-- 用法：在目录路径前加 sort: 前缀（或直接打开目录，默认同样按配置排序）
--   mpv sort:.                 # 按配置默认方式（默认名称）排序
--   mpv .                      # 直接打开普通目录：always_sort=yes 时也排序
--   mpv sort-name:.            # 按名称
--   mpv sort-created:.         # 按创建时间（Windows ctime；其他平台回退 mtime）
--   mpv sort-modified:.        # 按修改时间（mtime）
--   mpv sort-size:.            # 按大小
--   mpv sort-name-:.           # 末尾 - 表示倒序；+ 表示正序
--
-- 配置：portable_config/script-opts/filesorting.conf

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local mp_options = require "mp.options"

local options = {
    enabled = "yes", -- 总开关
    default_sort = "name", -- name / created / modified / size
    descending = false,
    always_sort = "yes", -- 直接打开普通目录时是否也按配置排序
    sort_playlist = "yes", -- 打开单个文件自动生成同目录播放列表时，重排播放列表
}
mp_options.read_options(options, "filesorting")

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

local sort_enabled = to_bool(options.enabled, true)
local playlist_sort_enabled = sort_enabled and to_bool(options.sort_playlist, true)

local DEFAULT_SORT = "name"
local VALID_SORT = { name = true, created = true, modified = true, size = true }

-- Windows 下 utils.file_info 的 ctime 等同 mtime，用 Win32 API 取真正的创建时间
local ffi_get_creation = nil
do
    local ok, ffi = pcall(require, "ffi")
    if ok and ffi.os == "Windows" then
        pcall(ffi.cdef, [[
            typedef struct { uint32_t dwLowDateTime; uint32_t dwHighDateTime; } FILETIME;
            typedef struct {
                uint32_t dwFileAttributes;
                FILETIME ftCreationTime;
                FILETIME ftLastAccessTime;
                FILETIME ftLastWriteTime;
                uint32_t nFileSizeHigh;
                uint32_t nFileSizeLow;
            } WIN32_FILE_ATTRIBUTE_DATA;
            int GetFileAttributesExW(const uint16_t *lpFileName, int fInfoLevelId,
                                     WIN32_FILE_ATTRIBUTE_DATA *lpFileInformation);
            int MultiByteToWideChar(unsigned int CodePage, unsigned long dwFlags,
                                    const char *lpMultiByteStr, int cbMultiByte,
                                    uint16_t *lpWideCharStr, int cchWideChar);
        ]])
        local ok2, k32 = pcall(ffi.load, "kernel32")
        if not ok2 then
            ok2, k32 = pcall(ffi.load, "kernel32.dll")
        end
        if ok2 then
            ffi_get_creation = function(path)
                local n = #path
                local wbuf = ffi.new("uint16_t[?]", n + 1)
                local wlen = k32.MultiByteToWideChar(65001, 0, path, n, wbuf, n + 1)
                if wlen <= 0 then
                    return nil
                end
                local data = ffi.new("WIN32_FILE_ATTRIBUTE_DATA")
                if k32.GetFileAttributesExW(wbuf, 0, data) == 0 then
                    return nil
                end
                local ft = data.ftCreationTime
                return tonumber(ft.dwHighDateTime) * 4294967296 + tonumber(ft.dwLowDateTime)
            end
        end
    end
end

local sort_key = tostring(options.default_sort or DEFAULT_SORT):lower()
if not VALID_SORT[sort_key] then
    msg.warn(string.format("filesorting.conf: 无效的 default_sort=%q，使用 name", tostring(options.default_sort)))
    sort_key = DEFAULT_SORT
end
local default_descending = to_bool(options.descending, false)

-- 视为媒体文件的后缀（与参考脚本的基础列表一致，并补充常见格式）
local EXTENSIONS = {}
for _, ext in ipairs({
    "mkv", "avi", "mp4", "ogv", "webm", "rmvb", "flv", "wmv", "mpeg", "mpg",
    "m4v", "3gp", "mov", "ts", "m2ts", "mts", "vob",
    "mp3", "wav", "ogm", "flac", "m4a", "wma", "ogg", "opus", "aac", "ape",
    "jpg", "jpeg", "png", "bmp", "gif", "webp",
}) do
    EXTENSIONS[ext] = true
end

local function basename(path)
    local _, name = utils.split_path(path)
    return name
end

local function join_path(a, b)
    return utils.join_path(a, b)
end

local function expand_home(path)
    if path == "~" or path:match("^~[/\\]") then
        local home = os.getenv("USERPROFILE") or os.getenv("HOME")
        if home then
            return home .. path:sub(2)
        end
    end
    return path
end

local function abspath(path)
    path = expand_home(path)
    if path:match("^%a:[/\\]") or path:match("^[/\\]") then
        return path
    end
    local cwd = mp.get_property("working-directory") or "."
    return join_path(cwd, path)
end

-- 自然排序比较（数字按数值大小比较）：返回 a < b
local function natural_less(a, b)
    local x, y = a:lower(), b:lower()
    local i, j = 1, 1
    while i <= #x and j <= #y do
        local cx, cy = x:sub(i, i), y:sub(j, j)
        local dx, dy = cx:match("%d"), cy:match("%d")
        if dx and dy then
            local si, sj = i, j
            while i <= #x and x:sub(i, i):match("%d") do i = i + 1 end
            while j <= #y and y:sub(j, j):match("%d") do j = j + 1 end
            local nx = tonumber(x:sub(si, i - 1)) or 0
            local ny = tonumber(y:sub(sj, j - 1)) or 0
            if nx ~= ny then
                return nx < ny
            end
            local lx, ly = i - si, j - sj
            if lx ~= ly then
                return lx < ly
            end
        else
            if cx ~= cy then
                return cx < cy
            end
            i, j = i + 1, j + 1
        end
    end
    if i <= #x then return false end
    if j <= #y then return true end
    return a < b
end

local function parse_sort_path(path)
    local prefix, real_path
    local start_prefix, start_rest = path:match("^(/?sort[^:]*):(.+)$")
    if start_prefix then
        prefix, real_path = start_prefix .. ":", abspath(start_rest)
    else
        -- Windows/相对路径下 mpv 可能先把当前目录拼到前面：
        -- C:\cwd\sort:.test\dir
        local parent, comp_prefix, rest = path:match("^(.*[/\\])(sort[^:]*):(.+)$")
        if comp_prefix then
            prefix = comp_prefix .. ":"
            if rest:match("^%a:[/\\]") or rest:match("^[/\\]") then
                real_path = rest
            else
                real_path = join_path(parent, rest)
            end
        else
            -- 普通路径：不强制排序，返回 nil 表示“没有显式 sort: 前缀”
            return nil
        end
    end

    local key, descending = sort_key, default_descending
    local spec = prefix:match("^/?sort%-(.-):$")
    if spec then
        if spec:sub(-1) == "-" then
            descending = true
            spec = spec:sub(1, -2)
        elseif spec:sub(-1) == "+" then
            descending = false
            spec = spec:sub(1, -2)
        end
        spec = spec:lower()
        if VALID_SORT[spec] then
            key = spec
        else
            msg.warn(string.format("sort: 无效的排序方式 %q，使用默认 %s", spec, sort_key))
        end
    end
    return prefix, real_path, key, descending
end

local function get_entries(dir_path)
    local files = {}
    for _, name in ipairs(utils.readdir(dir_path, "files") or {}) do
        local ext = name:match("%.([^%.]+)$")
        if ext and EXTENSIONS[ext:lower()] then
            files[#files + 1] = join_path(dir_path, name)
        end
    end
    local dirs = {}
    for _, name in ipairs(utils.readdir(dir_path, "dirs") or {}) do
        dirs[#dirs + 1] = join_path(dir_path, name)
    end
    return files, dirs
end

local function make_comparator(key, descending)
    local infos = {}
    local function get_info(path)
        local info = infos[path]
        if not info then
            info = utils.file_info(path) or {}
            if ffi_get_creation then
                info._ctime = ffi_get_creation(path)
            end
            infos[path] = info
        end
        return info
    end

    local function less(a, b)
        local na, nb = basename(a), basename(b)
        if key == "created" then
            local ia, ib = get_info(a), get_info(b)
            local ta = ia._ctime or ia.ctime or ia.mtime or 0
            local tb = ib._ctime or ib.ctime or ib.mtime or 0
            if ta ~= tb then
                return ta < tb
            end
        elseif key == "modified" then
            local ia, ib = get_info(a), get_info(b)
            local ta = ia.mtime or 0
            local tb = ib.mtime or 0
            if ta ~= tb then
                return ta < tb
            end
        elseif key == "size" then
            local ia, ib = get_info(a), get_info(b)
            local sa, sb = ia.size or 0, ib.size or 0
            if sa ~= sb then
                return sa < sb
            end
        end
        -- 同值或按名称排序：自然名称比较，最后用完整路径兜底保证严格全序
        if natural_less(na, nb) then
            return true
        end
        if natural_less(nb, na) then
            return false
        end
        return a < b
    end

    return function(a, b)
        if descending then
            return less(b, a)
        end
        return less(a, b)
    end
end

local function build_directory_playlist(real_path, prefix, key, descending)
    local info = utils.file_info(real_path)
    if not info or not info.is_dir then
        return nil
    end
    local files, dirs = get_entries(real_path)
    local cmp = make_comparator(key, descending)
    table.sort(files, cmp)
    -- 子目录保持名称升序，并以相同的 sort 前缀写入播放列表，进入子目录时继续排序
    table.sort(dirs, make_comparator("name", false))

    local lines = { "#EXTM3U" }
    for _, entry in ipairs(files) do
        lines[#lines + 1] = "#EXTINF:0," .. basename(entry)
        lines[#lines + 1] = entry
    end
    for _, entry in ipairs(dirs) do
        lines[#lines + 1] = "#EXTINF:0," .. basename(entry)
        lines[#lines + 1] = prefix .. entry
    end

    msg.verbose(string.format("sort: %s (%s%s) files=%d dirs=%d",
        real_path, key, descending and " desc" or "", #files, #dirs))
    return "memory://" .. table.concat(lines, "\n")
end

local explicit_sort_pending = false

mp.add_hook("on_load", 50, function()
    if not sort_enabled then
        return
    end
    local path = mp.get_property_native("path")
    msg.verbose("sort hook: path=" .. tostring(path))
    if type(path) ~= "string" then
        return
    end

    local prefix, real_path, key, descending = parse_sort_path(path)
    if prefix then
        local data = build_directory_playlist(real_path, prefix, key, descending)
        if data then
            explicit_sort_pending = true
            mp.set_property_native("stream-open-filename", data)
            mp.set_property_native("file-local-options/load-unsafe-playlists", true)
        end
        return
    end

    -- 没有 sort: 前缀
    local info0 = utils.file_info(path)
    if info0 and info0.is_dir then
        if options.always_sort == false or tostring(options.always_sort):lower() == "no" then
            return
        end
        local data = build_directory_playlist(abspath(path),
            tostring(options.sort_prefix or "sort:"), sort_key, default_descending)
        if data then
            explicit_sort_pending = true
            mp.set_property_native("stream-open-filename", data)
            mp.set_property_native("file-local-options/load-unsafe-playlists", true)
        end
        return
    end

    -- 普通文件：若 mpv 会自动将同目录其他文件加入播放列表，则在 file-loaded 后重排
    return
end)

-- 播放单个文件时 mpv 通过 autocreate-playlist 把同目录其他文件自动加入播放列表，
-- 此过程不经过 on_load；在 file-loaded 时用 playlist-move 原地重排（不重载文件、不动当前播放项）。
local function playlist_file_name(fn)
    if type(fn) ~= "string" or fn == "" then
        return nil
    end
    if fn:find("://") then
        return nil
    end
    return fn
end

local function sort_autocreated_playlist()
    if not playlist_sort_enabled then
        return
    end
    -- 如果本次播放是 sort-xxx: 显式前缀或直接打开的目录播放列表，
    -- 已经按指定/配置方式排好序，不要再被这里的自动重排覆盖。
    -- 显式排序的目录播放列表里首个预加载文件也会触发 file-loaded，
    -- 所以这里只在检测到“真正由 autocreate-playlist 生成的同目录列表”时才重排；
    -- 而目录路径生成的 memory:// 播放列表条目中也包含路径分隔相同，难以区分，
    -- 因此用 stream-open-filename 标记：on_load 处理过显式排序时置位，
    -- 自动重排执行一次后清除。
    if explicit_sort_pending then
        explicit_sort_pending = false
        return
    end
    local pl = mp.get_property_native("playlist") or {}
    if #pl < 2 then
        return
    end
    local cur = mp.get_property_native("playlist-current-pos")
    if type(cur) ~= "number" or cur < 0 or cur >= #pl then
        return
    end
    local cur_entry = pl[cur + 1]
    local cur_fn = cur_entry and playlist_file_name(cur_entry.filename)
    if not cur_fn then
        return
    end

    -- 仅处理 mpv 自动生成的同目录播放列表：所有条目都是同一目录下的普通文件。
    -- 显式指定的多文件/播放列表文件不重排（也避免对非自动生成的播放列表误操作）。
    local dir_cur = utils.split_path(cur_fn)
    if not dir_cur or dir_cur == "" then
        return
    end
    local order = {}
    local index_of = {}
    for i, e in ipairs(pl) do
        local fn = e and playlist_file_name(e.filename)
        if not fn then
            return
        end
        local info = utils.file_info(fn)
        if not info or not info.is_file then
            return
        end
        if utils.split_path(fn) ~= dir_cur then
            return
        end
        order[#order + 1] = fn
        index_of[fn] = i - 1
    end
    if #order ~= #pl then
        return
    end

    local cmp = make_comparator(sort_key, default_descending)
    table.sort(order, cmp)

    -- 将播放列表原地调整为排序后的顺序，当前播放项保持不变
    for target = 0, #order - 1 do
        local want = order[target + 1]
        local at = index_of[want]
        if at ~= target then
            local ok, err = pcall(function()
                mp.commandv("playlist-move", at, target)
            end)
            if not ok then
                msg.warn("sort: playlist-move failed: " .. tostring(err))
                return
            end
            -- 更新本地索引：at 项移到 target，[target, at) 整体后移一位
            for fn, idx in pairs(index_of) do
                if idx == at then
                    index_of[fn] = target
                elseif idx >= target and idx < at then
                    index_of[fn] = idx + 1
                end
            end
        end
    end
    msg.verbose(string.format("sort: reordered autocreate playlist (%s%s) files=%d cur=%d",
        sort_key, default_descending and " desc" or "", #order, cur))
end

mp.register_event("file-loaded", function()
    -- 等待 mpv 完成同目录自动播放列表构建后再重排
    mp.add_timeout(0.05, sort_autocreated_playlist)
end)
