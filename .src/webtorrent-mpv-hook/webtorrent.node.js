import WebTorrent from 'webtorrent';
import memoryChunkStore from 'memory-chunk-store';
import parseTorrent from 'parse-torrent';
import net from 'net';
import fs from 'node:fs';
import path from 'node:path';
import convert from 'convert-units';

// mpv JSON IPC 客户端：按行缓冲响应。
// mpv-json-ipc 直接对每个 data chunk 做 split('\n')，响应跨 chunk 时会被丢弃，
// 导致 Promise 永不结束（如 pollSeekState 卡在 seekPollBusy）；这里改为累积到完整行再解析，
// 并在连接关闭时结束所有挂起请求。
class MpvIpcClient {
    constructor(socket) {
        this.socket = socket;
        this.nextId = 0;
        this.pending = new Map();
        this.buffer = '';
        this.closed = false;
        socket.setEncoding('utf8');
        socket.on('data', (chunk) => this.onData(chunk));
    }
    onData(chunk) {
        this.buffer += chunk;
        let index;
        while ((index = this.buffer.indexOf('\n')) >= 0) {
            const line = this.buffer.slice(0, index).trim();
            this.buffer = this.buffer.slice(index + 1);
            if (!line) continue;
            let message;
            try {
                message = JSON.parse(line);
            } catch (_) {
                continue;
            }
            if (!message || typeof message.request_id !== 'number') continue;
            const resolve = this.pending.get(message.request_id);
            if (!resolve) continue;
            this.pending.delete(message.request_id);
            resolve(message);
        }
    }
    command(...args) {
        if (this.closed) return Promise.resolve({ error: 'disconnected' });
        this.nextId = (this.nextId + 1) >>> 0;
        if (this.nextId === 0) this.nextId = 1;
        const id = this.nextId;
        const payload = JSON.stringify({ command: args, request_id: id }) + '\n';
        return new Promise((resolve) => {
            this.pending.set(id, resolve);
            try {
                this.socket.write(payload);
            } catch (_) {
                this.pending.delete(id);
                resolve({ error: 'disconnected' });
            }
        });
    }
    close() {
        if (this.closed) return;
        this.closed = true;
        this.buffer = '';
        for (const resolve of this.pending.values()) resolve({ error: 'disconnected' });
        this.pending.clear();
    }
}

