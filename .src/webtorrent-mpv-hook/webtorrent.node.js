import WebTorrent from 'webtorrent';
import memoryChunkStore from 'memory-chunk-store';
import net from 'net';
import fs from 'node:fs';
import path from 'node:path';
import convert from 'convert-units';
import { MpvJsonIpc } from 'mpv-json-ipc';
process.title = 'webtorrent-mpv-hook';
process.on('SIGINT', exit);
process.on('SIGTERM', exit);
process.on('uncaughtException', error);
// 注意：bittorrent-tracker 的 http-tracker 在响应体读完后会调用 controller.abort()，
// Node 原生 fetch（undici）+ gzip 响应会在内部 pipeline 完成时产生一个未处理的 AbortError；
// 这不是真正的错误，忽略它，否则进程会被下面的 unhandledRejection 处理退出
process.on('unhandledRejection', (reason) => {
    if (reason && reason.name === 'AbortError') {
        return;
    }
    error(reason);
});
const options = JSON.parse(process.argv[2] ?? '{}');
if (process.platform === 'win32' && !options.socketName.startsWith("\\\\.\\pipe\\")) {
    options.socketName = "\\\\.\\pipe\\" + options.socketName;
}
const textStyle = [
    `{\\r}{\\an7}`,
    `{\\fs${Math.floor(options.font_size)}}`,
    `{\\fn${options.font}}`,
    `{\\bord${options.border_size}}`,
    `{\\3c&H${options.border_color}&}`,
    `{\\1c&H${options.font_color}&}`,
    `{\\alpha&H${options.alpha}&}`,
    `{\\xshad${options.shadow_x_offset}}`,
    `{\\yshad${options.shadow_y_offset}}`,
    `{\\4c&H${options.shadow_color}&}`
].join('');
let exiting = false;
let socket;
let jsonIpc;
let currentFile;
// 播放位置（秒）与当前文件时长（秒），每 500ms 从 mpv 读取
let currentTimePos = 0;
let currentDuration = 0;
// 当前播放位置对应的下载优先级选择区间（null 表示未设置）
let playbackSelection = null;
// 上一轮设置的 critical 区间（用于下一轮清理）
let lastCritical = null;
// 已经提示过 _selections 不存在（避免刷屏）
let warnedNoSelections = false;
// tracker 状态：已收到过 announce 响应的 tracker 地址 -> 最后响应时间
const trackerConnected = new Map();
// 已绑定过 update 事件的 tracker client（重建 discovery 后会换新实例）
let trackedTrackerClient = null;
// 当前位置之后预取的 piece 数（约 30 秒）
const PLAYBACK_PRIORITY = 10;
const PLAYBACK_PREFETCH_PIECES = 50;
const assStart = '${osd-ass-cc/0}';
const assStop = '${osd-ass-cc/1}';

// 配置项：trackers / tracker_lists 可为字符串（逗号或换行分隔）或数组
function splitList(v) {
    if (Array.isArray(v)) return v.flatMap(item => splitList(item));
    if (v == null) return [];
    return String(v).split(/[\r\n,]+/).map(s => s.trim()).filter(Boolean);
}

