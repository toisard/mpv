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
var active = false;
var initialyActive = false;
var overlayText = '';
// 文件列表（所有文件 + 各自下载进度），浮层激活时附在信息下方
var filesText = '';
var playlist = [];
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
// 从剪贴板读取磁力链接/种子地址并播放（input.conf 绑定到 webtorrent/open-clipboard）
function extractTorrentId(text) {
    var s = String(text || '').trim();
    if (!s) {
        return '';
    }
    s = s.replace(/^["'<]+|[\"'>]+$/g, '');
    var magnetIndex = s.toLowerCase().indexOf('magnet:');
    if (magnetIndex >= 0) {
        return s.substring(magnetIndex).split(/[\s"'<>]/)[0];
    }
    var m = s.match(/https?:\/\/[^\s"'<>]+\.torrent(\?[^\s"'<>]*)?/i);
    if (m) {
        return m[0];
    }
    if (/^[0-9a-f]{40}$/i.test(s)) {
        return s;
    }
    if (/^[a-z2-7]{32}$/i.test(s)) {
        return s;
    }
    return '';
}
function openFromClipboard() {
    var text = '';
    try {
        text = mp.get_property('clipboard/text', '');
    }
    catch (_e) {
        text = '';
    }
    var id = extractTorrentId(text);
    if (!id) {
        mp.msg.warn('剪贴板中没有磁力链接或种子地址');
        mp.osd_message('剪贴板中没有磁力链接或种子地址', 3);
        return;
    }
    if (webTorrentRunning) {
        mp.msg.warn('WebTorrent 已在运行，忽略新的链接');
        mp.osd_message('WebTorrent 正在运行，请先停止后再试', 3);
        return;
    }
    mp.msg.info('从剪贴板播放：' + id.substring(0, 80));
    mp.osd_message('正在从剪贴板打开种子...', 3);
    mp.commandv('loadfile', id);
}
function showOverlay() {
    initialyActive = false;
    active = true;
    printOverlay();
}
function printOverlay() {
    if (!overlayText) {
        return;
    }
    if (active || initialyActive) {
        var text = overlayText;
        if (active && filesText) {
            text += '\n' + filesText;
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
    for (var i = 0; i < playlist.length; i++) {
        var item = playlist[i];
        if (!item) {
            continue;
        }
        if (i === 0) {
            mp.commandv('loadfile', item);
        }
        else {
            mp.commandv('loadfile', item, 'append');
        }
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
    playlist = JSON.parse(_playlist);
    openPlaylist();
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
        // 添加前再确认文件仍是已完成的（下载完整后才由 Node 通知）
        mp.commandv('sub-add', sub.url, 'auto');
        added[sub.url] = true;
        changed = true;
        mp.msg.info('已添加字幕：' + sub.name);
    }
    if (!changed) {
        return;
    }
    // sub-add 后轨道才出现在 track-list 中，延迟一点再选中文轨道
    setTimeout(selectChineseSub, 150);
}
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
function onIdleActiveChange(name, idleActive) {
    if (idleActive && playlist.length) {
        mp.set_property('pause', 'yes');
        setTimeout(openPlaylist, 1000);
    }
}
function onLoadHook() {
    var url = mp.get_property('stream-open-filename', '');
    try {
        var cleanUrl = url;
        var magnetIndex = url.indexOf('magnet:');
        if (magnetIndex > 0) {
            cleanUrl = url.substring(magnetIndex);
        }
        if (/^magnet:/i.test(cleanUrl)) {
            runHook(cleanUrl);
        }
        else if (/\.torrent$/i.test(url)) {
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
        mp.msg.error(e.message);
    }
}
function runHook(url) {
    mp.msg.info('正在运行 WebTorrent 钩子');
    mp.set_property('stream-open-filename', 'null://');
    if (webTorrentRunning) {
        throw new Error('WebTorrent 已在运行，只允许一个实例。');
    }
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
    mp.register_event('file-loaded', onFileLoaded);
    mp.observe_property('idle-active', 'bool', onIdleActiveChange);
    var args = __assign({ torrentId: url, socketName: socketName }, options);
    mp.command_native_async({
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
function getNodeScriptPath() {
    // node 脚本必须在 node_modules 内（否则 Node 无法解析 webtorrent 等依赖）
    // 补丁版源码维护在 portable_config/webtorrent/webtorrent.node.js，
    // 部署/更新时需复制到 node_modules/webtorrent-mpv-hook/build/webtorrent.node.js
    var nodeDir = options.node_path.replace(/[\\/][^\\/]*$/, '');
    var bundled = mp.command_native(['expand-path', nodeDir + '/node_modules/webtorrent-mpv-hook/build/webtorrent.node.js'], '');
    if (bundled && mp.utils.file_info(bundled)) {
        return bundled;
    }
    var realPath = mp.command_native({
        name: 'subprocess',
        args: [options.node_path, '-p', "require('fs').realpathSync('".concat(mp.get_script_file().replace(/\\/g, '\\\\'), "')")],
        playback_only: false,
        capture_stdout: true
    });
    try {
        var _a, _b;
        var scriptPath = (_b = (_a = realPath.stdout.split(/\r\n|\r|\n/)) === null || _a === void 0 ? void 0 : _a[0]) === null || _b === void 0 ? void 0 : _b.replace(/webtorrent\.js$/, 'webtorrent.node.js');
        if (!scriptPath) {
            throw new Error();
        }
        return scriptPath;
    }
    catch (_c) {
        throw new Error("无法获取 node 脚本路径。可能原因：\"".concat(options.node_path, "\" 不在 PATH 中或符号链接不正确。"));
    }
}
function onWebTorrentExit(success, _result) {
    webTorrentRunning = false;
    overlayText = '';
    filesText = '';
    clearOverlay();
    var result = _result;
    if (!success) {
        mp.msg.error('WebTorrent 启动失败');
    }
    else if (result.stderr) {
        mp.msg.error(result.stderr);
    }
    else if (result.status) {
        mp.msg.error('WebTorrent 运行出错并退出');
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
    mp.unregister_event(onFileLoaded);
    mp.unobserve_property(onIdleActiveChange);
    mp.remove_key_binding('toggle-info');
}
mp.add_hook('on_load', 50, onLoadHook);
// 常驻绑定：始终可从剪贴板打开种子
mp.add_key_binding(null, 'open-clipboard', openFromClipboard);