process.title = 'webtorrent-mpv-hook';
process.on('SIGINT', exit);
process.on('SIGTERM', exit);
// 忽略 tracker HTTP 请求的瞬时网络错误，避免 Node 进程退出导致本地 HTTP 流中断：
// - 超时/中止：AbortError / TimeoutError
// - 读取响应体时连接被对端关闭：undici 的 TypeError: terminated（cause.code=UND_ERR_SOCKET 等）
// - bittorrent-tracker 在响应体读完后会调用 controller.abort()，也会产生类似错误
function isIgnorableRejection(reason) {
    if (!reason) return false;
    const name = reason.name;
    if (name === 'AbortError' || name === 'TimeoutError') return true;
    if (reason instanceof TypeError && reason.message === 'terminated') return true;
    const code = reason.code || (reason.cause && reason.cause.code);
    return code === 'UND_ERR_SOCKET' || code === 'UND_ERR_CLOSED' ||
        code === 'UND_ERR_ABORTED' || code === 'ECONNRESET' || code === 'EPIPE';
}
process.on('uncaughtException', (err) => {
    if (isIgnorableRejection(err)) {
        return;
    }
    error(err);
});
process.on('unhandledRejection', (reason) => {
    if (isIgnorableRejection(reason)) {
        return;
    }
    error(reason);
});
const options = JSON.parse(process.argv[2] ?? '{}');
if (typeof options.socketName !== 'string' || !options.socketName) {
    console.error('缺少 socketName 参数');
    process.exit(1);
}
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
// 连接 mpv 后创建的周期轮询定时器（退出时清理）
const intervals = [];
// torrent 就绪时 HTTP 服务器可能还没监听完成（如端口被占用后重建），此时延后到 listening
let pendingStartPlayback = false;
let playbackStarted = false;
let currentFile;
// 播放位置（秒）与当前文件时长（秒），每 500ms 从 mpv 读取
let currentTimePos = 0;
let currentDuration = 0;
// 浮层下载/上传速度：按实际流量计数（torrent.downloaded / torrent.uploaded）在最近几秒的
// 滑动窗口内采样。不用 torrent.downloadSpeed / uploadSpeed：它们统计 peer 连接上的全部原始
// 协议字节（含协议消息），完成后做种时仍会因对方的 request/have 等消息显示几百 B/s。
let payloadDownloadSpeed = 0;
let payloadUploadSpeed = 0;
// [{ t: 毫秒时间戳, downloaded, uploaded }] 滑动窗口采样
const payloadSpeedSamples = [];
const PAYLOAD_SPEED_WINDOW_MS = 5000;
let overlayWasReady = false;
// 当前播放位置对应的下载优先级选择区间（null 表示未设置）
let playbackSelection = null;
// 上一轮设置的 critical 区间（用于下一轮清理）
let lastCritical = null;
// 已经提示过 _selections 不存在（避免刷屏）
let warnedNoSelections = false;
// 活动 HTTP 响应：req -> { req, file, iterator, url, rangeStart, createdAt }
const activeReads = new Map();
// 需要以 416 拒绝一次的重试请求（解除 seek 卡住用）
const pendingRejects = [];
// 当前被 HTTP 读取阻塞的 piece（保护其 critical 标记不被清理）
const starvedPieces = new Set();
// 当前 HTTP 读取阻塞 piece 的最高优先级选区
let readSelection = null;
// 阻塞 piece 的下载进度：piece -> { missing, at（最近一次 missing 减少的时间，0 表示还没观察到进展） }
const blockedPieceProgress = new Map();
// mpv seeking 状态轮询结果（seeking 属性在播放初始化前不可用，视为 false）
let seekingActive = false;
let cacheDuration = 0;
let seekingSince = 0;
let lastSeekingPos = NaN;
let lastSeekAbortAt = 0;
let seekPollBusy = false;
// tracker 状态：已收到过 announce 响应的 tracker 地址 -> 最后响应时间
const trackerConnected = new Map();
// 已绑定过 update 事件的 tracker client（重建 discovery 后会换新实例）
let trackedTrackerClient = null;
// 当前位置之后预取的 piece 数（约 30 秒）
const PLAYBACK_PRIORITY = 10;
const PLAYBACK_PREFETCH_PIECES = 50;
// 当前 HTTP 读取阻塞 piece 的优先级（高于播放位置选区）
const READ_PRIORITY = 20;
// seek 卡住检测：轮询间隔、判定延迟、解除后的冷却时间
const SEEK_POLL_MS = 200;
const SEEK_UNBLOCK_DELAY_MS = 500;
const SEEK_UNBLOCK_COOLDOWN_MS = 2000;
// seek 目标就在阻塞分片附近时，分片超过该时长没有下载进展才解除阻塞
const SEEK_PIECE_STALL_MS = 3000;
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

