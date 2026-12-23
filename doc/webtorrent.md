# WebTorrent 流式播放（webtorrent-mpv-hook）

用 mpv 直接播放磁力链接、info-hash、`.torrent` 文件或 URL。
基于 [`webtorrent-mpv-hook`](https://github.com/mrxdst/webtorrent-mpv-hook)（MIT/Unlicense），
独立源码位于 `.src/webtorrent-mpv-hook/`，不再使用上游包里的 `build/` 脚本。

## 用法

```sh
mpv "magnet:?xt=urn:btih:..."     # 磁力链接
mpv 0123456789abcdef...           # info-hash（40 位十六进制 / 32 位 base32）
mpv movie.torrent                 # .torrent 文件或 URL
```

- **拖放**：拖入 `.torrent`、磁力链接文本，或播放中拖入新的种子/磁力链接，都会交给 WebTorrent 播放。
- **剪贴板**：`Ctrl+v` 读取剪贴板地址（`input.conf`：`Ctrl+v loadfile ${clipboard/text}`），
  支持磁力链接、info-hash、`.torrent`。
- **浮层**：播放前显示信息/进度浮层，开始播放后自动关闭；`p` 切换浮层
  （`input.conf`：`p script-binding webtorrent/toggle-info`），打开时在总览下方列出种子里
  所有文件及各自下载进度（`✓` 表示已完成）。
- **播放列表**：多文件种子会作为播放列表打开（只放视频容器文件；图片、字幕、独立音轨不作为播放项）。
  纯音频种子在没有视频时退回按音频播放。
- **字幕/音轨**：种子里与视频同名的字幕（如 `Sintel.zh.srt`、`Sintel.en.srt`）和独立音轨文件
  （如 `Sintel.zh.m4a`、`Sintel.en.flac`）在文件下载完整后自动添加，文件不改名；
  字幕全部语言都加载，匹配 `sub_lang_tokens` 的中文字幕优先选中（否则交由 mpv 的 `slang`）。
- **播放中切换**：播放 A 时再次拖入/打开磁力 B 或 `.torrent` B，会停止旧 Node 实例并切换到 B；
  重复加载同一目标也会重启实例。
- **`.torrent` 缓存**：每次获取到元数据后缓存到 `portable_config/cache/.torrent/`；
  再次用同一磁力链接/info-hash 打开时直接使用本地缓存元数据（不依赖网络 peer 提供 metadata）。
- **IPC 依赖**：需要 `input-ipc-server`（本项目由 `scripts/ipc.lua` 设置为 `\\.\pipe\mpv_<pid>`）；
  若未设置，脚本会自行设置临时 IPC 路径。
- **空闲重播**：播放列表打开后若进入 idle（如按 `stop` 或播放结束），约 1 秒后重新加载播放列表
  （去抖处理；与上游行为一致）。

## 目录结构与同步

### 目录结构

```
mpv/
├─ .src/webtorrent-mpv-hook/           # 入库：独立源码（唯一真源）
│  ├─ webtorrent.js                     # mpv 侧脚本源码
│  ├─ webtorrent.node.js                # Node 侧脚本源码
│  ├─ package.json                      # 依赖声明
│  ├─ sync.mjs                          # 同步到运行位置 + 建立依赖联接
│  └─ node_modules -> node/node_modules/webtorrent-mpv-hook/node_modules（junction，不入库）
├─ node/                                # 便携 Node.js（不入库）
│  ├─ node.exe                          # v26.15.1 LTS (win-x64)
│  ├─ npm.cmd / npx.cmd
│  └─ node_modules/
│     └─ webtorrent-mpv-hook/
│        ├─ build/webtorrent.node.js    # Node 侧部署副本（由 sync.mjs 写入）
│        └─ node_modules/               # npm 依赖（webtorrent、convert-units 等）
├─ portable_config/
│  ├─ scripts/webtorrent.js             # mpv 侧脚本运行位置（由 sync.mjs 写入）
│  ├─ scripts/ipc.lua                   # 提供 input-ipc-server 管道
│  ├─ script-opts/webtorrent.conf       # 脚本配置（含 tracker 列表）
│  └─ cache/.torrent/                   # .torrent 缓存目录（不入库）
└─ doc/webtorrent.md
```

### 修改源码后同步

只改 `.src/webtorrent-mpv-hook/` 下的源码，不要直接改运行位置：

```sh
node .src\webtorrent-mpv-hook\sync.mjs
```

`sync.mjs` 会写入：

- `.src/webtorrent-mpv-hook/webtorrent.js` → `portable_config/scripts/webtorrent.js`
- `.src/webtorrent-mpv-hook/webtorrent.node.js` → `node/node_modules/webtorrent-mpv-hook/build/webtorrent.node.js`
- 若不存在则创建 `.src/webtorrent-mpv-hook/node_modules` 目录联接

`getNodeScriptPath()` 优先直接运行 `.src/webtorrent-mpv-hook/webtorrent.node.js`
（要求该文件与 `node_modules` 联接都存在，通过 `mp.get_script_file()` 推导项目根目录），
修改 `.src` 源码后无需重启也能立即生效；否则回退到
`node/node_modules/webtorrent-mpv-hook/build/webtorrent.node.js`，最后回退到脚本同目录的 `webtorrent.node.js`。

### 重新部署（便携 Node）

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

## 配置（`portable_config/script-opts/webtorrent.conf`）

mpv 的 `read_options` 每项必须单行 `key=value`；tracker 列表用逗号分隔写在一行。
脚本默认值与配置文件当前值如下：

| 选项 | 脚本默认 / 当前配置 | 说明 |
| --- | --- | --- |
| `node_path` | `~~/../node/node.exe` | 便携 Node 可执行文件；含 `~` 时用 `expand-path` 展开 |
| `path` | 脚本默认 `./`；配置为 `~~/cache/.torrent` | 下载保存目录（`memory` 表示全部保存在内存）；`~~` 为 `portable_config` |
| `torrent_path` | `~~/cache/.torrent` | `.torrent` 缓存目录（留空则用 `<path>/.torrent`；`memory` 模式不缓存） |
| `trackers` | 脚本默认空；配置文件包含静态 tracker 合集 | 静态 tracker 服务器（逗号分隔），启动时立即使用，可在末尾追加自定义项 |
| `tracker_lists` | 脚本默认空；配置文件包含 ngosang 与 XIU2 两个列表 URL | 启动时后台拉取并合并到 `trackers`；失败不影响播放 |
| `maxConns` | `100` | 最大连接数 |
| `port` | `8888` | WebTorrent 内置 HTTP 服务器端口；被占用（或 EACCES）时自动改用随机端口 |
| `utp` | `yes` | 启用 μTP |
| `dht` | `yes` | 启用 DHT |
| `lsd` | `yes` | 启用本地服务发现 |
| `downloadLimit` | `-1` | 下载限速（字节/秒，`-1` 不限） |
| `uploadLimit` | `-1` | 上传限速（字节/秒，`-1` 不限） |
| `sub_lang_tokens` | `zh,zho,chi,chs,cht,zh-cn,zh-tw,zh-hans,zh-hant,cn,sc,tc,chinese,中文,简体,繁体` | 字幕优先语言标记（逗号分隔，可为空）；按字幕轨道 `lang`/标题分词匹配，匹配到即优先选中 |

浮层文本样式选项（与 `stats.conf` 相同，均可省略）：
`font`（`sans`）、`font_mono`（`monospace`）、`font_size`（`8`）、`font_color`（`FFFFFF`）、
`border_size`（`0.8`）、`border_color`（`262626`）、`shadow_x_offset`（`0.0`）、
`shadow_y_offset`（`0.0`）、`shadow_color`（`000000`）、`alpha`（`11`）。

## 实现说明

### mpv 侧脚本（`webtorrent.js`）

1. `node_path` 默认使用便携 Node，并展开 `~` / `~~`；新增 `torrent_path`、`trackers`、`tracker_lists` 选项。
2. `getNodeScriptPath()` 按上文优先级解析 Node 脚本路径，并缓存结果（切换实例时不重复执行 node 解析）。
3. 移除上游内置 `p` 绑定，改为 `input.conf` 绑定 `webtorrent/toggle-info`；日志/错误信息汉化。
4. 字幕/音轨自动加载：接收 Node 侧 `subtitle` / `audio` 消息后按当前播放媒体执行
   `sub-add <url> auto` / `audio-add <url> auto`（语言/标题由 mpv 从文件名推断），
   添加字幕后延迟选中匹配 `sub_lang_tokens` 的外部字幕轨道（多次添加做 debounce）。
5. WebTorrent 流禁用 demuxer 缓存 seek：`loadfile` 传入按文件选项 `demuxer-seekable-cache=no`。
   读取未下载分片时 HTTP 流会阻塞，seek 看门狗（断开 + 416）解除阻塞后 mpv/FFmpeg 会把当前
   缓存区间标记为 EOF；启用缓存 seek 时后续拖动会被当作 in-cache seek 夹到缓存末尾或跳回开头。
   禁用后每次拖动都走底层 HTTP range 请求，可正常跳到其它已下载位置。
6. 播放中切换实例：`on_load` 钩子识别到种子/磁力链接时调用 `runHook()`；已有实例运行时不再抛错，
   而是记录 `pendingUrl`、调用 `teardownInstance()` 清理消息/事件/定时器/键绑定，并用
   `mp.abort_async_command()` 中止旧 Node 子进程；`onWebTorrentExit` 收到旧进程退出回调后启动新实例。
   `runHook()` 只在 `on_load` 钩子内设置 `stream-open-filename='null://'`（该属性在其它时机设置无效）。
7. 健壮性修补：
   - `onWebTorrentExit` 把 `result` 兜底为 `{}`，避免回调参数为 nil 时抛错跳过注销；包含状态码/错误输出提示。
   - `getNodeScriptPath()` 的 node `-p` 表达式用 `JSON.stringify` 构造路径，避免单引号注入。
   - `onIdleActiveChange` 的 idle 重播加去抖（`idleOpenTimer`）并用 `playlistOpened` 标记防止重复
     `loadfile` 追加；`runHook` / `teardownInstance()` 时重置。
   - `onLoadHook` 的磁力链接识别不区分大小写；`.torrent` 支持带 `?`/`#` 查询后缀的 URL。
   - `onPlaylist` 对 JSON 解析结果做异常捕获与数组/字符串过滤，避免坏消息导致脚本报错。
   - 切换启动新实例失败时记录错误而不是抛出未捕获异常。

### Node 侧脚本（`webtorrent.node.js`）

1. **`.torrent` 缓存**：`torrent.on('metadata')` 时把 `torrent.torrentFile` 写到 `options.torrent_path`
   （文件名取种子名并清理非法字符）。再次用磁力链接 / info-hash 打开同一 infoHash 时，启动前在缓存目录
   按 infoHash 查找并直接载入缓存的 `.torrent` 元数据，不再依赖网络 peer 提供 metadata；
   缓存缺失或不匹配时仍按原流程从网络获取元数据。
2. **tracker 注入**：启动时先用静态 `options.trackers` 立即 `client.add(..., { announce })` 启动，
   同时后台拉取 `options.tracker_lists` 的 tracker 列表，合并去重后更新 `torrent.announce` 并重建
   `torrent.discovery`（不阻塞启动；拉取失败不影响已有静态列表）。
   bittorrent-tracker 的 http-tracker 在读取响应体时连接被中断/超时会抛出未处理错误
   （`AbortError`、`TimeoutError` 或 undici 的 `TypeError: terminated`，如 `UND_ERR_SOCKET`），
   已在 `unhandledRejection` 中统一忽略，避免 Node 进程退出导致本地 HTTP 流中断、mpv 回退 yt-dlp 失败。
3. **浮层内容**：日志/浮层汉化；剩余时间按 `ms/s/min/h/d` 格式化；新增
   `Tracker： 已响应数/总数` 行（监听 tracker client 的 `update` 事件，收到 announce 响应即计入已连接）。
4. **字幕/音轨处理**：播放列表只放视频容器文件（无视频时退回媒体文件，再退回非字幕文件）；
   字幕与音频文件按名称匹配视频（`视频名.xx.srt` / `视频名-xx.srt` / `视频名.xx.m4a` 等，不匹配的忽略），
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
   还会以更高优先级（`READ_PRIORITY=20`）单独选中 HTTP 响应当前阻塞等待的缺失 piece。
6. **seek 卡住解除**：mpv 的 demuxer 线程阻塞在 HTTP 响应读取上时无法执行已排队的 seek，
   表现为 `seeking` 一直为 yes、`demuxer-cache-duration=0`。Node 侧每 200ms 读取 mpv 的
   `seeking` / `demuxer-cache-duration` / `time-pos`：当 seeking 持续 ≥500ms 且缓存为空、同时存在
   seek 之前创建且阻塞在缺失 piece 上的 HTTP 响应时，断开该连接；mpv 的 curl 流会自动重试一次请求，
   Node 用 416 拒绝这次重试，curl 流随即报错唤醒 demuxer 线程，排队的 seek 得以执行并重新请求目标位置。
   若 seek 目标落在阻塞分片附近（按时间线性粗估字节位置，±2 个分片）且该分片下载仍在推进
   （`piece.missing` 持续减少，停滞 <3 秒），则先等待分片下完让读操作自然解除阻塞，不主动断开
   （避免 416 让 FFmpeg 进入 sticky EOF，导致目标分片下好后 seek 仍失败）。
7. **浮层下载/上传速度采样**：不用 `torrent.downloadSpeed` / `torrent.uploadSpeed`
   （统计 peer 连接上的全部原始协议字节，种子完成后做种仍会显示几百 B/s），改为每 500ms
   采样 `torrent.downloaded` / `torrent.uploaded` 累计流量，用最近 5 秒滑动窗口内的平均增量
   计算实际下载/上传速度；`torrent.ready` 之前不计入，完成后不强制归零（无实际流量时自然为 0，
   做种上传时显示真实上传速度）。剩余时间同样用该下载速度计算。
8. **禁用 5 秒 choke 断连启发式**：webtorrent 的 `onChokeTimeout` 会断开被 choke 超过 5 秒且仍感兴趣的
   连接（条件使用 `_numQueued`）。合并大量 tracker + DHT/PEX 的公共 swarm 中排队 peer 数长期较大，
   条件恒成立，导致节点数锯齿状跳动（如 16~22 来回跳）并反复丢弃即将上传的节点。
   现将 `torrent._numQueued` 定义为 `-Infinity` 使该条件不成立，并在连接槽占满且队列非空时
   每 5 秒清理一次持续被 choke 超过 45 秒的节点（`pruneChokedWires()`）。
9. **IPC 与 HTTP 服务器健壮性**：
   - 内置按行缓冲的 mpv JSON IPC 客户端（替代 `mpv-json-ipc` 的直接分块解析），响应跨 chunk 不会丢包，
     连接关闭时结束所有挂起请求；socket `error` 报错退出，socket `close` 触发正常清理退出，
     周期性轮询定时器在退出时清理。
   - `startPlayback()` 会确认 HTTP 服务器已监听并取得实际端口后再生成播放 URL；端口被占用
     （`EADDRINUSE`/`EACCES`）时销毁旧 server 并用随机端口重建，等待新的 `listening` 事件后再开始播放。
   - 播放 URL 对文件路径逐段使用 `encodeURIComponent`，`getCurrentPlaybackFile()` 对应使用
     `decodeURIComponent`（带异常保护），支持文件名包含 `#`、`?`、`&`、空格、中文等字符。
   - 浮层分享率在 `downloaded === 0` 时显示 `0.00`（避免 `Infinity`）；
     `formatDuration()` 修正分钟/小时进位（不再出现 `1 min 60 s`）。

## 依赖与升级

- 便携 Node `node/node.exe`（v26.15.1 LTS）
- `.src/webtorrent-mpv-hook/package.json` 声明依赖：`webtorrent` 3.0.21、`convert-units` 等；
  实际运行依赖位于 `node/node_modules/webtorrent-mpv-hook/node_modules/`
  （`webtorrent`、`memory-chunk-store`、`parse-torrent`、`convert-units`）。
- `node-datachannel` 的预编译 `.node`（`build/Release/node_datachannel.node`），用于 WebRTC tracker。
- 升级依赖时只需更新 `node/node_modules` 里的 npm 包，然后确认 `.src/webtorrent-mpv-hook/node_modules` 联接仍有效。

## 故障排查

- **打开磁力链接一直 0%**：检查 `portable_config/cache/.torrent/` 是否已有该种子的 `.torrent`，
  或 `trackers` / `tracker_lists` 是否可访问；无 peer 时 metadata 只能从缓存或网络 peer 获取。
- **无法开始播放/卡在空白**：确认 `node/node.exe` 和 `.src/webtorrent-mpv-hook/node_modules` 联接存在，
  以及 `ipc.lua` 已设置 `input-ipc-server`（或脚本回退的临时 IPC 路径可创建）。
- **端口 8888 被占用**：脚本会自动改用随机端口，无需修改配置；日志中播放 URL 端口即为实际端口。
- **seek 卡住**：日志出现「seek 等待数据阻塞，已断开阻塞的 HTTP 读取」属于看门狗正常解除阻塞；
  若频繁卡住，检查磁盘写入权限及剩余空间。
- **切换实例后无响应**：查看 mpv 日志中 `[webtorrent]` 的「旧 WebTorrent 实例已停止，正在启动新实例」
  及后续错误输出；确认新旧目标的 `.torrent` 文件可读。