// 获取 tracker 列表：静态 trackers + 从 tracker_lists URL 拉取（失败则回退到静态）
async function fetchTrackers() {
    const set = new Set();
    const addList = (text) => {
        for (const line of String(text).split(/\r?\n/)) {
            const t = line.trim();
            if (t && !t.startsWith('#') && /^(https?|udp|wss?):\/\//i.test(t)) set.add(t);
        }
    };
    addList(splitList(options.trackers).join('\n'));
    const urls = splitList(options.tracker_lists);
    await Promise.all(urls.map(async (url) => {
        try {
            const res = await fetch(url, { signal: AbortSignal.timeout(15000) });
            if (!res.ok) throw new Error('HTTP ' + res.status);
            addList(await res.text());
        } catch (e) {
            log('tracker 列表获取失败：' + url + ' ' + ((e && e.message) || e));
        }
    }));
    return [...set];
}

// 将 .torrent 元数据缓存到 .torrent 目录
function writeTorrentFile(torrent) {
    try {
        if (!torrent.torrentFile) return;
        const dir = options.torrent_path || (options.path !== 'memory' ? path.join(options.path, '.torrent') : '');
        if (!dir) return;
        fs.mkdirSync(dir, { recursive: true });
        const base = (torrent.name || torrent.infoHash || 'unknown').replace(/[<>:"/\\|?*\x00-\x1f]/g, '_').trim() || torrent.infoHash || 'unknown';
        const file = path.join(dir, base + '.torrent');
        fs.writeFileSync(file, torrent.torrentFile);
        log('已缓存 .torrent 文件：', file);
    } catch (e) {
        log('缓存 .torrent 文件失败：' + ((e && e.message) || e));
    }
}

// 先用静态 trackers 立即启动播放（不等待网络），动态 tracker 列表在后台拉取后追加
const staticTrackers = splitList(options.trackers);
connectMpv();
const client = new WebTorrent({
    maxConns: options.maxConns,
    utp: options.utp,
    dht: options.dht,
    lsd: options.lsd,
    downloadLimit: options.downloadLimit,
    uploadLimit: options.uploadLimit
});
client.on('error', error);
const torrentOptions = {
    path: options.path,
};
if (staticTrackers.length) {
    torrentOptions.announce = staticTrackers;
}
if (options.path === "memory") {
    torrentOptions.store = memoryChunkStore;
}
const torrent = client.add(options.torrentId, torrentOptions);
// 后台拉取 tracker 列表并追加到当前 torrent（不阻塞启动）
void (async () => {
    try {
        const extraTrackers = await fetchTrackers();
        if (!extraTrackers.length || torrent.destroyed) return;
        const existing = new Set(torrent.announce || []);
        const merged = [...new Set([...existing, ...extraTrackers])];
        if (merged.length === existing.size) return;
        torrent.announce = merged;
        // 重建 discovery 以使用新的 tracker 列表（已建立的 peer 连接不受影响）
        // 注意：必须先清空 torrent.discovery，否则 _startDiscovery 会因 this.discovery 非空直接返回
        const oldDiscovery = torrent.discovery;
        if (oldDiscovery) {
            torrent.discovery = null;
            oldDiscovery.destroy(() => {
                if (!torrent.destroyed) {
                    torrent._startDiscovery?.();
                    log('已追加 tracker：共', merged.length, '个');
                }
            });
        }
        else {
            log('已追加 tracker：共', merged.length, '个');
        }
    }
    catch (e) {
        log('tracker 列表追加失败：' + ((e && e.message) || e));
    }
})();
torrent.on('infoHash', () => log('信息哈希：', torrent.infoHash));
torrent.on('metadata', () => {
    log('元数据已下载');
    writeTorrentFile(torrent);
});
// 保持播放位置选区始终排在最前（webtorrent 的 shufflePriority 会打乱顺序）
torrent.on('download', resortSelections);
torrent.on('verified', resortSelections);
// 更彻底：每次 _updateWire（向 peer 请求新块前的核心调度）前都重新按优先级排序，避免被 shuffle 到后面
const _origUpdateWire = torrent._updateWire;
if (typeof _origUpdateWire === 'function') {
    torrent._updateWire = function (wire) {
        resortSelections();
        return _origUpdateWire.call(this, wire);
    };
}
else {
    log('警告：webtorrent 未提供 _updateWire，播放位置选区可能无法保持最前');
}
// 包裹 _startDiscovery：discovery（及其 tracker client）创建后立即绑定 update 监听，
// 避免首个 announce 响应早于 sendOverlay 的轮询而漏计
const _origStartDiscovery = torrent._startDiscovery;
if (typeof _origStartDiscovery === 'function') {
    torrent._startDiscovery = function () {
        const ret = _origStartDiscovery.call(this);
        bindTrackerClient();
        return ret;
    };
}
let server = client.createServer();
server.server.on('error', serverError);
server.listen(options.port);
function serverError(err) {
    if (err.code === 'EADDRINUSE' || err.code === 'EACCES') {
        server.destroy();
        client._server = undefined;
        server = client.createServer();
        server.server.on('error', serverError);
        server.listen(0);
        return;
    }
    return error(err);
}
function connectMpv() {
    socket = net.createConnection(options.socketName);
    socket.unref();
    jsonIpc = new MpvJsonIpc(socket);
    socket.on('connect', () => {
        updateCurrentFile();
        sendOverlay();
        setInterval(updateCurrentFile, 500);
        setInterval(sendOverlay, 500);
        setInterval(updatePlaybackSelection, 500);
        if (torrent.ready) {
            startPlayback();
        }
        else {
            torrent.once('ready', startPlayback);
        }
    });
}
function updateCurrentFile() {
    void (jsonIpc.command('get_property', 'path').then(res => currentFile = res.data));
    void (jsonIpc.command('get_property', 'time-pos').then(res => {
        const v = Number(res.data);
        if (Number.isFinite(v) && v >= 0) currentTimePos = v;
    }));
    void (jsonIpc.command('get_property', 'duration').then(res => {
        const v = Number(res.data);
        if (Number.isFinite(v) && v > 0) currentDuration = v;
    }));
}
// 当前播放位置对应的文件及 piece 范围
function getCurrentPlaybackFile() {
    if (!currentFile || !torrent.files || !torrent.files.length) return null;
    const match = /http:\/\/localhost:\d+\/webtorrent\/(.+)/.exec(currentFile);
    const pathname = match?.[1];
    if (!pathname) return null;
    const [, ...filePathParts] = pathname.split('/');
    const filePath = decodeURI(filePathParts.join('/'));
    return torrent.files.find(file => file.path.replace(/\\/g, '/') === filePath) || null;
}
// 按播放进度调整下载选择：优先下载播放位置之后的 piece，避免带宽被后面的内容占满导致卡在前面
// 注意：webtorrent 的 trySelectWire 在请求窗口满后会调用 shufflePriority，把“非零优先级”的
// 选区当作一组轮换（swap），会把我们的选区挤到后面；因此需要在下载事件中重新按优先级排序
function resortSelections() {
    const list = torrent._selections;
    const items = list?._items;
    if (!items || !playbackSelection || !items.includes(playbackSelection)) return;
    list.sort((a, b) => (b.priority || 0) - (a.priority || 0));
}
function updatePlaybackSelection() {
    if (!torrent.ready || torrent.destroyed) return;
    const file = getCurrentPlaybackFile();
    if (!file) {
        clearPlaybackSelection();
        return;
    }
    // 当前播放位置换算为文件内偏移与 piece
    const totalDuration = currentDuration || 0;
    const frac = totalDuration > 0 ? Math.max(0, Math.min(currentTimePos / totalDuration, 1)) : 0;
    const bytePos = Math.min(file.length - 1, Math.max(0, Math.floor(frac * file.length)));
    const fileEndPiece = Math.min(torrent.pieces.length - 1, Math.floor((file.offset + file.length - 1) / torrent.pieceLength));
    const targetPiece = Math.min(fileEndPiece, Math.floor((file.offset + bytePos) / torrent.pieceLength));
    const from = targetPiece;
    const to = Math.min(fileEndPiece, targetPiece + PLAYBACK_PREFETCH_PIECES);
    const list = torrent._selections;
    const items = list?._items;
    if (!items) {
        if (!warnedNoSelections) {
            warnedNoSelections = true;
            log('警告：webtorrent 未提供 _selections._items，播放位置优先级选区已停用');
        }
        return;
    }
    // 复用我们插入的 selection 对象（不经过 torrent.select，避免其 concatenate 合并把整个种子提权）
    let item = playbackSelection;
    if (item && !items.includes(item)) {
        // 被 _gcSelections 移除（已下载完）→ 需要重新插入
        item = null;
    }
    if (item) {
        // 区间变化不大时不重新设置，避免频繁 sort/update 抖动；但仍确保排在最前
        if (Math.abs(item.from - from) <= 2 && Math.abs(item.to - to) <= 2) {
            resortSelections();
            return;
        }
        item.from = from;
        item.to = to;
        item.offset = 0;
    }
    else {
        item = { from, to, offset: 0, priority: PLAYBACK_PRIORITY, notify: null, isStreamSelection: false };
        items.push(item);
    }
    try {
        list.sort((a, b) => (b.priority || 0) - (a.priority || 0));
        // 清理上一轮的 critical 标记（webtorrent 的 critical() 只增不清）
        if (Array.isArray(torrent._critical) && lastCritical) {
            for (let k = lastCritical.from; k <= lastCritical.to; k++) torrent._critical[k] = false;
        }
        const criticalTo = Math.min(to, from + 2);
        torrent.critical(from, criticalTo);
        lastCritical = { from, to: criticalTo };
        torrent._updateSelections();
    }
    catch (e) {
        log('设置下载优先级失败：' + ((e && e.message) || e));
    }
    playbackSelection = item;
}
function clearPlaybackSelection() {
    if (!playbackSelection) return;
    const item = playbackSelection;
    playbackSelection = null;
    if (Array.isArray(torrent._critical) && lastCritical) {
        for (let k = lastCritical.from; k <= lastCritical.to; k++) torrent._critical[k] = false;
        lastCritical = null;
    }
    try {
        const items = torrent._selections?._items;
        if (items) {
            const i = items.indexOf(item);
            if (i >= 0) items.splice(i, 1);
            torrent._updateSelections?.();
        }
    }
    catch (_) { }
}
function stopPlaybackSelection() {
    clearPlaybackSelection();
    currentTimePos = 0;
    currentDuration = 0;
}
function startPlayback() {
    log('已就绪，开始播放');
    const port = (server?.server?.address()).port;
    const fileUrl = (file) => `http://localhost:${port}/webtorrent/${torrent.infoHash}/${file.path.replace(/\\/g, '/').split('/').map(encodeURI).join('/')}`;
    // 字幕扩展名（与 mpv 的 sub-auto-exts 默认值一致）
    const SUB_EXTS = new Set(['ass', 'idx', 'lrc', 'mks', 'pgs', 'rt', 'sbv', 'scc', 'smi', 'srt', 'srv3', 'ssa', 'sub', 'sup', 'utf', 'utf-8', 'utf8', 'vtt', 'ytt']);
    // 纯音频扩展名：作为音频轨独立处理（不进入播放列表，按名称匹配视频后作为外部音轨添加）
    const AUDIO_EXTS = new Set(['aac', 'ac3', 'aif', 'aiff', 'alac', 'amr', 'ape', 'dts', 'eac3', 'flac', 'm4a', 'mka', 'mp2', 'mp3', 'oga', 'ogg', 'opus', 'wav', 'wma']);
    // 非媒体文件（图片/文本/附件等）不加入播放列表
    const MEDIA_EXTS = new Set(['3g2', '3gp', 'aac', 'ac3', 'aif', 'aiff', 'alac', 'amr', 'ape', 'asf', 'avi', 'dts', 'eac3', 'flac', 'flv', 'm2ts', 'm4a', 'm4v', 'mka', 'mkv', 'mov', 'mp2', 'mp3', 'mp4', 'mpe', 'mpeg', 'mpg', 'mts', 'oga', 'ogg', 'ogm', 'ogv', 'opus', 'rm', 'rmvb', 'ts', 'vob', 'wav', 'webm', 'wma', 'wmv', 'wtv']);
    const fileExt = (name) => {
        const i = name.lastIndexOf('.');
        return i > 0 ? name.slice(i + 1).toLowerCase() : '';
    };
    const fileStem = (name) => name.replace(/\.[^./\\]+$/, '').toLowerCase();
    const isSubtitle = (file) => SUB_EXTS.has(fileExt(file.name));
    const isAudio = (file) => AUDIO_EXTS.has(fileExt(file.name));
    const isVideo = (file) => MEDIA_EXTS.has(fileExt(file.name)) && !isAudio(file);
    const allFiles = [...torrent.files];
    // 播放列表只放视频/容器文件，字幕与音频单独处理（否则会被当作无法播放的播放项）
    let playlistFiles = allFiles.filter(isVideo).sort((a, b) => a.path.localeCompare(b.path, undefined, { numeric: true }));
    if (!playlistFiles.length) {
        // 种子里没有视频时退回：非字幕媒体文件（含音频）
        playlistFiles = allFiles.filter(f => MEDIA_EXTS.has(fileExt(f.name))).sort((a, b) => a.path.localeCompare(b.path, undefined, { numeric: true }));
    }
    if (!playlistFiles.length) {
        playlistFiles = allFiles.filter(f => !isSubtitle(f));
    }
    const mediaFiles = playlistFiles;
    const subFiles = allFiles.filter(isSubtitle);
    const audioFiles = allFiles.filter(f => isAudio(f) && !mediaFiles.includes(f));
    const playlist = mediaFiles.map(fileUrl);
    void (jsonIpc.command('script-message-to', 'webtorrent', 'playlist', JSON.stringify(playlist)));
    // 只为名称匹配的文件（字幕/音轨）对应到视频；文件下载完整后才通知 mpv 添加
    const attachFiles = (files, messageName, kindLabel) => {
        for (const file of files) {
            const stem = fileStem(file.name);
            const video = mediaFiles.find(m => {
                const ms = fileStem(m.name);
                return stem === ms || stem.startsWith(ms + '.') || stem.startsWith(ms + '-');
            });
            if (!video) {
                log(kindLabel + '名称不匹配任何视频，已忽略：', file.name);
                continue;
            }
            const notify = () => {
                log(kindLabel + '已下载完成：', file.name);
                void (jsonIpc.command('script-message-to', 'webtorrent', messageName, JSON.stringify({ media: fileUrl(video), url: fileUrl(file), name: file.name })));
            };
            // 加快下载（提高选择优先级）
            try {
                file.select(1);
            } catch (_) { }
            if (file.done || file.progress >= 1) {
                notify();
            } else {
                file.once('done', notify);
            }
        }
    };
    attachFiles(subFiles, 'subtitle', '字幕');
    attachFiles(audioFiles, 'audio', '音轨');
}
function sendOverlay() {
    bindTrackerClient();
    const B = (text) => '{\\b1}' + text + '{\\b0}';
    const raw = (text) => assStop + text.replace(/\$/g, '$$$$') + assStart;
    const bar = buildProgressBar(torrent.pieces);
    const progress = Math.floor(Math.max(Math.min(torrent.progress, 1), 0) * 1000) / 10;
    const downloaded = formatNumber(torrent.downloaded, 'B', 2);
    const uploaded = formatNumber(torrent.uploaded, 'B', 2);
    const size = formatNumber(torrent.length, 'B', 2);
    const timeRemaining = Number.isFinite(torrent.timeRemaining) && torrent.timeRemaining > 0 ? formatDuration(torrent.timeRemaining) : '';
    const download = formatNumber(torrent.downloadSpeed, 'B', 2) + '/s';
    const upload = formatNumber(torrent.uploadSpeed, 'B', 2) + '/s';
    const ratio = torrent.uploaded / torrent.downloaded;
    const trackerStats = getTrackerStats();
    const lines = [
        `${B('种子：')}  ${raw(torrent.name ?? torrent.infoHash ?? '')}`,
        `  ${B('进度：')}  ${bar}  ${progress === 100 ? progress : progress.toFixed(1)}%`,
        `  ${B('已下载：')}  ${downloaded.padEnd(10, '\u2003')}  ${B('大小：')}  ${size.padEnd(10, '\u2003')}  ${B('已上传：')}  ${uploaded}`,
        `  ${B('下载：')}  ${download.padEnd(10, '\u2003')}  ${B('上传：')}  ${upload}`,
        `  ${B('剩余时间：')}  ${timeRemaining}`,
        `  ${B('分享率：')}  ${(ratio || 0).toFixed(2)}`,
        `  ${B('节点：')}  ${torrent.numPeers}`,
        `  ${B('Tracker：')}  ${trackerStats.total ? trackerStats.connected + '/' + trackerStats.total : '-'}`,
    ];
    const currentPlaybackFile = getCurrentPlaybackFile();
    if (currentPlaybackFile) {
        const file = currentPlaybackFile;
        const startPiece = Math.max(0, Math.floor(file.offset / torrent.pieceLength));
        const endPiece = Math.min(torrent.pieces.length - 1, Math.floor((file.offset + file.length - 1) / torrent.pieceLength));
        const pieces = torrent.pieces.slice(startPiece, endPiece + 1);
        const _downloaded = Math.max(Math.min(torrent.downloaded, file.downloaded), 0);
        const bar = buildProgressBar(pieces);
        const progress = Math.floor(Math.max(Math.min(file.progress, 1), 0) * 1000) / 10;
        const downloaded = formatNumber(_downloaded, 'B', 2);
        const size = formatNumber(file.length, 'B', 2);
        lines.push(...[
            '',
            `${B('文件：')}  ${raw(file.name)}`,
            `  ${B('进度：')}  ${bar}  ${progress === 100 ? progress : progress.toFixed(1)}%`,
            `  ${B('已下载：')}  ${downloaded.padEnd(10, '\u2003')}  ${B('大小：')}  ${size}`
        ]);
    }
    // 文件列表：所有文件及各自下载进度（浮层激活时显示）
    // 元数据未下载时先显示占位行，避免文件列表整块缺失
    let filesText;
    if (!torrent.files || !torrent.files.length) {
        filesText = `{\\b1}所有文件：{\\b0}\\N{\\fn霞鹜文楷等宽 轻便版}尚未获取到种子信息…`;
    }
    else {
        // 整块用等宽字体 + ASS 硬空格（\h）对各列
        // 关键：普通 monospace 字体里中文会 fallback 到比例字体（跟 ASCII 宽度比不是 2:1），
        // 列会错位；改用便携字体里的“霞鹜文楷等宽 轻便版”——中文宽 = 2 × ASCII 宽（实测 1.95~2），
        // 与下方 displayWidth（中文计 2）的假设一致，各列即可严格对齐
        const MONO_FONT = '霞鹜文楷等宽 轻便版';
        const displayWidth = (text) => [...text].reduce((sum, ch) => sum + (ch.codePointAt(0) < 0x80 ? 1 : 2), 0);
        const nameWidth = Math.max(...torrent.files.map(f => displayWidth(f.name)), 0);
        const pctWidth = 6;
        const sizeWidth = Math.max(...torrent.files.map(f => formatNumber(f.length, 'B', 2).length), 0);
        const fileLines = [];
        for (const file of torrent.files) {
            const p = Math.floor(Math.max(Math.min(file.progress || 0, 1), 0) * 1000) / 10;
            const pct = p === 100 ? '100%' : p.toFixed(1) + '%';
            // 前缀列固定 2 单位：✓ 在等宽字体里占 2 个 ASCII 宽（同中文）；未完成用两个 \h 占位
            const done = file.done ? '\u2713' : '\\h\\h';
            const namePad = '\\h'.repeat(Math.max(nameWidth - displayWidth(file.name), 0) + 2);
            const pctPad = '\\h'.repeat(Math.max(pctWidth - pct.length, 0));
            const sizeStr = formatNumber(file.length, 'B', 2);
            const sizePad = '\\h'.repeat(Math.max(sizeWidth - sizeStr.length, 0));
            fileLines.push(`${done}${raw(file.name)}${namePad}${pctPad}${pct}${'\\h'.repeat(2)}${sizePad}${sizeStr}`);
        }
        filesText = `{\\b1}所有文件：{\\b0}\\N{\\fn${MONO_FONT}}${fileLines.join('\\N')}`;
    }
    void (jsonIpc.command('script-message-to', 'webtorrent', 'osd-data', assStart + textStyle + lines.join('\n') + assStop));
    void (jsonIpc.command('script-message-to', 'webtorrent', 'files-data', assStart + textStyle + filesText + assStop));
}
function formatNumber(value, unit, fractionDigits = 0) {
    value = value || 0;
    const res = convert(value).from(unit).toBest();
    return res.val.toFixed(fractionDigits) + ' ' + res.unit;
}
// 剩余时间格式化：ms 传进来；小于 1s 显示 ms，随后 s/min/h/d
function formatDuration(ms) {
    if (!Number.isFinite(ms) || ms <= 0) return '';
    if (ms < 1000) return Math.round(ms) + ' ms';
    const s = ms / 1000;
    if (s < 60) return s.toFixed(1) + ' s';
    const m = s / 60;
    if (m < 60) return Math.floor(m) + ' min ' + Math.round(s % 60) + ' s';
    const h = m / 60;
    if (h < 24) return Math.floor(h) + ' h ' + Math.round(m % 60) + ' min';
    const d = h / 24;
    return d.toFixed(1) + ' d';
}
// 监听 tracker client 的 update 事件（bittorrent-tracker 在 announce 成功后发送）
// discovery 重建后会换新的 tracker client，因此每次调用都检查实例是否变化
function bindTrackerClient() {
    const tracker = torrent.discovery?.tracker;
    if (!tracker || tracker === trackedTrackerClient) return;
    trackedTrackerClient = tracker;
    tracker.on('update', (res) => {
        const url = res && res.announce;
        if (url) trackerConnected.set(url, Date.now());
    });
}
function getTrackerStats() {
    const tracker = torrent.discovery?.tracker;
    const list = tracker?._trackers || [];
    const urls = new Set(list.map(t => t && t.announceUrl).filter(Boolean));
    if (!urls.size) {
        // 回退：用 torrent.announce（announce 列表）作为总数
        const announce = Array.isArray(torrent.announce) ? torrent.announce : [];
        return { connected: 0, total: announce.length };
    }
    let connected = 0;
    for (const url of urls) if (trackerConnected.has(url)) connected++;
    return { connected, total: urls.size };
}
function buildProgressBar(pieces) {
    const fullBar = pieces.map(p => p ? 1 - (p.missing / p.length) : 1);
    const barSize = 50;
    let bar = [];
    const sumFn = (acc, cur) => acc + cur;
    if (fullBar.length > barSize) {
        const interval = fullBar.length / barSize;
        for (let n = 0; n <= (fullBar.length - 1); n += interval) {
            const i = Math.floor(n);
            const i2 = Math.floor(n + interval);
            const parts = fullBar.slice(i, i2);
            const sum = parts.reduce(sumFn, 0);
            bar.push(sum / parts.length);
        }
    }
    else {
        bar = fullBar;
    }
    const barText = bar.map(p => {
        if (p >= 1) {
            return '█';
        }
        else if (p >= 2 / 3) {
            return '▓';
        }
        else if (p >= 1 / 3) {
            return '▒';
        }
        else if (p > 0) {
            return '░';
        }
        else {
            return `{\\alpha&HCC&}{\\3a&HFF&}█{\\alpha&H${options.alpha}&}`;
        }
    }).join('');
    return `{\\fn${options.font_mono}}{\\fscy80}{\\fscx80}${barText}{\\fscy}{\\fscx}{\\fn${options.font}}`;
}
function log(...args) {
    if (!jsonIpc) {
        console.log(...args);
        return;
    }
    void (jsonIpc.command('script-message-to', 'webtorrent', 'info', ...args));
}
function exit() {
    if (exiting) {
        return;
    }
    exiting = true;
    stopPlaybackSelection();
    process.removeListener('SIGINT', exit);
    process.removeListener('SIGTERM', exit);
    server.close(() => {
        client.destroy(() => {
            process.exit(0);
        });
    });
}
function error(error) {
    if (typeof error === 'string') {
        error = new Error(error);
    }
    console.error(error.toString());
    process.exit(1);
}
