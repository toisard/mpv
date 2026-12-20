# WebTorrent 流式播放（webtorrent-mpv-hook）

用 mpv 直接播放磁力链接、info-hash、`.torrent` 文件或 URL：
[`webtorrent-mpv-hook`](https://github.com/mrxdst/webtorrent-mpv-hook)（MIT/Unlicense）。

## 部署方式（便携 Node）

WebTorrent 集成现在作为独立项目放在 `.src/webtorrent-mpv-hook/`，不再依赖
`node_modules/webtorrent-mpv-hook/build/` 里的上游脚本（该包只保留 npm 依赖目录）。
运行时位置由 `sync.mjs` 同步：

- `.src/webtorrent-mpv-hook/webtorrent.js` → `portable_config/scripts/webtorrent.js`（mpv 侧脚本）
- `.src/webtorrent-mpv-hook/webtorrent.node.js` → `node/node_modules/webtorrent-mpv-hook/build/webtorrent.node.js`（Node 侧部署副本）
- `.src/webtorrent-mpv-hook/node_modules` 是指向 `node/node_modules/webtorrent-mpv-hook/node_modules` 的
  目录联接（junction），让 `.src` 下的 Node 脚本能直接解析 webtorrent 等依赖

mpv 侧脚本 `getNodeScriptPath()` 优先直接运行 `.src/webtorrent-mpv-hook/webtorrent.node.js`
（通过 `mp.get_script_file()` 推导项目根目录），这样改完 `.src` 源码即生效。
若该路径或依赖联接不存在，则回退到部署副本。

### 目录结构

```
mpv/
├─ .src/webtorrent-mpv-hook/           # 入库：独立源码（唯一真源）
│  ├─ webtorrent.js                     # mpv 侧脚本源码
│  ├─ webtorrent.node.js                # Node 侧脚本源码
│  ├─ package.json                      # 依赖声明（webtorrent 3.0.21 等）
│  ├─ sync.mjs                          # 同步到运行位置 + 建立依赖联接
│  └─ node_modules -> node/node_modules/webtorrent-mpv-hook/node_modules（junction，不入库）
├─ node/                                # 便携 Node.js（不入库）
│  ├─ node.exe                          # v26.15.1 LTS (win-x64)
│  ├─ npm.cmd / npx.cmd
│  └─ node_modules/
│     └─ webtorrent-mpv-hook/
│        ├─ build/webtorrent.node.js    # Node 侧部署副本（由 sync.mjs 写入）
│        └─ node_modules/               # npm 依赖（webtorrent、mpv-json-ipc、convert-units…）
├─ portable_config/
│  ├─ scripts/webtorrent.js             # mpv 侧脚本运行位置（由 sync.mjs 写入）
│  ├─ script-opts/webtorrent.conf       # 脚本配置（含 tracker 列表）
│  ├─ cache/.torrent/                   # .torrent 缓存目录（不入库）
│  └─ scripts/ipc.lua                   # 提供 input-ipc-server 管道（webtorrent 复用）
└─ doc/webtorrent.md
```

### 安装步骤（重新部署时参考）

```sh
# 1. 下载便携 Node.js（win-x64 zip），解压到播放器根目录的 node/
#    https://nodejs.org/dist/v26.15.1/node-v26.15.1-win-x64.zip

# 2. 安装依赖到便携 node（上游包只作为依赖容器，build/ 里的上游脚本不再使用）
node\npm.cmd install -g --prefix node --ignore-scripts webtorrent-mpv-hook

# 3. 补下载 node-datachannel 原生模块（install 脚本被上一步跳过）
cd node\node_modules\webtorrent-mpv-hook\node_modules\node-datachannel
node\npm.cmd run install
cd ..

# 4. 同步独立源码到运行位置，并建立 .src 的依赖联接
node .src\webtorrent-mpv-hook\sync.mjs
```

修改源码后：改 `.src/webtorrent-mpv-hook/*` → 运行 `node .src/webtorrent-mpv-hook/sync.mjs` 同步。

### 补丁说明

**对上游 `webtorrent.js`（mpv JS 脚本）的补丁：**

1. **node_path 默认值**改为 `~~/../node/node.exe`，并用 `expand-path` 展开
   （`~~` 为 `portable_config`，`~~/../node/node.exe` 即播放器根目录的便携 Node）。
2. **getNodeScriptPath()**：mpv 会把 `scripts/` 下所有 `.js` 当作 MPV JS 脚本加载，
   因此 `webtorrent.node.js` 不能放在 `scripts/`；改为从
   `options.node_path` 所在目录的 `node_modules/webtorrent-mpv-hook/build/webtorrent.node.js`
   读取。
3. 新增选项 `torrent_path`（`.torrent` 缓存目录，`~~/cache/.torrent`）、
   `trackers`（静态 tracker 列表）、`tracker_lists`（tracker 列表 URL），并展开 `torrent_path`。
4. 移除内置的 `p` 键绑定（改为 `input.conf` 绑定 `webtorrent/toggle-info`）；
   日志/错误信息汉化。
5. **字幕与音轨自动加载**：接收 Node 侧 `subtitle` / `audio` 消息后按当前播放媒体添加外部字幕
   （`sub-add <url> auto`）或外部音轨（`audio-add <url> auto`，语言/标题由 mpv 从文件名推断，文件不改名），
   添加后优先选中匹配 `sub_lang_tokens` 的字幕轨道（默认中文，否则交由 mpv 的 `slang`）。
6. **WebTorrent 流禁用 demuxer 缓存 seek**：`loadfile` 时传入按文件选项
   `demuxer-seekable-cache=no`。读取未下载分片时 HTTP 流会阻塞，看门狗（断开 + 416）
   解除阻塞后 mpv/FFmpeg 会把当前缓存区间标记为 EOF（日志可见 `cached range ... eof=1`）；
   启用缓存 seek 时后续拖动会被当作 in-cache seek 夹到缓存末尾或跳回开头（再被 `loop-file` 拉回 0）。
   禁用后每次 seek 都走底层 HTTP range 请求，可正常跳到其它已下载位置。

**对上游 `webtorrent.node.js`（Node 侧脚本）的补丁：**

1. **`.torrent` 缓存**：`torrent.on('metadata')` 时把 `torrent.torrentFile` 写到
   `options.torrent_path`（默认 `portable_config/cache/.torrent/<名称>.torrent`）。
   再次用磁力链接 / info-hash 打开同一 infoHash 时，启动前会在该目录按 infoHash 查找并直接
   载入缓存的 `.torrent` 元数据（不再依赖网络 peer 提供 metadata，避免无 peer 时一直显示 0%
   且无法播放）；缓存缺失或不匹配时仍按原流程从网络获取元数据。
2. **tracker 注入**：启动时先用静态 `options.trackers` 立即 `client.add(..., { announce })` 启动，
   同时后台拉取 `options.tracker_lists` 的 tracker 列表，合并去重后更新 `torrent.announce`
   并重建 `torrent.discovery`（不阻塞启动；拉取失败不影响已有静态列表）。
   注：bittorrent-tracker 的 http-tracker 对 gzip 响应会在读完响应体后 `abort()`，
   在 Node 原生 fetch（undici）下会产生未处理的 `AbortError`，已在 `unhandledRejection` 中忽略。
3. 浮层文本/日志汉化；剩余时间按 `ms/s/min/h/d` 格式化（速度 0 / 无剩余时间时留空，
   不再显示 `Infinity ns`）；新增 `Tracker： 已响应数/总数` 行（监听 tracker client 的 `update` 事件，
   收到 announce 响应即计入已连接）。
4. **字幕/音轨处理**：播放列表只放视频文件（无视频时退回非字幕媒体文件，纯音频仅无视频时才进列表）；
   字幕与音频文件按名称匹配视频（`视频名.xx.srt` / `视频名-xx.srt` / `视频名.xx.m4a` …，不匹配的忽略），
   下载完整（`done`）后才通知 mpv 添加，多语言字幕/音轨全部加载（中文字幕优先由 mpv 侧选中）。
   文件列表块用便携字体 `霞鹜文楷等宽 轻便版` + ASS 硬空格（`\h`）对齐：中文宽 = 2 × ASCII 宽，
   `✓` 也占 2 单位；未完成用两个 `\h` 占位；进度、大小各自右对齐到固定列宽。
5. **按播放进度分配带宽**：每 500ms 从 mpv 读取 `time-pos` / `duration`，把当前播放位置之后
  约 30 秒（`PLAYBACK_PREFETCH_PIECES=50` 个 piece）提为最高优先级选区（`PLAYBACK_PRIORITY=10`，
  并设 `critical`），位置变化或 seek 后跟着移动，避免带宽被后面部分占满而卡在当前播放位置。
  选区直接插入 `torrent._selections._items`（绕过 `torrent.select` 的 `concatenate` 合并）；
  由于 webtorrent 的 `trySelectWire` → `shufflePriority` 会把所有非零优先级选区作为一组轮换（swap），
  会在 `download`/`verified` 事件及 `_updateWire` 包装中重新按优先级排序，确保选区始终排在最前；
  每轮重新设置 `critical` 时会清除上一轮的 `_critical` 标记（当前 HTTP 读取阻塞的 piece 除外）。
  另外会以更高优先级（`READ_PRIORITY=20`）单独选中 HTTP 响应当前阻塞等待的缺失 piece，
  避免被 rarest-first 策略排在其它缺失 piece 后面。
6. **seek 卡住解除**：mpv 的 demuxer 线程阻塞在 HTTP 响应读取上（等待缺失 piece）时无法执行
  已排队的 seek，表现为 `seeking` 一直为 yes、`demuxer-cache-duration=0`（本地播放器读文件不会
  阻塞，所以直接打开缓存文件能 seek）。Node 侧每 200ms 读取 mpv 的 `seeking` /
  `demuxer-cache-duration` / `time-pos`：当 seeking 持续 ≥500ms 且缓存为空、同时存在 seek 之前
  创建且阻塞在缺失 piece 上的 HTTP 响应时，断开该连接；mpv 的 curl 流会自动从当前读取位置重试
  一次请求，Node 用 416 拒绝这次重试，curl 流随即报错唤醒 demuxer 线程，排队的 seek 得以执行
  并重新请求 seek 目标位置。seek 期间 `time-pos` 等于目标位置，连续 seek（目标变化）会重新计时。
  若 seek 目标落在阻塞分片附近（按时间线性粗估字节位置，±2 个分片）且该分片下载仍在推进
  （`piece.missing` 持续减少，停滞 <3 秒），则先等待分片下完让读操作自然解除阻塞，不主动断开
  （避免 416 让 FFmpeg 进入 sticky EOF，导致目标分片下好后 seek 仍失败）；分片停滞或目标在别处时
  才断开。
7. **浮层下载速度按内容增量滑动窗口采样**：不用 `torrent.downloadSpeed`（它来自 peer 连接
   原始字节流的滑动平均，握手、bitfield/have、request/cancel、unchoke、PEX、keep-alive 等
   协议消息都计入，种子完成后做种时仍会显示几百 B/s），改为每 500ms 采样 `torrent.downloaded`
   （只统计实际内容字节），用最近 5 秒滑动窗口内的平均增量计算速度（块到达是突发的，500ms
   瞬时值会在 0 与峰值之间跳动并导致剩余时间乱跳）；`torrent.ready` 之前的本地校验或元数据
   阶段不计入，`torrent.done` / 已下载量达到总大小时强制归零。剩余时间同样用该速度计算
   （速度为 0 或已完成时留空）。
8. **禁用 5 秒 choke 断连启发式**：webtorrent 的 `onChokeTimeout` 会断开被 choke 超过 5 秒
   且仍感兴趣的连接（条件是 `_numQueued > 2 * (_numConns - numPeers)`）；合并大量 tracker
   （缓存 `.torrent` 已含上百个）+ DHT/PEX 的公共 swarm 里排队 peer 数长期数百，条件恒成立，
   导致节点数锯齿状跳动（如 16~22 来回跳）并反复丢弃即将上传的节点、下载速度抖动。
   现将 `torrent._numQueued` 恒定为 `-Infinity` 使该条件不成立，并在连接槽占满且队列非空时
   每 5 秒清理一次持续被 choke 超过 45 秒的节点（`pruneChokedWires()`）。

源码已完全独立在 `.src/webtorrent-mpv-hook/`（不再依赖上游 `webtorrent-mpv-hook` 的
`build/` 文件）；升级 webtorrent 等依赖时只需更新 `node/node_modules` 里的 npm 包。

**对 `webtorrent.js` 的健壮性修补**：

- `onWebTorrentExit` 把 `result` 兜底为 `{}`，避免回调参数为 nil 时抛错跳过注销；状态码会显示出来。
- `getNodeScriptPath()` 的 node `-p` 表达式改用 `JSON.stringify` 构造路径，避免单引号注入。
- `applySubs()` 的中文字幕选中改为 debounce（多条字幕同时到达时只调度一次）。
- `onIdleActiveChange` 的 idle 重播加去抖（`idleOpenTimer`）并用 `playlistOpened` 标记防止重复 `loadfile` 追加；
  `runHook` / `onWebTorrentExit` 时重置；idle 重播本身保留（上游行为）。
- **播放中切换到新的种子/磁力链接**：已有实例运行时再次触发 `on_load`（拖入 `.torrent`、
  拖入或 `Ctrl+v` 磁力链接、`loadfile`）不再抛「只允许一个实例」错误，而是先清理旧实例的
  消息/事件注册并中止旧 Node 子进程（`mp.abort_async_command`，Windows 下终止进程），
  待其退出回调后自动启动新目标；重复加载同一目标也会重启实例。切换期间 mpv 停留在
  `null://`，不会让旧播放列表的 idle 重播把旧视频重新加载回来。

## 配置（`portable_config/script-opts/webtorrent.conf`）

```conf
# 下载保存目录（~~ 为 portable_config；"memory" 全部放内存）
path=~~/cache
# 字幕优先语言标记（逗号分隔，留空则不自动优先选中，交由 mpv 的 slang）
sub_lang_tokens=zh,zho,chi,chs,cht,zh-cn,zh-tw,zh-hans,zh-hant,cn,sc,tc,chinese,中文,简体,繁体
# .torrent 缓存目录（每个磁力链接/种子获取元数据后写入）
torrent_path=~~/cache/.torrent
# tracker 列表 URL（逗号分隔，运行时拉取）
tracker_lists=https://raw.githubusercontent.com/ngosang/trackerslist/master/trackers_all.txt,https://raw.githubusercontent.com/XIU2/TrackersListCollection/master/all.txt
# 静态 tracker 服务器（逗号分隔，来自上面两个列表的合集，可追加自定义）
trackers=udp://...,...
maxConns=100
port=8888
utp=yes
dht=yes
lsd=yes
downloadLimit=-1
uploadLimit=-1
node_path=~~/../node/node.exe
```

配置说明（mpv 的 `read_options` 每项必须单行 `key=value`，所以 tracker 列表用逗号分隔放在一行）：
- `tracker_lists`：启动时联网拉取这些列表并追加到 tracker 集；
- `trackers`：静态列表（默认已包含 ngosang/trackerslist 与 XIU2/TrackersListCollection
  的合集），可在其后继续追加自定义 tracker；
- 拉取失败不会影响播放，自动使用 `trackers` 中的静态列表。
- `sub_lang_tokens`：字幕自动加载后优先选中的语言标记（默认中文标记）；
  按字幕轨道的 `lang` / 标题分词匹配，可按需增删，留空则不自动选中。

## 用法

```sh
mpv "magnet:?xt=urn:btih:..."          # 磁力链接
mpv 0123456789abcdef...               # info-hash（40 位十六进制 / 32 位 base32）
mpv movie.torrent                     # .torrent 文件或 URL
```

- 播放前会显示信息/进度浮层，播放开始后自动关闭；
- `p` 切换浮层（`input.conf` 绑定：`p script-binding webtorrent/toggle-info`），
  切换打开的浮层会在总览和当前文件信息下方列出种子里所有文件及各自下载进度
  （`✓` 表示已完成）；
- `Ctrl+v` 从剪贴板读取地址并播放（`input.conf` 绑定：`Ctrl+v loadfile ${clipboard/text}`，
  剪贴板中的磁力链接 / info-hash / `.torrent` 由 `on_load` 钩子识别后交给 WebTorrent）；
- 多文件种子会作为播放列表打开（仅媒体文件；图片、字幕不会成为播放项）；
- 种子内与视频同名的字幕（如 `Sintel.zh.srt`、`Sintel.en.srt`）和独立音轨文件
  （如 `Sintel.zh.m4a`、`Sintel.en.flac`）在该文件下载完整后自动添加到视频，
  字幕/音轨全部语言都加载，中文字幕优先选中；文件不改名；
- 每次播放的磁力链接/种子在获取元数据后会缓存一份 `.torrent` 到
  `portable_config/cache/.torrent/`；
- 需要播放器已提供 `input-ipc-server`（本项目由 `scripts/ipc.lua` 设置
  `\\.\pipe\mpv_<pid>`，webtorrent 会复用它）。

## 依赖

- 便携 Node `node/node.exe`（v26.15.1 LTS）
- `webtorrent-mpv-hook` 1.4.7（`webtorrent` 3.0.21、`mpv-json-ipc`、`convert-units`）
- `node-datachannel` 的预编译 `.node`（`build/Release/node_datachannel.node`）
