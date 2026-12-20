# WebTorrent 流式播放（webtorrent-mpv-hook）

用 mpv 直接播放磁力链接、info-hash、`.torrent` 文件或 URL：
[`webtorrent-mpv-hook`](https://github.com/mrxdst/webtorrent-mpv-hook)（MIT/Unlicense）。

## 部署方式（便携 Node）

便携 Node.js 位于播放器根目录下的 `node/`，`webtorrent-mpv-hook` 安装在其
`node_modules/` 中；mpv 侧脚本为 `portable_config/scripts/webtorrent.js`，
Node 侧补丁版脚本源码为 `portable_config/webtorrent/webtorrent.node.js`。

### 目录结构

```
mpv/
├─ node/                                # 便携 Node.js（不入库）
│  ├─ node.exe                          # v26.15.1 LTS (win-x64)
│  ├─ npm.cmd / npx.cmd
│  └─ node_modules/
│     └─ webtorrent-mpv-hook/
│        └─ build/
│           ├─ webtorrent.js            # mpv JS 脚本（已复制到 scripts/）
│           └─ webtorrent.node.js       # Node 侧脚本（部署位置，需用入库补丁版覆盖）
├─ portable_config/
│  ├─ scripts/webtorrent.js             # 入库：打了便携补丁的 mpv JS 脚本
│  ├─ webtorrent/webtorrent.node.js     # 入库：打了补丁的 Node 侧脚本源码
│  ├─ script-opts/webtorrent.conf       # 入库：脚本配置（含 tracker 列表）
│  ├─ cache/.torrent/                   # .torrent 缓存目录（不入库）
│  └─ scripts/ipc.lua                   # 提供 input-ipc-server 管道（webtorrent 复用）
└─ doc/webtorrent.md
```

### 安装步骤（重新部署时参考）

```sh
# 1. 下载便携 Node.js（win-x64 zip），解压到播放器根目录的 node/
#    https://nodejs.org/dist/v26.15.1/node-v26.15.1-win-x64.zip

# 2. 安装 webtorrent-mpv-hook 到便携 node 的 node_modules
node\npm.cmd install -g --prefix node --ignore-scripts webtorrent-mpv-hook

# 3. 补下载 node-datachannel 原生模块（install 脚本被上一步跳过）
cd node\node_modules\webtorrent-mpv-hook\node_modules\node-datachannel
node\npm.cmd run install
cd ..

# 4. 用入库的补丁版覆盖 Node 侧脚本
copy portable_config\webtorrent\webtorrent.node.js node\node_modules\webtorrent-mpv-hook\build\webtorrent.node.js
```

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

**对上游 `webtorrent.node.js`（Node 侧脚本）的补丁：**

1. **`.torrent` 缓存**：`torrent.on('metadata')` 时把 `torrent.torrentFile` 写到
   `options.torrent_path`（默认 `portable_config/cache/.torrent/<名称>.torrent`）。
2. **tracker 注入**：启动时拉取 `options.tracker_lists` 的 tracker 列表，与
   `options.trackers` 合并去重后通过 `client.add(..., { announce })` 传给 webtorrent；
   拉取失败时回退到静态 `trackers`。
3. 浮层文本/日志汉化。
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
  会在 `download`/`verified` 事件及 `_updateWire` 包装中重新按优先级排序，确保选区始终排在最前。

`portable_config/scripts/webtorrent.js` 与 `portable_config/webtorrent/webtorrent.node.js`
均已入库；升级上游时重新复制 `build/` 下两个文件并重新应用补丁。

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
