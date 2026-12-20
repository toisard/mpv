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
process.on('unhandledRejection', error);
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

const extraTrackers = await fetchTrackers();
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
if (extraTrackers.length) {
    torrentOptions.announce = extraTrackers;
}
if (options.path === "memory") {
    torrentOptions.store = memoryChunkStore;
}
const torrent = client.add(options.torrentId, torrentOptions);
torrent.on('infoHash', () => log('信息哈希：', torrent.infoHash));
torrent.on('metadata', () => {
    log('元数据已下载');
    writeTorrentFile(torrent);
});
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
}
function startPlayback() {
    log('已就绪，开始播放');
    const port = (server?.server?.address()).port;
    const fileUrl = (file) => `http://localhost:${port}/webtorrent/${torrent.infoHash}/${file.path.replace(/\\/g, '/').split('/').map(encodeURI).join('/')}`;
    // 字幕扩展名（与 mpv 的 sub-auto-exts 默认值一致）
    const SUB_EXTS = new Set(['ass', 'idx', 'lrc', 'mks', 'pgs', 'rt', 'sbv', 'scc', 'smi', 'srt', 'srv3', 'ssa', 'sub', 'sup', 'utf', 'utf-8', 'utf8', 'vtt', 'ytt']);
    // 非媒体文件（图片/文本/附件等）不加入播放列表
    const MEDIA_EXTS = new Set(['3g2', '3gp', 'aac', 'ac3', 'aif', 'aiff', 'alac', 'amr', 'ape', 'asf', 'avi', 'dts', 'eac3', 'flac', 'flv', 'm2ts', 'm4a', 'm4v', 'mka', 'mkv', 'mov', 'mp2', 'mp3', 'mp4', 'mpe', 'mpeg', 'mpg', 'mts', 'oga', 'ogg', 'ogm', 'ogv', 'opus', 'rm', 'rmvb', 'ts', 'vob', 'wav', 'webm', 'wma', 'wmv', 'wtv']);
    const fileExt = (name) => {
        const i = name.lastIndexOf('.');
        return i > 0 ? name.slice(i + 1).toLowerCase() : '';
    };
    const fileStem = (name) => name.replace(/\.[^./\\]+$/, '').toLowerCase();
    const isSubtitle = (file) => SUB_EXTS.has(fileExt(file.name));
    const allFiles = [...torrent.files];
    // 播放列表只放媒体文件，字幕单独处理（否则会被当作无法播放的播放项）
    const mediaFiles = allFiles.filter(f => MEDIA_EXTS.has(fileExt(f.name))).sort((a, b) => a.path.localeCompare(b.path, undefined, { numeric: true }));
    const subFiles = allFiles.filter(isSubtitle);
    const playlist = mediaFiles.length ? mediaFiles.map(fileUrl) : allFiles.filter(f => !isSubtitle(f)).map(fileUrl);
    void (jsonIpc.command('script-message-to', 'webtorrent', 'playlist', JSON.stringify(playlist)));
    // 只为名称匹配的字幕对应到视频；字幕下载完整后才通知 mpv 添加字幕
    for (const sub of subFiles) {
        const subStem = fileStem(sub.name);
        const video = mediaFiles.find(m => {
            const ms = fileStem(m.name);
            return subStem === ms || subStem.startsWith(ms + '.') || subStem.startsWith(ms + '-');
        });
        if (!video) {
            log('字幕名称不匹配任何视频，已忽略：', sub.name);
            continue;
        }
        const notify = () => {
            log('字幕已下载完成：', sub.name);
            void (jsonIpc.command('script-message-to', 'webtorrent', 'subtitle', JSON.stringify({ media: fileUrl(video), url: fileUrl(sub), name: sub.name })));
        };
        // 加快字幕下载（提高选择优先级）
        try {
            sub.select(1);
        } catch (_) { }
        if (sub.done || sub.progress >= 1) {
            notify();
        } else {
            sub.once('done', notify);
        }
    }
}
function sendOverlay() {
    const B = (text) => '{\\b1}' + text + '{\\b0}';
    const raw = (text) => assStop + text.replace(/\$/g, '$$$$') + assStart;
    const bar = buildProgressBar(torrent.pieces);
    const progress = Math.floor(Math.max(Math.min(torrent.progress, 1), 0) * 1000) / 10;
    const downloaded = formatNumber(torrent.downloaded, 'B', 2);
    const uploaded = formatNumber(torrent.uploaded, 'B', 2);
    const size = formatNumber(torrent.length, 'B', 2);
    const timeRemaining = torrent.timeRemaining ? formatNumber(torrent.timeRemaining, 'ms', 1) : '';
    const download = formatNumber(torrent.downloadSpeed, 'B', 2) + '/s';
    const upload = formatNumber(torrent.uploadSpeed, 'B', 2) + '/s';
    const ratio = torrent.uploaded / torrent.downloaded;
    const lines = [
        `${B('种子：')}  ${raw(torrent.name ?? torrent.infoHash ?? '')}`,
        `  ${B('进度：')}  ${bar}  ${progress === 100 ? progress : progress.toFixed(1)}%`,
        `  ${B('已下载：')}  ${downloaded.padEnd(10, '\u2003')}  ${B('大小：')}  ${size.padEnd(10, '\u2003')}  ${B('已上传：')}  ${uploaded}`,
        `  ${B('下载：')}  ${download.padEnd(10, '\u2003')}  ${B('上传：')}  ${upload}`,
        `  ${B('剩余时间：')}  ${timeRemaining}`,
        `  ${B('分享率：')}  ${(ratio || 0).toFixed(2)}`,
        `  ${B('节点：')}  ${torrent.numPeers}`,
    ];
    if (currentFile) {
        const match = /http:\/\/localhost:\d+\/webtorrent\/(.+)/.exec(currentFile);
        const pathname = match?.[1];
        if (pathname) {
            const [, ..._filePath] = pathname.split('/');
            const filePath = decodeURI(_filePath.join('/'));
            const file = torrent.files.find(file => file.path.replace(/\\/g, '/') === filePath);
            if (file) {
                const startPiece = Math.floor(file.offset / torrent.pieceLength | 0);
                const endPiece = Math.ceil((file.offset + file.length - 1) / torrent.pieceLength | 0);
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
        }
    }
    void (jsonIpc.command('script-message-to', 'webtorrent', 'osd-data', assStart + textStyle + lines.join('\n') + assStop));
}
function formatNumber(value, unit, fractionDigits = 0) {
    value = value || 0;
    const res = convert(value).from(unit).toBest();
    return res.val.toFixed(fractionDigits) + ' ' + res.unit;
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
