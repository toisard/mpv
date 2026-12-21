# mpv 便携配置

Windows 下的便携版 [mpv](https://mpv.io/) 播放器配置仓库。
只对配置、脚本与文档做版本控制，播放器二进制、着色器本体、VapourSynth 运行时不入库。

- **mpv**：`v0.42.0-269-gafd386480`（2026-12-10 构建）
- **系统**：Windows 11 26200，Radeon RX 9070 XT，4K @144 Hz HDR
- **渲染**：`vo=gpu-next` + `gpu-api=d3d11` + `gpu-context=d3d11,winvk`

---

## 目录结构

```
mpv/
├─ mpv.exe  mpv.com                 # 播放器（不入库）
├─ ffmpeg.exe  yt-dlp.exe  deno.exe # 辅助工具（不入库；缩略图插件已不使用 ffmpeg.exe）
├─ portable_config/                 # 便携配置（mpv 启动时自动加载）
│  ├─ mpv.conf                      # 主配置
│  ├─ input.conf                    # 快捷键
│  ├─ menu.conf                     # 右键上下文菜单（中文）
│  ├─ obs.conf                      # OSD / OSC 外观
│  ├─ watch.conf                    # 续播、观看历史
│  ├─ screenshot.conf  fonts.conf   # 截图、字体
│  ├─ script-opts/thumbpreview.conf # 缩略图插件配置
│  ├─ script-opts/audioviz.conf     # 音频可视化插件配置
│  ├─ scripts/                      # 自动加载的 Lua / JS 脚本与 C 插件
│  │  ├─ *.lua  webtorrent.js       # Lua / JS 脚本
│  │  ├─ thumbpreview.dll           # 缩略图 C 插件
│  │  ├─ audioviz.dll               # 音频垂直条可视化 C 插件
│  │  ├─ openfile.dll               # 系统文件对话框 C 插件
│  │  └─ openfile-helper/           # 系统文件对话框 helper 子目录（本地构建产物，不入库）
│  │     └─ openfile-dialog.exe
│  ├─ vs/                           # VapourSynth 插帧脚本（不入库）
│  ├─ shaders/                      # 370 个 GLSL 着色器 + 每目录说明文档
│  └─ fonts/  cache/  logs/  screenshots/
├─ node/                            # 便携 Node.js 运行时与 webtorrent-mpv-hook（不入库）
├─ vapoursynth/                     # VapourSynth 独立运行时（不入库）
├─ installer/                       # 安装 / 注册 / 更新脚本
├─ doc/                             # 文档（VapourSynth、mpv 手册中文版、thumbpreview/audioviz/openfile 插件说明、webtorrent）
├─ .src/cplugin/thumbpreview/        # 缩略图 C 插件源码（入库）
├─ .src/cplugin/audioviz/            # 音频可视化 C 插件源码（入库）
├─ .src/cplugin/openfile/            # 文件对话框 C 插件源码（入库）
├─ .src/webtorrent-mpv-hook/        # WebTorrent 集成独立源码（入库，sync.mjs 同步到运行位置）
├─ .tmp/                            # 临时开发目录（不入库：编译工具链）
├─ .refs/  .backup/  .test/         # 本地参考 / 备份 / 测试素材（不入库）
```

## 版本控制范围

`.gitignore` 采用「全部忽略 + 白名单」策略，只有以下内容入库：

| 类别 | 路径 |
|---|---|
| 主配置 | `portable_config/{mpv,input,menu,obs,watch,screenshot,fonts}.conf` |
| 插件配置 | `portable_config/script-opts/thumbpreview.conf`、`portable_config/script-opts/audioviz.conf` |
| 脚本 | `portable_config/scripts/*.lua`、`portable_config/scripts/webtorrent.js` |
| C 插件二进制 | `portable_config/scripts/thumbpreview.dll`、`portable_config/scripts/audioviz.dll`、`portable_config/scripts/openfile.dll` |
| 脚本配置 | `portable_config/script-opts/filesorting.conf`、`portable_config/script-opts/progressbar.conf`、`portable_config/script-opts/webtorrent.conf` |
| 着色器文档 | `portable_config/shaders/README.md`、`portable_config/shaders/*/README.md` |
| 文档 | `README.md`、`doc/vapoursynth.md`、`doc/thumbpreview.md`、`doc/audioviz.md`、`doc/openfile.md`、`doc/webtorrent.md`、`doc/mpv-manual-zh.md`、`doc/mpv-manual-stable.md`、`doc/mpv-manual/**` |
| 安装脚本 | `installer/install-vapoursynth.ps1`、`installer/uninstall-vapoursynth.ps1` |
| 插件源码 | `.src/cplugin/thumbpreview/`、`.src/cplugin/audioviz/`、`.src/cplugin/openfile/` 下的源码/Makefile/mpv/client.h |
| WebTorrent 源码 | `.src/webtorrent-mpv-hook/`（`webtorrent.js`、`webtorrent.node.js`、`package.json`、`sync.mjs`） |

**不入库**：`mpv.exe` 等二进制、`portable_config/scripts/openfile-helper/openfile-dialog.exe`、`*.glsl` 着色器本体、
`portable_config/vs/` 插帧脚本、`vapoursynth/` 运行时、日志/缓存/截图/字体、
`.tmp/`（含编译工具链）、`.refs/`、`.backup/`、`.test/`。

---

## 主要功能

### 画质与渲染

| 项 | 配置 |
|---|---|
| 渲染器 | `vo=gpu-next`，D3D11 后端（失败回退 `winvk`） |
| 硬解 | `hwdec=auto`，`hwdec-codecs=all` |
| 缩放 | `scale=ewa_lanczos`、`cscale=ewa_lanczos`、`dscale=mitchell` |
| 帧同步 | `video-sync=display-resample` + `interpolation=yes` |
| HDR | `target-colorspace-hint=auto`（mode=source）、`tone-mapping=bt.2390`、`gamut-mapping-mode=perceptual` |
| 缓存 | `demuxer-max-bytes=1024M`、`demuxer-max-back-bytes=512M`、`demuxer-readahead-secs=60` |

### 快捷键

完整列表见 `portable_config/input.conf`（每行都有中文注释），常用项：

| 按键 | 功能 |
|---|---|
| `Space` / 左键 | 播放 / 暂停 |
| `←` `→` / `Ctrl+←` `Ctrl+→` / `Shift+←` `Shift+→` | 后退 / 前进 5 秒、1 秒、10 秒 |
| `↑` `↓` | 音量 ±5（`Shift` ±10，`Ctrl` ±1） |
| `f` / 双击左键 / `t` | 全屏 / 窗口置顶 |
| `s` | 截图 |
| `,` `.` | 逐帧后退 / 前进 |
| `[` `]` / `\` | 速度 -/+0.1 / 恢复 1× |
| `i` / `Ctrl+i` | 临时 / 常驻显示统计信息 |
| `l` | A-B 循环 |
| `` ` `` | 命令控制台 |
| `m` / 右键 | 显示菜单（中文，`zh_select.lua`） |
| `Ctrl+t / d / f / p / s` | 复制 时间 / 时长 / 文件名 / 完整路径 / 当前字幕到剪贴板 |
| `1` `2` `3` `0` | 切换着色器预设、清除着色器 |
| `Alt+1` ~ `Alt+5` | 开启 VapourSynth 插帧（MVTools LQ/MQ/HQ、SVPFlow MQ、RIFE） |
| `Alt+0` / `Alt+i` | 关闭插帧 / 查询插帧状态 |
| `Alt+t` | 缩略图预览开关 |
| `Alt+v` | 音频垂直条可视化开关（仅纯音频） |
| `Alt+e` | 音频输出共享/独占切换 |
| `Ctrl+o` | 打开文件（系统文件对话框，可多选） |
| `Alt+s` / `Alt+a` | 添加字幕 / 添加音轨（系统文件对话框） |
| `p` | 切换 WebTorrent 信息/进度浮层（含所有文件下载进度列表） |
| `Ctrl+v` | 从剪贴板读取地址并播放（磁力链接/种子由 WebTorrent 处理） |
| `Ctrl+q` | 退出并保存播放进度 |


### VapourSynth 插帧

由 `portable_config/scripts/vs-interp.lua` 驱动：前四个预设补齐到 60 fps，RIFE 为 2× 补帧。

| 预设 | 脚本 | 适用 |
|---|---|---|
| MVTools LQ | `vs/60fps-mvtools-lq.vpy` | 低配 / 4K 片源 |
| MVTools MQ | `vs/60fps-mvtools-mq.vpy` | 1080p / 1440p，默认推荐 |
| MVTools HQ | `vs/60fps-mvtools-hq.vpy` | 画质优先 |
| SVPFlow MQ | `vs/60fps-svpflow-mq.vpy` | 需要更强运动补偿 |
| RIFE v4.6 | `vs/60fps-rife-2x.vpy` | 神经网络 2× 补帧，Vulkan（A/N 卡通用），默认关闭 |

快捷键：`Alt+1/2/3/4` 对应前四个预设，`Alt+5` 是 RIFE，`Alt+0` 关闭，`Alt+i` 查状态。
RIFE 需要 `vs/plugins/`（`librife.dll`、`MiscFilters.dll`）与 `vs/models/rife-v4.6/` 下的模型
（均不入库）；缺文件时脚本会拒绝启用并提示。HDR 片源会被拒绝（未做色调映射），请用 MVTools。

运行时安装与调参见 [`doc/vapoursynth.md`](doc/vapoursynth.md)。

> 插帧会与 `interpolation=yes` 冲突，脚本在开启时自动关闭 `interpolation`，关闭时恢复。

### 着色器

`portable_config/shaders/` 下有 35 个分类目录、370 个 GLSL 着色器，
每个目录附 `README.md` 逐文件说明用途、参数与开销。
索引与选型建议见 [`portable_config/shaders/README.md`](portable_config/shaders/README.md)。

使用方式：

```
# 启动时加载
--glsl-shaders="~~/shaders/AMD/AMD_FSR1_RT.glsl"

# 运行时切换（input.conf）
1 change-list glsl-shaders set "~~/shaders/CRT/crt-lottes.glsl"
```

带 `_RT` 后缀的着色器支持 `--glsl-shader-opts=NAME=VALUE` 运行时调参。

### Lua 脚本

| 脚本 | 作用 |
|---|---|
| `vs-interp.lua` | VapourSynth 插帧预设切换与状态查询 |
| `info.lua` | 把时间/时长/文件名/路径/当前字幕复制到剪贴板 |
| `ipc.lua` | 按进程号建立命名管道 `\\.\pipe\mpv_<pid>`，供外部控制 |
| `test.lua` | 脚本模板（`F1` 触发，当前为空实现） |
| `audio-exclusive.lua` | 运行时切换音频输出共享/独占（`script-message-to audio_exclusive audio-exclusive-toggle`） |
| `filesorting.lua` | 按目录排序播放：直接打开目录或 `sort:<目录>`、`sort-name:`、`sort-created:`（创建时间）、`sort-modified:`（修改时间）、`sort-size:`（默认按名称，`enabled` / `always_sort` / `default_sort` 等配置见 `script-opts/filesorting.conf`） |
| `progressbar.lua` | 窗口底部全宽播放进度条（已播放蓝色、未播放白色），播放期间一直显示；配置见 `script-opts/progressbar.conf` |
| `webtorrent.js` | 磁力链接 / info-hash / `.torrent` 流式播放（独立源码 `.src/webtorrent-mpv-hook/`，便携 Node 在 `node/`，说明见 `doc/webtorrent.md`） |

### 音频可视化

由纯 C 插件 `audioviz.dll` 实现：仅对纯音频文件生效，使用同进程隐藏 libmpv 实例
输出 PCM（命名管道）→ C FFT → `overlay-add` 垂直频谱条。快捷键 `Alt+v` 开关，
配置见 `portable_config/script-opts/audioviz.conf`，详细说明见 [`doc/audioviz.md`](doc/audioviz.md)。

### 系统文件对话框

由纯 C 插件 `openfile.dll` 实现：通过 `portable_config/scripts/openfile-helper/` 下的 `openfile-dialog.exe`（独立进程，ACP=936）
弹出 Windows `IFileOpenDialog` 系统对话框，支持打开媒体文件（可多选）、添加字幕、添加音轨；
helper 进程避免 mpv 的 UTF-8 代码页导致 `desktop.ini` 中 GBK 本地化文件夹名乱码。
初始目录为当前用户的 Videos 目录（不记忆上次位置）。快捷键 `Ctrl+o`（打开）、
`Alt+s`（字幕）、`Alt+a`（音轨），详细说明见 [`doc/openfile.md`](doc/openfile.md)。

### WebTorrent 流式播放

由 `portable_config/scripts/webtorrent.js`（源码在 `.src/webtorrent-mpv-hook/`，本地独立分支）实现：
`mpv <magnet链接|info-hash|.torrent>` 即可流式播放，`p` 切换信息浮层。
便携 Node.js 位于 `node/`；`.torrent` 缓存到 `portable_config/cache/.torrent/`，
tracker 可在 `script-opts/webtorrent.conf` 配置（默认含 ngosang/trackerslist 与
XIU2/TrackersListCollection 列表）。种子内与视频同名的字幕与音轨文件（下载完整后）会自动加载，
多语言全加载、中文字幕优先。详细部署见 [`doc/webtorrent.md`](doc/webtorrent.md)。

---

## 重建 / 迁移

1. 从 [mpv-winbuild](https://github.com/shinchiro/mpv-winbuild-cmake/releases) 取同版本或更新的
   64 位构建，解压到本目录（`mpv.exe`、`mpv.com` 与 `portable_config/` 同级）。
2. 克隆本仓库覆盖配置（`portable_config/`、`doc/`、`installer/`）。
3. 需要插帧时运行：

   ```powershell
   powershell -ExecutionPolicy Bypass -File installer\install-vapoursynth.ps1
   # 需要代理：追加 -Proxy http://127.0.0.1:8080
   # 强制重装：追加 -Force
   ```

4. 着色器 `.glsl` 本体不在仓库中，需要时从上游
   [hooke007/mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit/wiki/4_GLSL) 获取，
   放入 `portable_config/shaders/` 对应目录即可（说明文档已入库，可按需取用）。

## 已知限制

- `gpu-api=d3d11` 下 D3D11 常量缓冲仅 14 个槽位，部分超大计算着色器无法编译；
  这类滤镜已从着色器目录移除，改用 `--gpu-api=vulkan --gpu-context=winvk` 可全部正常。
- 4K 输出下 AI 超分着色器（`ESRGAN/`、`RAISR/`、`AiUpscale_HQ*`、`ACNet/`）不具备实时能力，
  详见着色器索引文档的性能分级表。
- `portable_config/logs/mpv.log` 由多个实例共用，并发播放时日志内容会交错。
- RIFE 补帧（`Alt+5`）：不支持 HDR（PQ / HLG / BT.2020 会被拒绝），模型路径不能含中文
  （ncnn 用 ANSI `fopen`）；4K 源不建议开。详见 [`doc/vapoursynth.md`](doc/vapoursynth.md)。

## 许可

本仓库中自有的配置、脚本与文档采用 [MIT 许可](LICENSE)。
第三方着色器、算法、文档、字体与脚本（如 mpv 手册、字体文件、LGPL 脚本等）
版权归各自作者所有，仍适用其各自的许可证，不包含在本仓库的 MIT 许可范围内；
详见各文件头部注释（着色器说明文档中已标注上游来源）。
