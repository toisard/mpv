"use strict";
var __assign = (this && this.__assign) || function () {
    __assign = Object.assign || function(t) {
        for (var s, i = 1, n = arguments.length; i < n; i++) {
            s = arguments[i];
            for (var p in s) if (Object.prototype.hasOwnProperty.call(s, p))
                t[p] = s[p];
        }
        return t;
    };
    return __assign.apply(this, arguments);
};
var webTorrentRunning = false;
// 缓存 Node 脚本路径（首次解析需要同步运行 node realpath，切换实例时无需重复执行）
var cachedNodeScriptPath = null;
// 当前 Node 子进程句柄（mp.command_native_async 返回值，用于中止旧实例）
var subprocessAbort = null;
// 切换目标：旧实例退出后要启动的新 URL（null 表示无待切换目标）
var pendingUrl = null;
var active = false;
var initialyActive = false;
var overlayText = '';
// 文件列表（所有文件 + 各自下载进度），浮层激活时附在信息下方
var filesText = '';
var playlist = [];
// 播放列表是否已经打开（避免 idle 重入时重复 loadfile 追加）
var playlistOpened = false;
// idle 重播的定时器（去抖：多次 idle 变化只保留一个）
var idleOpenTimer = null;
// 字幕：媒体 URL -> [{ url, name }]；已添加过的字幕按当前播放 URL 记录，避免重复 sub-add
var subsByMedia = {};
var subsAdded = {};
// 音轨：媒体 URL -> [{ url, name }]；已添加过的音轨按当前播放 URL 记录，避免重复 audio-add
var audiosByMedia = {};
var audiosAdded = {};
// 中文语言标记（按文件名推断的 lang 或标题分词匹配）
// 可在 webtorrent.conf 中用 sub_lang_tokens 覆盖（逗号分隔，可为空）
var subLangTokens = [];
// Sync with options in webtorrent.node.ts
var options = {
    path: './',
    maxConns: 100,
    port: 8888,
    utp: true,
    dht: true,
    lsd: true,
    downloadLimit: -1,
    uploadLimit: -1,
    // Text style. from stats.lua
    font: 'sans',
    font_mono: 'monospace',
    font_size: 8,
    font_color: 'FFFFFF',
    border_size: 0.8,
    border_color: '262626',
    shadow_x_offset: 0.0,
    shadow_y_offset: 0.0,
    shadow_color: '000000',
    alpha: '11',
    // Node
    node_path: '~~/../node/node.exe',
    // .torrent 缓存目录（~~ 为 portable_config）
    torrent_path: '~~/cache/.torrent',
    // 额外 tracker（逗号或换行分隔）与 tracker 列表 URL（逗号或换行分隔）
    trackers: '',
    tracker_lists: '',
    // 字幕：优先选中的语言标记（逗号分隔）；留空则不自动优先选中字幕
    sub_lang_tokens: 'zh,zho,chi,chs,cht,zh-cn,zh-tw,zh-hans,zh-hant,cn,sc,tc,chinese,中文,简体,繁体'
};
mp.options.read_options(options);
subLangTokens = String(options.sub_lang_tokens || '').split(/[\r\n,]+/).map(function (s) { return s.trim().toLowerCase(); }).filter(function (s) { return s.length > 0; });
options.path = mp.command_native(['expand-path', options.path], "");
// 便携 Node：展开 ~~ 路径（未含 ~ 时保持原意，如 PATH 中的 node）
if (/^~/.test(options.node_path)) {
    options.node_path = mp.command_native(['expand-path', options.node_path], options.node_path);
}
if (options.torrent_path && /^~/.test(options.torrent_path)) {
    options.torrent_path = mp.command_native(['expand-path', options.torrent_path], options.torrent_path);
}
function keyPressHandler() {
    if (active || initialyActive) {
        clearOverlay();
    }
    else {
        showOverlay();
    }
}
function showOverlay() {
    initialyActive = false;
    active = true;
    printOverlay();
}
function printOverlay() {
    if (!overlayText && !filesText) {
        return;
    }
    if (active || initialyActive) {
        var text = overlayText;
        if (active && filesText) {
            text += (text ? '\n' : '') + filesText;
        }
        if (!text) {
            return;
        }
        var expanded = mp.command_native(['expand-text', text], "");
        mp.osd_message(expanded, 10);
    }
}
function clearOverlay() {
    active = false;
    initialyActive = false;
    mp.osd_message('', 0);
}
function openPlaylist() {
    if (playlistOpened) {
        return;
    }
    playlistOpened = true;
    for (var i = 0; i < playlist.length; i++) {
        var item = playlist[i];
        if (!item) {
            continue;
        }
        if (i === 0) {
            mp.commandv('loadfile', item, 'replace', '-1', WEBTORRENT_FILE_OPTIONS);
        }
        else {
            mp.commandv('loadfile', item, 'append', '-1', WEBTORRENT_FILE_OPTIONS);
        }
    }
}
// WebTorrent 流文件按文件选项：禁用 demuxer 缓存 seek。
// 读取未下载分片时 HTTP 流会阻塞，看门狗（断开 + 416）解除阻塞后，mpv/FFmpeg
// 会把当前缓存区间标记为 EOF；启用缓存 seek 时后续拖动会被当作 in-cache seek
// 夹到缓存末尾或跳回开头，且不会重新向 HTTP 服务器发起 range 请求。
// 禁用后每次拖动都走底层 HTTP seek，可正常跳到其它已下载位置。
var WEBTORRENT_FILE_OPTIONS = 'demuxer-seekable-cache=no';
// 清空已加载的播放列表并重置标记（下次 openPlaylist 会重新加载）
function resetPlaylistOpened() {
    playlistOpened = false;
}
function cancelIdleTimer() {
    if (idleOpenTimer) {
        clearTimeout(idleOpenTimer);
        idleOpenTimer = null;
    }
}
function onData(_data) {
    overlayText = _data;
    printOverlay();
}
function onFilesData(_data) {
    filesText = _data;
    printOverlay();
}
function onPlaylist(_playlist) {
    try {
        var list = JSON.parse(_playlist);
        if (!Array.isArray(list)) {
            throw new Error('不是数组');
        }
        playlist = list.filter(function (item) { return typeof item === 'string' && item.length > 0; });
        openPlaylist();
    }
    catch (e) {
        mp.msg.error('播放列表消息解析失败：' + e);
    }
}
function onInfo() {
    var _a;
    var _info = [];
    for (var _i = 0; _i < arguments.length; _i++) {
        _info[_i] = arguments[_i];
    }
    (_a = mp.msg).info.apply(_a, _info);
}
function onFileLoaded() {
    initialyActive = false;
    if (!active) {
        clearOverlay();
    }
    applySubs();
    applyAudios();
}
function onSubtitle(_data) {
    try {
        var d = JSON.parse(_data);
        var list = subsByMedia[d.media] || (subsByMedia[d.media] = []);
        if (!list.some(function (s) { return s.url === d.url; })) {
            list.push({ url: d.url, name: d.name });
        }
        applySubs();
    }
    catch (e) {
        mp.msg.error('字幕消息解析失败：' + e);
    }
}
function onAudio(_data) {
    try {
        var d = JSON.parse(_data);
        var list = audiosByMedia[d.media] || (audiosByMedia[d.media] = []);
        if (!list.some(function (a) { return a.url === d.url; })) {
            list.push({ url: d.url, name: d.name });
        }
        applyAudios();
    }
    catch (e) {
        mp.msg.error('音轨消息解析失败：' + e);
    }
}
function applyAudios() {
    var cur = mp.get_property('stream-open-filename', '');
    var list = audiosByMedia[cur];
    if (!list || !list.length) {
        return;
    }
    var added = audiosAdded[cur] || (audiosAdded[cur] = {});
    for (var i = 0; i < list.length; i++) {
        var audio = list[i];
        if (added[audio.url]) {
            continue;
        }
        // 外部音轨：语言/标题由 mpv 从文件名推断，auto：不强制切换音轨选择
        mp.commandv('audio-add', audio.url, 'auto');
        added[audio.url] = true;
        mp.msg.info('已添加音轨：' + audio.name);
    }
}
function isChineseTrack(track) {
    var text = ((track.lang || '') + ' ' + (track.title || '')).toLowerCase();
    var tokens = text.split(/[^a-z0-9\u4e00-\u9fff]+/);
    for (var i = 0; i < tokens.length; i++) {
        if (tokens[i] && subLangTokens.indexOf(tokens[i]) >= 0) {
            return true;
        }
    }
    return false;
}
function applySubs() {
    var cur = mp.get_property('stream-open-filename', '');
    var list = subsByMedia[cur];
    if (!list || !list.length) {
        return;
    }
    var added = subsAdded[cur] || (subsAdded[cur] = {});
    var changed = false;
    for (var i = 0; i < list.length; i++) {
        var sub = list[i];
        if (added[sub.url]) {
            continue;
        }
        // 字幕语言由 mpv 从文件名推断（如 Sintel.en.srt -> en）；auto：不强制选中
        mp.commandv('sub-add', sub.url, 'auto');
        added[sub.url] = true;
        changed = true;
        mp.msg.info('已添加字幕：' + sub.name);
    }
    if (!changed) {
        return;
    }
    // sub-add 后轨道才出现在 track-list 中，延迟一点再选中文轨道
    // debounce：多条字幕几乎同时到达时不重复调度
    if (chineseSubTimer) {
        clearTimeout(chineseSubTimer);
    }
    chineseSubTimer = setTimeout(function () {
        chineseSubTimer = null;
        selectChineseSub();
    }, 150);
}
var chineseSubTimer = null;
function selectChineseSub() {
    var tracks = mp.get_property_native('track-list', []) || [];
    var chinese = null;
    for (var i = 0; i < tracks.length; i++) {
        var t = tracks[i];
        if (t.type === 'sub' && t.external && !chinese && isChineseTrack(t)) {
            chinese = t;
        }
    }
    if (chinese) {
        mp.set_property_number('sid', chinese.id);
    }
}
// 播放列表已打开后，如果出现 idle（例如用户按 stop / 播完进入空闲），
// 去抖后重新打开播放列表；多次 idle 变化只保留一个定时器。
// （注意：runHook 刚注册 observe 时 idle-active 为 true，此时 playlistOpened=false，不会触发）
function onIdleActiveChange(name, idleActive) {
    if (idleActive && playlist.length) {
        if (!playlistOpened) {
            return;
        }
        mp.set_property('pause', 'yes');
        cancelIdleTimer();
        idleOpenTimer = setTimeout(function () {
            idleOpenTimer = null;
            if (!mp.get_property_native('idle-active')) {
                return;
            }
            resetPlaylistOpened();
            openPlaylist();
        }, 1000);
    }
    else {
        cancelIdleTimer();
    }
}
function onLoadHook() {
    var url = mp.get_property('stream-open-filename', '');
    try {
        var cleanUrl = url;
        var magnetIndex = url.toLowerCase().indexOf('magnet:');
        if (magnetIndex > 0) {
            cleanUrl = url.substring(magnetIndex);
        }
        if (/^magnet:/i.test(cleanUrl)) {
            runHook(cleanUrl);
        }
        else if (/\.torrent(?:[?#].*)?$/i.test(url)) {
            runHook(url);
        }
        else {
            var basename = url.split('/').pop() || '';
            if (/^[0-9A-F]{40}$/i.test(basename)) {
                // check if it is a file to avoid matching actual files
                if (!mp.utils.file_info(url)) {
                    runHook(basename);
                }
            }
            else if (/^[0-9A-Z]{32}$/i.test(basename)) {
                if (!mp.utils.file_info(url)) {
                    runHook(basename);
                }
            }
        }
    }
    catch (_e) {
        var e = _e;
        mp.msg.error(String((e && e.message) || e));
    }
}
function runHook(url) {
    mp.msg.info('正在运行 WebTorrent 钩子');
    // 只在 on_load 钩子内设置 stream-open-filename（其他时机设置无效）
    mp.set_property('stream-open-filename', 'null://');
    if (webTorrentRunning) {
        // 已有实例（例如播放 A 时拖入磁力链接 B）：停止旧实例后切换到新目标。
        // 旧实例退出回调 onWebTorrentExit 会启动 pendingUrl。
        if (pendingUrl === null) {
            mp.msg.info('正在停止当前 WebTorrent 实例以切换目标');
        }
        pendingUrl = url;
        teardownInstance();
        if (subprocessAbort) {
            var handle = subprocessAbort;
            subprocessAbort = null;
            mp.abort_async_command(handle);
        }
        return;
    }
    startInstance(url);
}
function teardownInstance() {
    overlayText = '';
    filesText = '';
    clearOverlay();
    if (chineseSubTimer) {
        clearTimeout(chineseSubTimer);
        chineseSubTimer = null;
    }
    mp.unregister_script_message('osd-data');
    mp.unregister_script_message('files-data');
    mp.unregister_script_message('playlist');
    mp.unregister_script_message('info');
    mp.unregister_script_message('subtitle');
    mp.unregister_script_message('audio');
    subsByMedia = {};
    subsAdded = {};
    audiosByMedia = {};
    audiosAdded = {};
    cancelIdleTimer();
    playlistOpened = false;
    playlist = [];
    mp.unregister_event(onFileLoaded);
    mp.unobserve_property(onIdleActiveChange);
    mp.remove_key_binding('toggle-info');
}
function startInstance(url) {
    var socketName = getSocketName();
    var scriptPath = getNodeScriptPath();
    webTorrentRunning = true;
    initialyActive = true;
    mp.set_property('idle', 'yes');
    mp.set_property('force-window', 'yes');
    mp.set_property('keep-open', 'yes');
    mp.command_native(['script-message-to', 'osc', 'osc-idlescreen', 'no', 'yes']);
    mp.register_script_message('osd-data', onData);
    mp.register_script_message('files-data', onFilesData);
    mp.register_script_message('playlist', onPlaylist);
    mp.register_script_message('info', onInfo);
    mp.register_script_message('subtitle', onSubtitle);
    mp.register_script_message('audio', onAudio);
    subsByMedia = {};
    subsAdded = {};
    audiosByMedia = {};
    audiosAdded = {};
    playlist = [];
    playlistOpened = false;
    cancelIdleTimer();
    mp.register_event('file-loaded', onFileLoaded);
    mp.observe_property('idle-active', 'bool', onIdleActiveChange);
    var args = __assign({ torrentId: url, socketName: socketName }, options);
    subprocessAbort = mp.command_native_async({
        name: 'subprocess',
        args: [options.node_path, scriptPath, JSON.stringify(args)],
        playback_only: false,
        capture_stderr: true
    }, onWebTorrentExit);
    mp.add_key_binding(null, 'toggle-info', keyPressHandler);
}
function getSocketName() {
    var socketName = mp.get_property('input-ipc-server');
    if (!socketName) {
        mp.set_property('input-ipc-server', "/tmp/webtorrent-mpv-hook-socket-".concat(mp.utils.getpid(), "-").concat(Date.now()));
        socketName = mp.get_property('input-ipc-server');
    }
    if (!socketName) {
        throw new Error("无法获取 input-ipc-server");
    }
    return socketName;
}
function realScriptFile() {
    var f = mp.get_script_file() || '';
    if (/^(?:[a-zA-Z]:[\\/]|[\\/]{2})/.test(f)) {
        return f.replace(/\\/g, '/');
    }
    try {
        var r = mp.command_native({
            name: 'subprocess',
            args: [options.node_path, '-p', 'require("fs").realpathSync(' + JSON.stringify(f) + ')'],
            playback_only: false,
            capture_stdout: true
        });
        var first = r && r.stdout ? r.stdout.split(/\r\n|\r|\n/)[0] : '';
        if (first) {
            return first.replace(/\\/g, '/');
        }
    }
    catch (_e) { }
    return f;
}
function getNodeScriptPath() {
    if (cachedNodeScriptPath) {
        return cachedNodeScriptPath;
    }
    // 独立源码：<播放器根>/.src/webtorrent-mpv-hook/webtorrent.node.js
    // （依赖通过该目录的 node_modules 联接解析，由 sync.mjs 建立）
    // 若不存在则回退到部署副本 node/node_modules/webtorrent-mpv-hook/build/webtorrent.node.js
    var scriptFile = realScriptFile();
    var rootDir = scriptFile.replace(/[\\/]portable_config[\\/]scripts[\\/][^\\/]*$/i, '');
    if (rootDir && rootDir !== scriptFile) {
        var srcScript = rootDir + '/.src/webtorrent-mpv-hook/webtorrent.node.js';
        var srcModules = rootDir + '/.src/webtorrent-mpv-hook/node_modules';
        if (mp.utils.file_info(srcScript) && mp.utils.file_info(srcModules)) {
            cachedNodeScriptPath = srcScript;
            return cachedNodeScriptPath;
        }
    }
    var nodeDir = options.node_path.replace(/[\\/][^\\/]*$/, '');
    var bundled = mp.command_native(['expand-path', nodeDir + '/node_modules/webtorrent-mpv-hook/build/webtorrent.node.js'], '');
    if (bundled && mp.utils.file_info(bundled)) {
        cachedNodeScriptPath = bundled;
        return cachedNodeScriptPath;
    }
    try {
        var _a, _b;
        var scriptPath = (_b = (_a = scriptFile.split(/\r\n|\r|\n/)) === null || _a === void 0 ? void 0 : _a[0]) === null || _b === void 0 ? void 0 : _b.replace(/webtorrent\.js$/, 'webtorrent.node.js');
        if (!scriptPath) {
            throw new Error();
        }
        cachedNodeScriptPath = scriptPath;
        return cachedNodeScriptPath;
    }
    catch (_c) {
        throw new Error("无法获取 node 脚本路径。可能原因：\"".concat(options.node_path, "\" 不在 PATH 中或符号链接不正确。"));
    }
}
function onWebTorrentExit(success, _result) {
    var nextUrl = pendingUrl;
    pendingUrl = null;
    subprocessAbort = null;
    webTorrentRunning = false;
    teardownInstance();
    if (nextUrl !== null) {
        // 主动停止旧实例以切换目标：不记录失败，直接启动新实例
        mp.msg.info('旧 WebTorrent 实例已停止，正在启动新实例');
        try {
            startInstance(nextUrl);
        }
        catch (e) {
            mp.msg.error(String((e && e.message) || e));
        }
        return;
    }
    var result = _result || {};
    if (!success) {
        mp.msg.error('WebTorrent 启动失败');
    }
    else if (result.stderr) {
        mp.msg.error(String(result.stderr).trim());
    }
    else if (result.status) {
        mp.msg.error('WebTorrent 运行出错并退出（状态码 ' + result.status + '）');
    }
}
mp.add_hook('on_load', 50, onLoadHook);