// .torrent 缓存目录（options.torrent_path 未设置时用 <path>/.torrent；memory 模式不缓存）
function torrentCacheDir() {
    if (options.torrent_path) return options.torrent_path;
    if (options.path !== 'memory') return path.join(options.path, '.torrent');
    return '';
}
function sanitizeTorrentBase(name, fallback) {
    const s = name == null ? '' : String(name);
    return s.replace(/[<>:"/\\|?*\x00-\x1f]/g, '_').trim() || String(fallback || '');
}
// 将 .torrent 元数据缓存到 .torrent 目录
function writeTorrentFile(torrent) {
    try {
        if (!torrent.torrentFile) return;
        const dir = torrentCacheDir();
        if (!dir) return;
        fs.mkdirSync(dir, { recursive: true });
        const base = sanitizeTorrentBase(torrent.name, '') || sanitizeTorrentBase(torrent.infoHash, 'unknown');
        const file = path.join(dir, base + '.torrent');
        fs.writeFileSync(file, torrent.torrentFile);
        log('已缓存 .torrent 文件：', file);
    } catch (e) {
        log('缓存 .torrent 文件失败：' + ((e && e.message) || e));
    }
}
function isMagnetOrInfoHash(id) {
    if (typeof id !== 'string') return false;
    const s = id.trim();
    return /^(stream-)?magnet:/i.test(s) || /^[a-f0-9]{40}$/i.test(s) || /^[a-z2-7]{32}$/i.test(s);
}
// 磁力 / info-hash 输入：若 .torrent 缓存里有同一 infoHash 的元数据则直接使用，
// 不再依赖网络 peer 提供 metadata（否则无 peer 时会一直停在 0% 且无法开始播放）
async function findCachedTorrent(torrentId) {
    if (!isMagnetOrInfoHash(torrentId)) return null;
    let parsedInput;
    try {
        parsedInput = await parseTorrent(torrentId.trim());
    } catch (_) {
        return null;
    }
    if (!parsedInput || !parsedInput.infoHash) return null;
    // 已有完整元数据的 input 不需要查缓存
    if (parsedInput.info || parsedInput.files) return null;
    const dir = torrentCacheDir();
    if (!dir) return null;
    const wanted = String(parsedInput.infoHash).toLowerCase();
    const candidates = [];
    const nameGuess = sanitizeTorrentBase(parsedInput.name, '');
    if (nameGuess) candidates.push(path.join(dir, nameGuess + '.torrent'));
    candidates.push(path.join(dir, parsedInput.infoHash + '.torrent'));
    try {
        for (const entry of await fs.promises.readdir(dir)) {
            if (/\.torrent$/i.test(entry)) candidates.push(path.join(dir, entry));
        }
    } catch (_) { }
    const seen = new Set();
    for (const file of candidates) {
        if (seen.has(file)) continue;
        seen.add(file);
        let buffer;
        try {
            buffer = await fs.promises.readFile(file);
        } catch (_) {
            continue;
        }
        let parsed;
        try {
            parsed = await parseTorrent(buffer);
        } catch (_) {
            continue;
        }
        if (parsed && parsed.infoHash && parsed.files &&
            String(parsed.infoHash).toLowerCase() === wanted) {
            return { file, buffer, parsed, announce: parsedInput.announce || [] };
        }
    }
    return null;
}

// 先用静态 trackers 立即启动播放（不等待网络），动态 tracker 列表在后台拉取后追加
const staticTrackers = splitList(options.trackers);
const torrentOptions = {
    path: options.path,
};
if (staticTrackers.length) {
    torrentOptions.announce = staticTrackers;
}
if (options.path === "memory") {
    torrentOptions.store = memoryChunkStore;
}
// 磁力 / info-hash 输入优先使用本地缓存的 .torrent 元数据（无需等待网络 metadata）。
// 注意：必须在 connectMpv() / client.add 之前 await，避免 IPC socket 连接回调先于 torrent 初始化。
let torrentId = options.torrentId;
const cachedTorrent = await findCachedTorrent(options.torrentId);
if (cachedTorrent) {
    torrentId = cachedTorrent.buffer;
    const mergedAnnounce = [...new Set([
        ...(torrentOptions.announce || []),
        ...(cachedTorrent.parsed.announce || []),
        ...cachedTorrent.announce
    ])];
    if (mergedAnnounce.length) torrentOptions.announce = mergedAnnounce;
}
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
const torrent = client.add(torrentId, torrentOptions);
if (cachedTorrent) {
    log('使用缓存的 .torrent 元数据：', cachedTorrent.file);
}
// 禁用 webtorrent 的 “被 choke 5 秒即断连” 启发式（lib/torrent.js onChokeTimeout）：
// 该判断用 _numQueued（待连接排队 peer 数）与 _numConns - numPeers 比较；
// 合并大量 tracker（.torrent 缓存已含上百个）+ DHT/PEX 后 _numQueued 长期数百，
// 而已连接数只有十几，条件恒成立。公共 swarm 中 peer 初始 choke 后通常要等
// 10s+ 的 rechoke 轮转才可能 unchoke，5 秒到期就断开导致节点数锯齿状跳动
// （如 16~22 来回跳）并反复丢弃即将上传的节点、下载速度随之抖动。
// 这里让该条件不成立；连接槽占满时改由 pruneChokedWires() 温和清理长时间被 choke 的连接。
try {
    Object.defineProperty(torrent, '_numQueued', {
        configurable: true,
        get: () => -Infinity,
    });
}
catch (e) {
    log('禁用 choke 超时断连失败：' + ((e && e.message) || e));
}
// 记录每条连接持续被 choke 的起始时间（连接槽紧张时用于清理）
const chokedSince = new WeakMap();
torrent.on('wire', (wire) => {
    if (wire.type === 'webSeed') return;
    if (wire.peerChoking) chokedSince.set(wire, Date.now());
    wire.on('choke', () => {
        if (!chokedSince.has(wire)) chokedSince.set(wire, Date.now());
    });
    wire.on('unchoke', () => {
        chokedSince.delete(wire);
    });
    wire.on('close', () => {
        chokedSince.delete(wire);
    });
});
const PRUNE_CHOKED_AFTER_MS = 45000;
const PRUNE_INTERVAL_MS = 5000;
function pruneChokedWires() {
    if (!torrent.ready || torrent.destroyed) return;
    const maxConns = Number(client.maxConns) || 55;
    const active = (torrent._numConns || 0) + (torrent._numPending || 0);
    if (active < maxConns) return;
    if (!torrent._queue || torrent._queue.length === 0) return;
    const now = Date.now();
    const candidates = torrent.wires
        .filter(wire => wire.type !== 'webSeed' && wire.peerChoking && wire.amInterested &&
            chokedSince.has(wire) && now - chokedSince.get(wire) >= PRUNE_CHOKED_AFTER_MS)
        .sort((a, b) => chokedSince.get(a) - chokedSince.get(b));
    for (const wire of candidates.slice(0, 2)) {
        chokedSince.delete(wire);
        try {
            log('清理长时间被 choke 的节点：', wire.remoteAddress || wire._debugId || '');
            wire.destroy();
        }
        catch (_) { }
    }
}
setInterval(pruneChokedWires, PRUNE_INTERVAL_MS);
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
function createServer() {
    const s = client.createServer();
    s.server.on('error', (err) => serverError(s, err));
    s.server.once('listening', () => {
        if (server !== s) return;
        if (pendingStartPlayback) {
            pendingStartPlayback = false;
            startPlayback();
        }
    });
    // 拦截 onRequest：对解除阻塞时的重试请求返回 416，让 mpv 的 curl 流立即进入
    // 出错状态并唤醒阻塞在读取上的 demuxer 线程，去执行已排队的 seek
    const origOnRequest = s.onRequest;
    if (typeof origOnRequest === 'function') {
        s.onRequest = function (req, cb) {
            if (consumePendingReject(req)) {
                cb({ status: 416, headers: { 'Content-Type': 'text/plain' }, body: '' });
                return;
            }
            return origOnRequest.call(this, req, cb);
        };
    }
    return s;
}
let server = null;
function startServer(port) {
    server = createServer();
    server.listen(port);
}
function serverError(s, err) {
    if (err && (err.code === 'EADDRINUSE' || err.code === 'EACCES')) {
        s.server.removeAllListeners('error');
        if (server === s) server = null;
        s.destroy();
        if (!client._server || client._server === s) client._server = undefined;
        // 端口被占用时换随机端口
        startServer(0);
        return;
    }
    return error(err);
}
startServer(Number(options.port) || 0);
function connectMpv() {
    socket = net.createConnection(options.socketName);
    socket.unref();
    jsonIpc = new MpvIpcClient(socket);
    socket.on('connect', () => {
        updateCurrentFile();
        sendOverlay();
        intervals.push(setInterval(updateCurrentFile, 500));
        intervals.push(setInterval(sendOverlay, 500));
        intervals.push(setInterval(updatePlaybackSelection, 500));
        intervals.push(setInterval(pollSeekState, SEEK_POLL_MS));
        if (torrent.ready) {
            startPlayback();
        }
        else {
            torrent.once('ready', startPlayback);
        }
    });
    socket.on('error', (err) => {
        if (!exiting) error(err);
    });
    socket.on('close', () => {
        if (!exiting) exit();
    });
}
function ipcCommand(...args) {
    if (!jsonIpc) return Promise.resolve({});
    return jsonIpc.command(...args).catch(() => ({}));
}
function updateCurrentFile() {
    void (ipcCommand('get_property', 'path').then(res => currentFile = res.data));
    void (ipcCommand('get_property', 'time-pos').then(res => {
        const v = Number(res.data);
        if (Number.isFinite(v) && v >= 0) currentTimePos = v;
    }));
    void (ipcCommand('get_property', 'duration').then(res => {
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
    let filePath;
    try {
        filePath = decodeURIComponent(filePathParts.join('/'));
    } catch (_) {
        return null;
    }
    return torrent.files.find(file => file.path.replace(/\\/g, '/') === filePath) || null;
}
// 按播放进度调整下载选择：优先下载播放位置之后的 piece，避免带宽被后面的内容占满导致卡在前面
// 注意：webtorrent 的 trySelectWire 在请求窗口满后会调用 shufflePriority，把“非零优先级”的
// 选区当作一组轮换（swap），会把我们的选区挤到后面；因此需要在下载事件中重新按优先级排序
function resortSelections() {
    const list = torrent._selections;
    const items = list?._items;
    if (!items) return;
    const hasPlayback = playbackSelection && items.includes(playbackSelection);
    const hasRead = readSelection && items.includes(readSelection);
    if (!hasPlayback && !hasRead) return;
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
        // 清理上一轮的 critical 标记（webtorrent 的 critical() 只增不清）；
        // 保留当前 HTTP 读取阻塞 piece 的 critical 标记（FileIterator 也在等它）
        if (Array.isArray(torrent._critical) && lastCritical) {
            for (let k = lastCritical.from; k <= lastCritical.to; k++) {
                if (!starvedPieces.has(k)) torrent._critical[k] = false;
            }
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
        for (let k = lastCritical.from; k <= lastCritical.to; k++) {
            if (!starvedPieces.has(k)) torrent._critical[k] = false;
        }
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
function parseRangeStart(header) {
    if (!header) return 0;
    const m = /bytes=(\d+)-/.exec(String(header));
    return m ? Number(m[1]) : 0;
}
// 记录每个 HTTP 响应对应的 FileIterator，用于判断它是否阻塞在缺失 piece 上
function bindFileStreamTracking() {
    for (const file of torrent.files || []) {
        if (file.__wtTracked) continue;
        file.__wtTracked = true;
        file.on('iterator', ({ iterator, req }) => {
            if (!req || !iterator) return;
            const rec = {
                req,
                file,
                iterator,
                url: req.url,
                rangeStart: parseRangeStart(req.headers?.range),
                createdAt: Date.now()
            };
            activeReads.set(req, rec);
            const cleanup = () => {
                if (activeReads.get(req) === rec) activeReads.delete(req);
            };
            if (req.socket) req.socket.once('close', cleanup);
        });
    }
}
// FileIterator 阻塞等待的 piece 索引（非 FileIterator 或未阻塞返回 -1）
function getBlockedPiece(iterator) {
    if (!iterator || iterator.destroyed) return -1;
    if (typeof iterator._piece !== 'number' || typeof iterator._pieceLength !== 'number') return -1;
    if (iterator._missing <= 0) return -1;
    const current = iterator._piece - 1;
    if (current < iterator._startPiece || current > iterator._endPiece) return -1;
    if (!torrent.bitfield || torrent.bitfield.get(current)) return -1;
    return current;
}
function getStarvedReads(file) {
    const out = [];
    for (const [req, rec] of activeReads) {
        const socket = req.socket;
        if (!socket || socket.destroyed || (rec.iterator && rec.iterator.destroyed)) {
            activeReads.delete(req);
            continue;
        }
        if (file && rec.file !== file) continue;
        const piece = getBlockedPiece(rec.iterator);
        if (piece >= 0) out.push({ rec, piece });
    }
    out.sort((a, b) => a.piece - b.piece);
    return out;
}
// 用最高优先级单独选中阻塞读取的 piece，避免 rarest 策略把它排在其它缺失 piece 后面
function updateReadSelection() {
    if (!torrent.ready || torrent.destroyed) return;
    const file = getCurrentPlaybackFile();
    const starved = getStarvedReads(file);
    updateBlockedProgress(starved);
    starvedPieces.clear();
    for (const s of starved) starvedPieces.add(s.piece);
    const blocked = starved.length ? starved[0].piece : -1;
    const list = torrent._selections;
    const items = list?._items;
    if (!items) return;
    let item = readSelection;
    if (item && !items.includes(item)) item = null;
    if (blocked < 0) {
        if (item) {
            const i = items.indexOf(item);
            if (i >= 0) items.splice(i, 1);
            readSelection = null;
            torrent._updateSelections();
        }
        readSelection = null;
        return;
    }
    if (item && item.from === blocked && item.to === blocked) return;
    if (item) {
        item.from = blocked;
        item.to = blocked;
        item.offset = 0;
    }
    else {
        item = { from: blocked, to: blocked, offset: 0, priority: READ_PRIORITY, notify: null, isStreamSelection: false };
        items.push(item);
    }
    readSelection = item;
    try {
        list.sort((a, b) => (b.priority || 0) - (a.priority || 0));
        torrent._updateSelections();
    }
    catch (_) { }
}
function consumePendingReject(req) {
    if (!pendingRejects.length) return false;
    const now = Date.now();
    for (let i = pendingRejects.length - 1; i >= 0; i--) {
        if (pendingRejects[i].expires < now) pendingRejects.splice(i, 1);
    }
    if (!pendingRejects.length) return false;
    const start = parseRangeStart(req.headers?.range);
    for (let i = 0; i < pendingRejects.length; i++) {
        const r = pendingRejects[i];
        if (r.url === req.url && start >= r.min && start <= r.max) {
            pendingRejects.splice(i, 1);
            return true;
        }
    }
    return false;
}
// seek 卡住时解除阻塞：
// mpv 的 demuxer 线程阻塞在 HTTP 流读取上时无法执行已排队的 seek。断开该响应连接后，
// mpv 的 curl 流会自动从当前读取位置重试一次请求；用 416 拒绝这次重试，curl 流随即
// 进入出错状态并唤醒 demuxer 线程，排队的 seek 得以执行（新请求发往 seek 目标）。
function abortStarvedRead(rec, piece) {
    const blockedRel = Math.max(0, piece * torrent.pieceLength - rec.file.offset);
    const min = rec.rangeStart;
    const max = Math.max(min, blockedRel);
    pendingRejects.push({ url: rec.url, min, max, expires: Date.now() + 3000 });
    activeReads.delete(rec.req);
    try {
        rec.req.socket?.destroy();
    }
    catch (_) { }
}
// 跟踪阻塞 piece 的下载进度（missing 持续减少说明下载正常，读操作会自然解除阻塞）
function updateBlockedProgress(starved) {
    const now = Date.now();
    const seen = new Set();
    for (const { piece } of starved) {
        seen.add(piece);
        const pieceObj = torrent.pieces && torrent.pieces[piece];
        const missing = pieceObj ? pieceObj.missing : 0;
        const prev = blockedPieceProgress.get(piece);
        if (!prev) {
            blockedPieceProgress.set(piece, { missing, at: 0 });
        }
        else if (missing < prev.missing) {
            prev.missing = missing;
            prev.at = now;
        }
        else {
            prev.missing = missing;
        }
    }
    for (const key of blockedPieceProgress.keys()) {
        if (!seen.has(key)) blockedPieceProgress.delete(key);
    }
}
// seek 目标时间按线性比例粗估字节位置，判断是否落在阻塞分片附近（±2 个分片）
function isSeekTargetNearPiece(file, piece) {
    if (!file || !Number.isFinite(lastSeekingPos) || !(currentDuration > 0)) return false;
    const frac = Math.max(0, Math.min(1, lastSeekingPos / currentDuration));
    const est = file.offset + Math.floor(frac * file.length);
    const pieceStart = piece * torrent.pieceLength;
    const pieceEnd = pieceStart + torrent.pieceLength;
    const margin = torrent.pieceLength * 2;
    return est >= pieceStart - margin && est <= pieceEnd + margin;
}
function checkSeekWatchdog() {
    const now = Date.now();
    if (!seekingActive || !seekingSince) return;
    if (now - seekingSince < SEEK_UNBLOCK_DELAY_MS) return;
    if (now - lastSeekAbortAt < SEEK_UNBLOCK_COOLDOWN_MS) return;
    // demuxer 缓存非空时多半是缓存内 seek（会自行完成），不干预
    if (cacheDuration > 0.5) return;
    const file = getCurrentPlaybackFile();
    if (!file) return;
    // 只处理 seek 之前就存在、且阻塞在缺失 piece 上的响应；seek 发起后新建的请求不动
    const starved = getStarvedReads(file).filter(({ rec }) => rec.createdAt < seekingSince);
    if (!starved.length) return;
    // 目标就在阻塞分片附近且分片仍在下载：先等分片下完（读操作自然解除阻塞），
    // 否则中途 416 会让 FFmpeg 进入 sticky EOF，seek 读取失败后 loop-file 会跳回开头。
    // 目标在别处或分片下载停滞时按原逻辑解除阻塞。
    if (starved.every(({ piece }) => {
        if (!isSeekTargetNearPiece(file, piece)) return false;
        const prog = blockedPieceProgress.get(piece);
        return !!prog && prog.at > 0 && now - prog.at < SEEK_PIECE_STALL_MS;
    })) {
        return;
    }
    for (const { rec, piece } of starved) abortStarvedRead(rec, piece);
    lastSeekAbortAt = now;
    log('seek 等待数据阻塞，已断开阻塞的 HTTP 读取');
}
function pollSeekState() {
    if (exiting || !jsonIpc) return;
    if (!seekPollBusy) {
        seekPollBusy = true;
        void (async () => {
            try {
                const [seekRes, cacheRes, posRes] = await Promise.all([
                    ipcCommand('get_property', 'seeking'),
                    ipcCommand('get_property', 'demuxer-cache-duration'),
                    ipcCommand('get_property', 'time-pos')
                ]);
                seekingActive = !!(seekRes && seekRes.data === true);
                const cd = Number(cacheRes && cacheRes.data);
                cacheDuration = Number.isFinite(cd) ? cd : 0;
                const tpRaw = Number(posRes && posRes.data);
                const tp = Number.isFinite(tpRaw) ? tpRaw : NaN;
                if (seekingActive) {
                    // seeking 期间 time-pos 等于 seek 目标；目标变化说明又发起了新的 seek，重新计时
                    const newTarget = Number.isFinite(tp) && Number.isFinite(lastSeekingPos) &&
                        Math.abs(tp - lastSeekingPos) > 0.5;
                    if (!seekingSince || newTarget) seekingSince = Date.now();
                    lastSeekingPos = tp;
                }
                else {
                    seekingSince = 0;
                    lastSeekingPos = NaN;
                }
            }
            catch (_) { }
            finally {
                seekPollBusy = false;
            }
        })();
    }
    updateReadSelection();
    checkSeekWatchdog();
}
function startPlayback() {
    if (playbackStarted) return;
    const address = server && server.server ? server.server.address() : null;
    const port = address && typeof address === 'object' ? address.port : 0;
    if (!port) {
        // HTTP 服务器尚未监听完成（或端口被占用后正在重建），等 listening 后再开始
        pendingStartPlayback = true;
        return;
    }
    playbackStarted = true;
    log('已就绪，开始播放');
    bindFileStreamTracking();
    const encodePath = (p) => p.replace(/\\/g, '/').split('/').map(encodeURIComponent).join('/');
    const fileUrl = (file) => `http://localhost:${port}/webtorrent/${torrent.infoHash}/${encodePath(file.path)}`;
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
    void (ipcCommand('script-message-to', 'webtorrent', 'playlist', JSON.stringify(playlist)));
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
                void (ipcCommand('script-message-to', 'webtorrent', messageName, JSON.stringify({ media: fileUrl(video), url: fileUrl(file), name: file.name })));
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
    const raw = (text) => assStop + String(text ?? '').replace(/\$/g, '$$$$') + assStart;
    const bar = buildProgressBar(torrent.pieces);
    const progress = Math.floor(Math.max(Math.min(torrent.progress, 1), 0) * 1000) / 10;
    const downloadedBytes = torrent.downloaded || 0;
    const uploadedBytes = torrent.uploaded || 0;
    const now = Date.now();
    if (!torrent.ready || !overlayWasReady) {
        // 元数据/本地缓存校验阶段 bitfield 逐步置位不是网络下载，重置基线
        overlayWasReady = !!(torrent.ready);
        payloadDownloadSpeed = 0;
        payloadUploadSpeed = 0;
        payloadSpeedSamples.length = 0;
        payloadSpeedSamples.push({ t: now, downloaded: downloadedBytes, uploaded: uploadedBytes });
    }
    else {
        payloadSpeedSamples.push({ t: now, downloaded: downloadedBytes, uploaded: uploadedBytes });
        while (payloadSpeedSamples.length > 2 &&
            now - payloadSpeedSamples[0].t > PAYLOAD_SPEED_WINDOW_MS) {
            payloadSpeedSamples.shift();
        }
        const first = payloadSpeedSamples[0];
        const dt = (now - first.t) / 1000;
        if (dt > 0.1) {
            // 用窗口平均值而非 500ms 瞬时增量：块到达是突发的，瞬时值会在 0 和峰值间跳动
            payloadDownloadSpeed = Math.max(0, downloadedBytes - first.downloaded) / dt;
            payloadUploadSpeed = Math.max(0, uploadedBytes - first.uploaded) / dt;
        }
    }
    const downloaded = formatNumber(downloadedBytes, 'B', 2);
    const uploaded = formatNumber(uploadedBytes, 'B', 2);
    const size = formatNumber(torrent.length, 'B', 2);
    const remainingMs = !torrent.done && payloadDownloadSpeed > 0 && torrent.length > downloadedBytes
        ? ((torrent.length - downloadedBytes) / payloadDownloadSpeed) * 1000
        : 0;
    const timeRemaining = Number.isFinite(remainingMs) && remainingMs > 0 ? formatDuration(remainingMs) : '';
    const download = formatNumber(payloadDownloadSpeed, 'B', 2) + '/s';
    const upload = formatNumber(payloadUploadSpeed, 'B', 2) + '/s';
    const ratio = downloadedBytes > 0 ? uploadedBytes / downloadedBytes : 0;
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
    void (ipcCommand('script-message-to', 'webtorrent', 'osd-data', assStart + textStyle + lines.join('\n') + assStop));
    void (ipcCommand('script-message-to', 'webtorrent', 'files-data', assStart + textStyle + filesText + assStop));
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
    if (s < 59.95) return s.toFixed(1) + ' s';
    const totalSec = Math.round(s);
    const totalMin = Math.floor(totalSec / 60);
    if (totalMin < 60) return totalMin + ' min ' + (totalSec % 60) + ' s';
    const totalHour = Math.floor(totalMin / 60);
    if (totalHour < 24) return totalHour + ' h ' + (totalMin % 60) + ' min';
    return (totalHour / 24).toFixed(1) + ' d';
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
    void ipcCommand('script-message-to', 'webtorrent', 'info', ...args);
}
function exit() {
    if (exiting) {
        return;
    }
    exiting = true;
    stopPlaybackSelection();
    process.removeListener('SIGINT', exit);
    process.removeListener('SIGTERM', exit);
    for (const handle of intervals) clearInterval(handle);
    intervals.length = 0;
    if (jsonIpc) jsonIpc.close();
    const finish = () => {
        try {
            client.destroy(() => {
                process.exit(0);
            });
        } catch (_) {
            process.exit(0);
        }
    };
    if (server) {
        try {
            server.destroy(() => finish());
        } catch (_) {
            finish();
        }
    } else {
        finish();
    }
}
function error(error) {
    if (!(error instanceof Error)) {
        error = new Error(String(error));
    }
    console.error(error.toString());
    process.exit(1);
}
