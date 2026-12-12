# mpv 便携配置

Windows 下的便携版 [mpv](https://mpv.io/) 播放器配置仓库。
只对配置、脚本与文档做版本控制，播放器二进制、着色器本体、VapourSynth 运行时不入库。

- **mpv**：`v0.41.0-1227-ge471496c5`（2026-10-21 构建）
- **系统**：Windows 11 26200，Radeon RX 9070 XT，4K @144 Hz HDR
- **渲染**：`vo=gpu-next` + `gpu-api=d3d11` + `gpu-context=d3d11,winvk`

---

## 目录结构

```
mpv/
├─ mpv.exe  mpv.com                 # 播放器（不入库）
├─ ffmpeg.exe  yt-dlp.exe  deno.exe # 辅助工具（不入库）
├─ portable_config/                 # 便携配置（mpv 启动时自动加载）
│  ├─ mpv.conf                      # 主配置
│  ├─ input.conf                    # 快捷键
│  ├─ obs.conf                      # OSD / OSC 外观
│  ├─ watch.conf                    # 续播、观看历史
│  ├─ screenshot.conf  fonts.conf   # 截图、字体
│  ├─ scripts/                      # Lua 脚本
│  ├─ vs/                           # VapourSynth 插帧脚本（不入库）
│  ├─ shaders/                      # 370 个 GLSL 着色器 + 每目录说明文档
│  └─ fonts/  cache/  logs/  screenshots/
├─ vapoursynth/                     # VapourSynth 独立运行时（不入库）
├─ installer/                       # 安装 / 注册 / 更新脚本
├─ doc/                             # 文档
└─ backup/                          # 旧配置备份（不入库）
```

## 版本控制范围

`.gitignore` 采用「全部忽略 + 白名单」策略，只有以下内容入库：

| 类别 | 路径 |
|---|---|
| 主配置 | `portable_config/{mpv,input,obs,watch,screenshot,fonts}.conf` |
| 脚本 | `portable_config/scripts/*.lua` |
| 脚本配置 | `portable_config/script-opts/thumbpreview.conf` |
| 着色器文档 | `portable_config/shaders/README.md`、`portable_config/shaders/*/README.md` |
| 文档 | `doc/vapoursynth.md`、`README.md` |
| 安装脚本 | `installer/install-vapoursynth.ps1`、`installer/uninstall-vapoursynth.ps1` |

**不入库**：`mpv.exe` 等二进制、`*.glsl` 着色器本体、`portable_config/vs/` 插帧脚本、
`vapoursynth/` 运行时、日志/缓存/截图/字体。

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
| `←` `→` / `Shift+←` `Shift+→` | 后退 / 前进 5 秒、10 秒 |
| `↑` `↓` | 音量 ±5 |
| `f` / 双击左键 | 全屏 |
| `s` | 截图 |
| `,` `.` | 逐帧后退 / 前进 |
| `i` / `Ctrl+i` | 临时 / 常驻显示统计信息 |
| `` ` `` | 命令控制台 |
| `Ctrl+t / d / f / p / s` | 复制 时间 / 时长 / 文件名 / 完整路径 / 当前字幕到剪贴板 |
| `1` `2` `3` `0` | 切换着色器预设、清除着色器 |
| `Alt+1` ~ `Alt+4` | 开启 VapourSynth 插帧（MVTools LQ/MQ/HQ、SVPFlow MQ） |
| `Alt+0` / `Alt+i` | 关闭插帧 / 查询插帧状态 |

### VapourSynth 插帧

由 `portable_config/scripts/vs-interp.lua` 驱动：前四个预设补齐到 60 fps，RIFE 为 2× 补帧。

| 预设 | 脚本 | 适用 |
|---|---|---|
| MVTools LQ | `vs/60fps-mvtools-lq.vpy` | 低配 / 4K 片源 |
| MVTools MQ | `vs/60fps-mvtools-mq.vpy` | 1080p / 1440p，默认推荐 |
| MVTools HQ | `vs/60fps-mvtools-hq.vpy` | 画质优先 |
| SVPFlow MQ | `vs/60fps-svpflow-mq.vpy` | 需要更强运动补偿 |
| RIFE v4.6 | `vs/60fps-rife-2x.vpy` | 神经网络 2× 补帧，Vulkan（A/N 卡通吃），默认关闭 |

快捷键：`Alt+1/2/3/4` 对应前四个预设，`Alt+5` 是 RIFE，`Alt+0` 关闭，`Alt+i` 查状态。
RIFE 需要 `vs/plugins/`（`librife.dll`、`MiscFilters.dll`）与 `vs/models/rife-v4.6/` 下的模型
（均不入库，来源见文档）；缺文件时脚本会拒绝启用并提示。HDR 片源会被拒绝（未做色调映射），请用 MVTools。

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

### 进度条缩略图预览

由 `portable_config/scripts/thumbpreview.lua` + `ffmpeg.exe` 实现：把视频按固定间隔抽帧，
拼成 JPEG sprite 页缓存起来。

> **当前状态**：缓存页是 JPEG（体积约为原 BGRA 的 1/10~1/30）；
> 悬停时由进程内的 `thumbdec.dll` 直接解出当前图块（首次 ~6–8ms、命中页缓存 ~0.9ms、
> 预取相邻页 ~1.6ms），只写一个 `page_<pid>.bgra` 交给 `overlay-add`；
> 没有 DLL 时回退 ffmpeg（~75–85ms）。
> 生成未完成时也能看已写出的页。

**版本**：`1.16.0`（脚本内 `VERSION` 是唯一来源，启动时与 `CACHE_VERSION` 一起写入日志；
也可用 `script-message thumbpreview-version` 查询）。

**工作方式**

1. **一次 ffmpeg 调用**完成：按 `interval` 抽帧 → **HDR 片源先做色调映射**（PQ/HLG → BT.709，
   libplacebo，失败自动回退 zscale）→ 缩放到固定尺寸（`thumb_size` 英寸，按 96 DPI 换算，默认 2.5 in = 240×135；视频按比例缩进 + 居中补边，不变形）
   → 拼图（`tile`）→ 输出 **MJPEG** 页（`-q:v 4`，不再写 BGRA）；
   `fast_decode=yes`（默认）时额外加 `-skip_loop_filter all -sws_flags fast_bilinear`，实测 300s/1080p HEVC 10bit 生成快约 12%；
   生成进程默认以 `belownormal` 优先级运行（`gen_priority`，仅 Windows），减少与主画面的抢核；
2. 同时生成 WebVTT，记录「时间区间 → 第几页 + `#xywh` 裁剪区」；
3. 悬停显示图块（不是整页）：
   - **完整缓存 / 命中缓存（默认）**：`thumbdec.dll` 在 mpv 进程内解码 JPEG 页，
     直接裁出当前图块（240×135 ≈ 127 KB）写到唯一的 `<key>/page_<pid>.bgra`；
     首次解码 ~6–8ms，同一页换图块 ~0.9ms，预取命中 ~1.6ms；
     DLL 内按页缓存（RGB，预算 64MB，上限自适应 4 页）；
   - **回退 ffmpeg**（无 DLL / `decoder=ffmpeg`）：页解码到内存，再切图块；实测 ~75–85ms；
   - 两种路径都先写 `.tmp` 再 `os.rename`，`overlay-add` 不会读到半写文件；
     磁盘上始终只有一个临时文件，换页时覆盖，不预解码；
   - **生成中**：每页一个 `<key>/page_<pid>_<页名>.bgra`（永不复写，保留最近 4 页）；
   页内移动鼠标不解码也不重写文件；
4. 鼠标离开进度条立即删除本进程所有页文件；切文件/退出/重建缓存时同样清掉；
5. **生成中也能预览**：已写出的页可直接显示；页还没写出来时立即隐藏旧缩略图，
   并在生成中每 0.4 秒自动重试（页写出后鼠标不动也会显示），缩略图上方不绘制任何文字；
   无 VTT 时按 `interval` 估算映射，生成完成自动换成精确的 VTT 映射。
   可用 `preview_while_generating=no`（`Alt+g`）改成“生成完才显示”；
   另有 `hover_preview=no`（`Alt+y`）只关悬停显示、不影响生成与缓存。

**技术流程（实现视角）**

> 面向维护者：完整的生成 / 悬停链路、数据模型与关键取舍；日常配置见下一节。

### 生成链路（每个视频一次，后台）

```mermaid
graph LR
    A[载入文件] --> B[prepare_session<br/>计算缓存 key]
    B --> C{meta.txt 存在?}
    C -->|是| D[读 VTT/meta<br/>S.ready=true]
    C -->|否| E[一次 ffmpeg 抽帧]
    E --> F[select → HDR 色调映射（可选）<br/>→ scale/pad → showinfo → tile → MJPEG 页]
    E --> G[-progress → OSD 百分比]
    F --> H[showinfo 时间戳 → thumbs.vtt]
    H --> I[最后写 meta.txt<br/>= 缓存完整]
    I --> J[LRU 容量清理]
```

1. `prepare_session()`：只处理本地文件、有时长、有视频轨；
   `key = v7_<hash64(路径|大小|mtime|interval|tw|th|cols|rows[|q][|hdr=tm1:<曲线>])>`
   —— 只有 HDR 片源多一段 HDR 后缀（SDR 旧缓存继续有效）。
2. 完整缓存（`meta.txt` 存在）→ 读 `thumbs.vtt` + `meta.txt`，不重新生成。
3. 未命中 → **一次 ffmpeg 完成全部工作**：

   ```text
   select='isnan(prev_selected_t)+gte(t-prev_selected_t,<interval>)'
   # 仅 HDR（PQ/HLG）：libplacebo 或 zscale 色调映射到 BT.709
   scale=<tw>:<th>:force_original_aspect_ratio=decrease:force_divisible_by=2
   pad=<tw>:<th>:(ow-iw)/2:(oh-ih)/2,setsar=1
   showinfo
   tile=<cols>x<rows>:padding=0:margin=0
   format=yuvj422p
   → -fps_mode passthrough -f image2 -c:v mjpeg -q:v 4 sheet_%03d.jpg
   ```

   `fast_decode=yes` 时追加 `-skip_loop_filter all -sws_flags fast_bilinear`；
   HDR 且用 libplacebo 时额外加 `-init_hw_device vulkan=vk -filter_hw_device vk`；
   `gen_priority` 非 `normal` 时整个命令由 `cmd /c start "" /b /<level> /wait` 包裹；
   `-progress` 写进度文件供 OSD 轮询。
4. `showinfo` 的真实时间戳写 VTT（不用 `i*interval`，避免累积误差）；
   页非空校验后**最后**写 `meta.txt`（存在即视为完整）。
5. 生成结束后按 `cache_limit_mb` / `cache_low_mb` 做一次 LRU 清理。

### 悬停链路（每次鼠标移动）

```mermaid
graph LR
    A[OSC draw-preview / hover-sec<br/>或鼠标坐标] --> B[时间 t]
    B --> C[VTT cue<br/>无 VTT 时按 interval 估算]
    C --> D{扫动门控<br/>0.35s}
    D -->|扫动中| E[隐藏 + 定时重试]
    D -->|稳定| F{解码器}
    F -->|DLL| G[td_render_tile<br/>JPEG 页 → BGRA 图块]
    F -->|ffmpeg| H[ffmpeg 解码整页<br/>Lua 切图块]
    G --> I[.tmp + rename]
    H --> I
    I --> J[overlay-add<br/>可选 dw/dh]
    J --> K[下一帧 VSync 上屏]
```

1. 时间来源优先级：`user-data/osc/draw-preview`（官方 OSC Preview API，#17518）→
   `user-data/osc/hover-sec` → 鼠标坐标估算（`fallback`）。
2. 映射：`idx=floor(t/interval)`、`page=floor(idx/(cols*rows))`、
   `col=idx%cols`、`row=floor((idx%(cols*rows))/cols)`；生成中无 VTT 时用同一公式估算。
3. 门控：`SCRUB_WINDOW=0.5s`、`PAGE_SETTLE=0.35s`；未生成区域立即隐藏并每 0.4s 重试。
4. 解码：默认 `thumbdec.dll`（进程内、同步 <10ms，成功后预热 ±1 页）；
   失败/缺失回退 ffmpeg（异步子进程）。
5. 显示：`overlay-add id=<overlay_id>`，图块 `offset=0`、`stride=w*4`；
   窗口不足时用 `dw/dh` 缩小。
6. 清理：鼠标离开删 `page_<pid>.bgra`；切文件/退出 `td_clear()` 释放 DLL 页缓存。

### 实测耗时（本机 8 核 / 144Hz）

| 阶段 | 数值 |
|---|---|
| 生成 60s / 1080p HEVC 10bit | 2.37s（≈25× 实时，纯解码受限） |
| 悬停：DLL 冷页 | 6.0–8.3ms |
| 悬停：DLL 页缓存命中 | 0.9ms |
| 悬停：预取相邻页命中 | 1.5–2.3ms |
| 悬停：ffmpeg 回退（跨页） | 75–86ms |
| 图块原子写盘 | 0.89ms |
| `overlay-add`（129KB） | 0.14ms |
| 从视频现抽 1 帧（对照） | 273–459ms |
| HDR 色调映射（20s HLG 片段，整片生成） | 关闭 0.28s；zscale 0.32s；libplacebo 1.53s（含 Vulkan 初始化 ≈1s） |
| HDR 色调映射开销（4K120） | 20s 段（解 2400 帧 / 抽 5 帧）：无映射 6.19s、zscale 5.97s、libplacebo 6.32s；40s 段（抽 9 帧）：zscale 12.72s、libplacebo 12.86s → 长片 ≈+1%，短片以 Vulkan 初始化为主 |
| 生成优先级 `belownormal` | 同片段 1.11s → 1.25s（约 +13%，换主画面更稳） |

### 与 mpv 官方能力的关系

mpv 官方不实现缩略图生成：OSC 只提供 `user-data/osc/draw-preview` 接口（PR #17518），
解码由脚本/子进程完成；官方明确不建议在播放主循环里做第二套解码。
本实现因此采用“预生成 sprite 页 + 进程内解 JPEG”，不 seek 主播放器、不打断播放。

**依赖**：`ffmpeg.exe`（放在 `mpv.exe` 同目录，或加入 `PATH`；也可在配置里写绝对路径）。
可选：`portable_config/plugins/thumbdec.dll`（本仓库提供）用于悬停时的进程内解码；
需要 mpv 使用 LuaJIT 构建（本机 `mpv v0.41.0-1227` 是）。缺失时自动回退 ffmpeg，不影响功能。
注意 DLL 不能放在 `scripts/` 下：mpv 会把那里的 `.dll` 当作 cplugin 自动加载并报错。

**配置**：`portable_config/script-opts/thumbpreview.conf`（改完需重启 mpv）。
配置文件里的值会覆盖脚本内默认值，只改脚本里的数字不会生效。
下表「默认」是**脚本内**默认值；本仓库的 conf 与脚本不同的是 `debug=yes`。

| 选项 | 默认 | 说明 |
|---|---|---|
| `enabled` | `true` | 是否启用（总开关，含生成）；运行时可用 `Alt+t` / `thumbpreview-toggle` 切换 |
| `hover_preview` | `true` | 悬停时是否显示图块；`false` = 不显示但仍照常生成/复用缓存，`thumbpreview-preview` 手动预览仍可用；运行时 `Alt+y` / `thumbpreview-hover` |
| `preview_while_generating` | `true` | 生成中是否预览已写出的页；`false` = 等整部生成完才显示；运行时 `Alt+g` / `thumbpreview-generating` |
| `interval` | `1` | 抽帧间隔（秒），只写数字；代码下限 `0.25` |
| `thumb_size` | `2.5` | 单张缩略图宽度（英寸），按 96 DPI 换算像素；高度固定 16:9（2.5 → 240×135） |
| `cols` / `rows` | `10` / `10` | 每页网格；范围 **1–20**（超出夹到边界并告警），一页最多 `cols×rows` 张 |
| `max_height_ratio` | `0.30` | 预览图最大高度占窗口比例（窗口矮时自动缩小） |
| `margin` | `8` | 预览图与进度条的间距 |
| `generate_on_load` | `yes` | 载入后后台生成；`no` = 首次悬停时再生成 |
| `show_status` | `yes` | 生成时用 OSD 显示进度百分比 |
| `debug` | `no` | 输出调试日志（含各阶段耗时、解码器选择/DLL 路径）；本仓库 conf 为 `yes` |
| `ffmpeg` | 空 | ffmpeg 路径；留空 = 依次查找 `~~/ffmpeg.exe`、`mpv.exe` 同目录、`PATH` |
| `cache_dir` | 空 | 留空 = `~~/cache/thumbpreview`（`~~/cache` 不存在时用 `~~/thumbpreview`） |
| `cache_limit_mb` | `1024` | 缓存总大小上限（MB），达到后按最近访问时间清理；`0` = 不做容量管理 |
| `cache_low_mb` | `512` | 清理后降到的大小（MB）；`0` = 清到空，不能大于上限 |
| `keep_cache` | `yes` | 是否保留缓存；`no` = 切换视频或退出 mpv 时立即删除本次缓存目录（被其它实例占用时跳过）。生成未完成的残缺缓存**无论该值如何**都会在切视频/退出时删除 |
| `jpeg_quality` | `4` | 缓存页 JPEG 质量（2–31，越小画质越好/文件越大）；非 4 会生成新的缓存 key |
| `fast_decode` | `yes` | 抽帧加速：`-skip_loop_filter all -sws_flags fast_bilinear`；240px 下几乎不可见（实测预览区 PSNR ≈ 36.7 dB），`no` = 画质优先 |
| `hdr_tonemap` | `auto` | HDR（PQ/HLG）缩略图的色调映射：`auto`（先 libplacebo，失败回退 zscale）/ `zscale`（纯 CPU，饱和色略艳）/ `placebo`（强制 GPU，无 Vulkan 会失败）/ `off`（不做，发灰） |
| `gen_priority` | `belownormal` | 生成进程优先级（仅 Windows）：`normal` / `belownormal` / `low`；越低越不抢主画面，实测 `belownormal` 生成慢约 10–15% |
| `decoder` | `auto` | 悬停时的 JPEG 页解码器：`auto`（有 DLL 就用）/ `dll`（强制，失败仍回退）/ `ffmpeg`（旧路径） |
| `dll_cache_mb` | `64` | DLL 页缓存**预算**（MB）；实际上限自适应：`max(单页, min(预算, 单页×pages))` |
| `dll_cache_pages` | `4` | 自适应上限考虑的最大页数；10×10 页 → 4 页≈37MB，20×20 页 → 1 页 |
| `dll_prefetch` | `yes` | 在线程里预解码相邻页（±1）；相邻页切换从 ~7ms 降到 ~1.6ms |
| `dll_path` | 空 | DLL 路径；留空 = `~~/plugins/thumbdec.dll`，再退回 `~~/thumbdec.dll` / 脚本上级目录 |
| `fallback` | `auto` | 拿不到 OSC 悬停数据时用鼠标位置估算：`auto` / `always` / `never` |
| `fallback_band` | `90` | 估算模式下，窗口底部多少像素算作进度条区域 |
| `overlay_id` | `63` | `overlay-add` 使用的 id（0–63），与其它脚本冲突时修改 |

**脚本消息**（在命令控制台里执行）

| 消息 | 作用 |
|---|---|
| `script-message thumbpreview-reload` | 删除当前缓存并重新生成 |
| `script-message thumbpreview-toggle` | 开 / 关预览（总开关，含生成） |
| `script-message thumbpreview-hover toggle` | 只开 / 关悬停显示（`yes` / `no` / `toggle`；生成与缓存不受影响） |
| `script-message thumbpreview-generating toggle` | 开口 / 关「生成中预览」（`no` = 生成完才显示） |
| `script-message thumbpreview-interval 2` | 临时改间隔并重新生成，无需重启 |
| `script-message thumbpreview-preview 75.5` | 在指定秒数处显示一次预览 |
| `script-message thumbpreview-hide` | 隐藏预览 |
| `script-message thumbpreview-version` | 显示插件版本与缓存版本 |
| `script-message thumbpreview-cache-clean` | 按容量阈值手动清理一次缓存（OSD 报告目录数与释放体积） |

**缓存**

- 位置由 `cache_dir` 决定（留空 = `~~/cache/thumbpreview`，`~~/cache` 不存在则 `~~/thumbpreview`）；
  key 形如 `v7_<16 位哈希>`，不含视频名；哈希覆盖文件路径、大小、修改时间与抽帧参数，
  同文件同参数只生成一次；HDR 片源额外带 `|hdr=tm1:<tone-mapping 曲线>`，换曲线会重生；
- 目录内容：`sheet_%03d.jpg`（每页一张 MJPEG）、`thumbs.vtt`、
  `meta.txt`（记录 `page_format=jpeg`、页尺寸等，最后写入，存在即视为完整）、
  `last_used`（LRU 时间）、`lock_<pid>`（运行中的实例标记，退出时删除）；
  另外悬停时会在同目录生成显示用的临时文件，不属于长期缓存：
  生成中是 `page_<pid>_<页名>.bgra`（最多保留最近 4 个）；生成完成后是单个
  `page_<pid>.bgra`（换页覆盖）+ 写入中的 `page_<pid>.bgra.tmp`；鼠标离开/切文件/退出时全部删除。
- `meta.txt` 里的 `version` 与脚本内 `CACHE_VERSION` 绑定，升级脚本会自动重建旧缓存；
  `jpeg_quality` 非默认值时会参与缓存 key，同一视频的不同画质各存一份；
- 参考体积：同素材同参数下，JPEG 页约为 BGRA 的 1/10~1/30。
  4K 140 秒素材、`interval=1` 从约 20 MB 降到约 1–2 MB；2 小时 4K 片从 929 MB 降到几十 MB。

**容量管理（LRU）**

- 总大小达到 `cache_limit_mb`（默认 1 GB）后，按「最近访问时间」从旧到新删除整个缓存目录，
  直到不超过 `cache_low_mb`（默认 512 MB）；当前正在播放的视频目录不会被删；
- 访问时间记在 `<key>/last_used`（epoch 秒），命中缓存或生成完成时刷新。Windows 默认不更新
  NTFS 的 last access 时间，mpv 也读不到 atime，所以用独立标记文件；旧缓存缺标记时退回目录 mtime；
- 只在「载入并命中缓存」和「开始生成」两个时机检查，悬停预览本身不触发扫描；
- 只把形如 `v<数字>_...` 的目录当作缓存，误删风险低；手动清理用 `thumbpreview-cache-clean`。

**不保留缓存（`keep_cache=no`）**

- 切换视频（含换文件、`start-file` 判定为新文件）时，先中止生成/解码，再立即删除**上一个视频**的
  缓存目录；退出 mpv 时删除当前视频的缓存目录。
- 删除是异步的（不阻塞退出/切文件）；若生成进程刚被中止、文件句柄尚未释放，会在 1 秒后
  再补删一次（补删前会重新检查占用）。
- **残缺缓存**：本次生成没有跑完（`meta.txt` 未写入）时，切视频/退出会删除整个缓存目录，
  即使 `keep_cache=yes`；避免长时间生成中断后留下无用的半成品占盘。
- 重建缓存（`thumbpreview-reload`）和 `thumbpreview-interval` 复用同一目录时不会异步删目录，
  避免与新的生成进程竞争；缓存由生成流程自行清理。
- 退出时使用**同步删除 + 重试**（最多 8 次、每次间隔 0.1s）：mpv 退出会杀掉异步子进程，
  而 ffmpeg 刚被中止时文件句柄可能尚未释放。
- 多开保护：正在使用某个缓存目录的实例每 4 秒刷新 `<key>/lock_<pid>`（内容为 epoch 秒）。
  删除前会看这个目录里是否有其它实例的新鲜心跳，有就**跳过删除**，交给最后一个使用者退出时处理；
  超过 15 秒未刷新视为对方已退出（崩溃/被杀），其标记会被顺手清掉。
  容量清理（LRU）同样会跳过被其它实例占用的目录。
- 代价：每次播放都会重新抽帧生成；适合临时播放 / 移动硬盘 / 不想留清理痕迹的场景。

**进程内解码 DLL（`thumbdec.dll`）**

- 目的：去掉悬停时启动 `ffmpeg.exe` 的固定开销。实测（本机，8 核）：

  | 阶段 | ffmpeg 子进程 | thumbdec.dll |
  |---|---|---|
  | 进程创建（`cmd /c exit` 基线） | 26ms | — |
  | ffmpeg 加载/初始化 | 22ms | — |
  | JPEG 解码 + 裁图块 + 写盘 | 16ms（crop 先裁后转） | **6.0–8.3ms 首次** |
  | 同页换图块 | 60–80ms | **0.9ms**（命中页缓存） |
  | 已预解码的相邻页 | 60–80ms | **1.4–2.3ms** |
  | `overlay-add` 129KB | 0.14ms | 0.14ms |
  | **合计（跨页）** | **75–86ms** | **~8–10ms（预取命中 ~2ms）** |

- 实现：Rust `cdylib`（`thumbdec 0.2.0` / API 2），只依赖 `zune-jpeg`；mpv 是 LuaJIT 构建，
  因此用 `ffi.load` 直接调用（不需要 cplugin）。
- **自适应页缓存**：`cap = max(页大小, min(budget, 页大小 × max_pages))`。
  10×10（9.3MB/页）→ 4 页 = 37.1MB；20×20（38.9MB/页）→ 只放 1 页，不会因网格变大爆内存。
  缓存 key 为「路径+大小+mtime」，切文件/退出时 `td_clear` 释放并递增 epoch。
- **多线程**：单张 JPEG 的熵解码/IDCT 是顺序的（zune-jpeg 不支持切片并行），
  所以多线程用于**相邻页预解码**：`td_preload_async` 在线程池里解 ±1 页，
  实测 page0 冷解 4.5ms → page1/page2 预取命中 **1.6ms**；
  并发上限 = `dll_cache_pages`，未完成的预解码在切文件时由 epoch 丢弃。
- 与 ffmpeg 的输出一致性：同一页同一切片，`PSNR = inf`（逐字节相同）；
  真实缓存页上 `YAVG=0.57/255`、`SSIM≈0.969`，肉眼无可辨差异。
- 安全：所有入口 `catch_unwind`，返回负错误码；连续 3 次失败自动回退 ffmpeg；
  `decoder=ffmpeg` 可强制旧路径，删掉 DLL 也不影响使用。
- 构建（修改源码后需要重新拷贝到 `portable_config/plugins/`）：

  ```powershell
  cd crates\thumbdec
  cargo build --release
  copy target\release\thumbdec.dll ..\..\portable_config\plugins\
  ```

  > DLL 不要放在 `portable_config/scripts/`：mpv 会把该目录下的 `.dll` 当成 cplugin 自动加载，
  > 日志会出现 `Could not load cplugin script ...`（不影响 FFI 加载，但会刷一条错误）。

**性能与注意**

- 按间隔抽帧需要完整解码视频，4K 长片首次生成可能几十秒到几分钟（OSD 显示百分比）；
  `fast_decode=yes`（默认）实测 300s / 1080p HEVC 10bit：15.4s → **13.5s（－12%）**，
  同一 120s 片段端到端 4.94s → **4.60s**；4K 素材收益更大；
- 生成期间 ffmpeg 会占用多个 CPU 核心，4K 播放可能掉帧，生成完成后缓存复用；
- 实测 4K 120fps 素材单独生成约 3.1x 实时（软解），边播放边生成约 2.3x 实时；
  JPEG 编码额外开销很小，一次生成只写页数+2 个文件，没有逐帧中间文件；
- 中断生成（退出 mpv / 切换文件）后，下次会从头重新生成；
- 悬停：默认路径（DLL）跨页首次 ~8–10ms（其中解码 6.6–7.9ms、写盘 0.9ms、
  overlay 0.14ms），同页换图块 ~1ms；ffmpeg 回退路径跨页 75–86ms。
  DLL 解码是同步的（阻塞脚本线程 <10ms），ffmpeg 回退仍是异步的；
  生成中保留最近 4 个页文件；**完整缓存后改为单文件**（`page_<pid>.bgra`）；
  实测整页与图块的 `overlay-add` 耗时：1920×540（4 MB 页）5.2 ms → 0.5 ms，
  4800×2700（52 MB 页）1.6 ms → 0.7 ms；图块先写 `.tmp` 再改名，避免读到半写文件；
  鼠标离开立即删除所有页文件；
- 快速扫动进度条：短时间内多次换页视为扫动中，**不会每换一页就解码**；
  鼠标停在同一页 0.35s 后才开始解码（DLL 与 ffmpeg 两条路径共用该门控）；
  扫动期间与生成期间都不解码额外页；
  实测（每 180ms 换一页，6s 扫过 19 页）：仅 **2 次主页解码**（首页与停下的最终页），
  此前同类节奏接近每页一次（用户日志 6s 内 28 次）；
- 生成中：已写出的页可以立即预览（600s/720p 素材生成约 2s，实测 t=150s 的页在
  生成完成前就能显示）；估算映射与完成后的 VTT 映射一致（同一图块/偏移）；
  未生成区域立即隐藏预览，并每 0.4s 重试（页写出后无需移动鼠标即可显示）；
- 生成失败后 30 秒内不再因悬停自动重试（避免反复起 ffmpeg）；`thumbpreview-reload` 可强制重试；
- 命中缓存时的容量扫描最多 5 分钟一次；开始生成前强制扫描一次；删目录改为异步执行；
- 调试日志在 `portable_config/logs/mpv.log`，搜 `thumbpreview` 可看到
  `抽帧/拼图完成`、`页解码`、`预览:`（含时间/页/图块/偏移）。

**几个实现要点**

- 采样用 `select` 而非 `fps`：`fps` 的 `round=near` 会把采样点整体推迟约半个间隔
  （实测 `interval=5` 时「5 秒」实际取到 7.4 秒的帧）；
- 缩略图直接取自 sprite 页，误差 ≤ `interval`（采样最密到 0.25s，默认 1s）；
  `interval` 越小越准，代价是生成时间与磁盘占用。
- 悬停显示：`overlay-add` 只接受 BGRA 文件，所以 JPEG 页需要先解码。
  默认由 `thumbdec.dll` 在进程内解码并直接裁出图块；回退路径（ffmpeg）采用
  「整页解码到内存、只写当前图块」而不是「每张图块解码一次」：
  一页最多 `cols×rows` 张，页内移动 0 解码，`overlay-add` 也只读 100 多 KB；
- 页文件按 `page_<pid>_<页名>.bgra` 命名，每页一份、永不复写：
  `overlay-add` 读某一页时，不会遇到文件正被另一次解码覆写、或被切页逻辑删掉的窗口。
  旧实现所有页共用 `page_<pid>.bgra`，快速切页时日志里会出现大量
  `overlay-add 失败 / could not open or read`，1.9.1 起不再出现。
- 异步状态机：`page_io` 维护主解码/预取的世代号与进程句柄；切页/离开时换世代号
  并 abort，旧回调自动失效；解码中再悬停只返回 `decoding`，保留上一张避免闪烁。
  已解码页记在 `ready[页名]`，并按最近使用顺序淘汰到只剩 4 个文件。
- 渐进预览：生成时先写入一份“参数已知”的临时 meta（页尺寸/网格），
  `S.ready=false` 但 `gen.proc` 存在时允许渲染；无 VTT 时用
  `idx = floor(t/interval)` 估算页码与图块位置，有 VTT 后自动改用精确 cue。
- 残留临时页：`page_<pid>_*.bgra` 正常退出 / 切文件 / 鼠标离开即删；`activate()` 会清理
  “非本进程且超过 1 小时未改动”的残留文件，重建缓存时也只清自己的临时页。
- 加载缓存用一次 `readdir` 建名字集合校验页存在，不再逐页 `file_info`。
- 抽帧 / 缩放 / 拼图 / JPEG 编码在同一条滤镜链里完成，最终只写页文件：
  相比「逐帧 PNG → 拼图」少写 100+ 个中间文件，实测快约 15%（4K 素材）。
- `tile` 之后再 `format=yuvj422p`（4:2:2）：只约束宽度为偶数，允许单张高度为奇数（240×135 可直接保留）。
  试过 4:2:0：偶数高度才行，否则会静默裁掉一行（240×135 实际变 240×134），与 meta/VTT 对不上；
  4:2:2 比 4:2:0 大约 1.5 倍，仍远小于 BGRA。宽度会自动取偶数（如 2.51 in → 242）。
- 缩略图尺寸由 `thumb_size`（英寸）自动换算：`宽 = 英寸 × 96`，`高 = 宽 × 9/16`，默认 2.5 in = 240×135；
  不再需要查询宽高比，也避开顶层 `dwidth/dheight` 在换文件时的残留问题；
- 目录创建/删除通过 mpv 的 `subprocess` 执行（无控制台窗口），不使用 `os.execute`；
- `resolve_ffmpeg` 只检查文件是否存在 / `PATH`，不再启动 `ffmpeg -version` 探测
  （旧实现每次加载多花约 0.7s）；
- 同一页的错误（缺页/解码失败）只报一次 `error`，之后同页降为 `debug`，
  避免鼠标移动时反复刷日志；
- `loop-file` 重播同一文件时不会重复生成（按缓存 key 判定）。
- HDR：只有 `video-params/gamma` 为 `pq`/`hlg` 才插色调映射链（BT.2020 原色的 SDR 不重映射）；
  曲线跟随播放器的 `tone-mapping`（zscale 不支持的曲线映射到 `hable`），
  `auto` 下 libplacebo 失败则同一会话回退 zscale 并记住（`hdr_placebo_failed`），
  避免每个 HDR 片源都先白失败一次；回退只重试一次，不会循环。
- 生成优先级：Windows 上用 `cmd /c start "" /b /<level> /wait` 包一层（子进程继承优先级，
  stderr 仍回到 mpv，abort 时实测无残留 ffmpeg）；参数含 `& | < > ^ "` 时自动放弃包装，
  因为 cmd 会重新解析命令行（`%03d` 这种单个 `%` 不受影响）。代价是 `result.status` 变成
  cmd 的退出码，失败通常表现为“抽不到帧”；不用 PowerShell 包装是为了避免跨 shell 的引号风险。
- 删缓存前校验目录名：只接受 `<root>/v<数字>_*`，拒绝删缓存根本身，
  避免参数传错时一次清空全部缓存。

### Lua 脚本

| 脚本 | 作用 |
|---|---|
| `vs-interp.lua` | VapourSynth 插帧预设切换与状态查询 |
| `thumbpreview.lua` | 进度条悬停缩略图预览（详见上一节） |
| `info.lua` | 把时间/时长/文件名/路径/当前字幕复制到剪贴板 |
| `ipc.lua` | 按进程号建立命名管道 `\\.\pipe\mpv_<pid>`，供外部控制 |
| `test.lua` | 脚本模板（`F1` 触发，当前为空实现） |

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
- 缩略图容量清理跳过**本实例**正在播放的目录；其它实例的目录只有在能读到
  `lock_<pid>` 新鲜心跳时才会跳过（心跳每 4s 刷新、15s 过期），实例崩溃后要等
  过期才会被清理。
- 大网格（如 20×20）会把整页 BGRA 读进内存（约 52 MB），启动时会 `warn`；
  建议保持 `cols×rows` 使单页 BGRA ≤ 32 MB。
- RIFE 补帧（`Alt+5`）：不支持 HDR（PQ / HLG / BT.2020 会被拒绝），模型路径不能含中文
  （ncnn 用 ANSI `fopen`）；4K 源不建议开。详见 [`doc/vapoursynth.md`](doc/vapoursynth.md)。
- HDR（PQ / HLG）的缩略图默认做色调映射（`hdr_tonemap=auto`）：libplacebo 与播放器同库、最接近画面，
  失败回退 zscale（无 gamut mapping，饱和色略偏艳）；Dolby Vision 的 RPU 动态元数据不解析，按基层调色。
  HDR 缓存 key 带 `|hdr=tm1:<曲线>`，与以前的无映射缓存不共用。

## 开发进度

> 临时记录，用于跨会话 / 上下文压缩后恢复进度。事项完成后可精简本节。
> 最后更新：2026-11-10

### 当前状态

- `thumbpreview.lua` **1.16.0**（脚本内 `VERSION`），缓存格式 `CACHE_VERSION=7`；
- 1.16.0：HDR 缩略图色调映射（`hdr_tonemap`，libplacebo → zscale 回退）+ 生成优先级 `gen_priority`
  （Windows：`cmd /c start /b /belownormal /wait`）；实测 20s HLG 片段：zscale 0.32s、
  libplacebo 1.54s（含 Vulkan 初始化）、关闭时 0.28s；饱和度 SATAVG：关闭 24.7 / placebo 39.7 / zscale 52.1；
- 1.14.0：新增 `hover_preview` 开关（`Alt+y` / `thumbpreview-hover [yes|no|toggle]`），
  只关闭“悬停时显示图块”，生成/缓存/手动预览（`thumbpreview-preview`）不受影响；
- 1.15.0：新增 `preview_while_generating` 开关（`Alt+g` / `thumbpreview-generating`），
  `no` = 生成期间不显示已完成的页，等整部完成后再出现；
- 缓存页改为 **MJPEG**（`sheet_%03d.jpg`，`-q:v 4`，4:2:2）：同素材下为 BGRA 的 1/10~1/30；
  已验证：10×3 网格（30 张/页）单页 204 KB（BGRA 同等内容 5.18 MB）；页尺寸与 meta/VTT 一致
  （240×135、10×4 → 2400×540；rows=3 → 2400×405）；二次启动命中缓存不重生；
- 悬停：把当前页解码成临时 BGRA，再 `overlay-add`；解码**异步**（不阻塞脚本线程）；
  **生成中**每页一个 `<key>/page_<pid>_<页名>.bgra`（保留最近 4 个）；
  **完整缓存后**页解码到**内存**，只把当前图块写到唯一的 `<key>/page_<pid>.bgra`
  （换页覆盖，不预解码）；实测 2400×1350 页解码 **68–80 ms**，已解码页命中 ~0 ms，页内移动 0 解码；
- 临时页：生成期多页、完成后单文件；鼠标离开/切文件/退出/重建缓存时全部删除；
  `hover_page_ttl`（延迟删除）已移除；
- 修复日志大量 `overlay-add 失败 / could not open or read`：旧实现所有页共用
  `page_<pid>.bgra` 且存在并发写入/删除；现在生成期每页独立文件，完成后单文件但
  严格串行解码、无预取；实测（interval=0.25、4 页、120ms 一次跨页来回切页）报错数 = 0；
- 可配置：`jpeg_quality`（非 4 会生成新 key）、`keep_cache`（`no` = 切视频/退出
  立即删缓存，异步删 + 1 秒后补删；重建/改间隔复用同一目录时不删）；
  多开同一视频时靠 `lock_<pid>` 心跳（每 4 秒，15 秒过期）判定占用，被占用就跳过删除；
  缩略图上方不绘制任何文字（`show_time`/“生成中…”占位已删除）；
  生成中悬停到未生成区：立即隐藏旧缩略图，并每 0.4s 重试，页写出后自动显示；
  快速扫动进度条时不起解码（等在同一页停 0.35s），避免连续启动 ffmpeg 导致卡顿；
  已不做预解码（`prefetch_page` 选项与相关代码已删除）；
- 1.10.0 优化：图块提取（`overlay-add` 只读 127 KB，不再读整页）、
  `resolve_ffmpeg` 去掉 `-version` 探测（省 ~0.7s）、LRU 与残留页清理跳过其它实例、
  同页错误只报一次、退出时同步删除缓存目录（8 次重试）、清理零碎死代码；
  说明：`rows` 默认已是 10，conf 若改大（如 20×20）单页 BGRA 约 52 MB，启动会警告；
- 1.11.0 优化：`fast_decode`（默认开，`-skip_loop_filter all -sws_flags fast_bilinear`，
  300s/1080p HEVC 10bit 生成 15.4s → 13.5s，端到端 4.94s → 4.60s；
  预览区前后对比 PSNR ≈ 36.7 dB，肉眼看不出差别）；图块改为 `.tmp` + `rename` 原子写入；
  不升 `CACHE_VERSION`（旧缓存仍有效，新旧缩略图无可见差异）；
- 1.12.0：新增 `crates/thumbdec`（Rust cdylib，只依赖 `zune-jpeg`）+ `portable_config/plugins/thumbdec.dll`，
  通过 LuaJIT `ffi.load` 在 mpv 进程内把 JPEG 页裁成 BGRA 图块：首次 **6.6–7.9ms**、
  命中页缓存 **0.9ms**（主要是原子写盘），对比 ffmpeg 路径 75–86ms；
  页缓存按「路径+大小+mtime」LRU，默认 32MB，切文件/退出释放；
  任一错误回退 ffmpeg，连续 3 次失败自动禁用 DLL；`decoder` / `dll_cache_mb` / `dll_path` 可配；
  一致性：同一缓存页同一切片与 ffmpeg 输出 **PSNR=inf**；真实缓存页 `YAVG=0.57/255`、`SSIM≈0.969`，
  肉眼无可辨差异；两个测试视频（60s HEVC、1.mp4）悬停截图正常；
- 1.12.0 之前的实测背景：ffmpeg 悬停路径 75–86ms = 进程创建 26ms + ffmpeg 初始化 22ms
  + JPEG 解码/转换/写盘 16–30ms；页缩小到 10×4 只能降到 ~64ms，因此改为进程内解码；
- 1.13.0：DLL 升级到 **0.2.0 / API 2**：
  - 页缓存上限自适应：`max(单页, min(dll_cache_mb, 单页×dll_cache_pages))`；
    实测 10×10 页 4 页 = 37.1MB，插入第 5 页时淘汰最旧页（LRU 已验证）；
  - 相邻页多线程预解码（`dll_prefetch`，`td_preload_async`）：page0 冷解 4.5–8.3ms，
    page1/page2 命中预取 **1.6ms**；并发上限 = `dll_cache_pages`；
    切文件时 `td_clear` 递增 epoch，未完成的预解码结果直接丢弃；
  - 脚本在页面首次解码成功后预热 ±1 页（同页不重复触发）；
  - `cols` / `rows` 范围限制为 **1–20**，越界夹到边界并 `warn`（20×20 已是 13MP / 52MB BGRA）；
  - 说明：单张 JPEG 解码本身无法并行（zune-jpeg 不支持），多线程只用于跨页预取；
- 健壮性：生成失败后 30s 内不因悬停自动重试；生成中读缺页不再刷 error（降为 dbg）；
  `enabled=false` 时 `thumbpreview-interval` 不再强制生成；残留 `page_<pid>_*.bgra` 超过
  1 小时自动清理，重建缓存不删其它实例的临时页；
- 残缺缓存：本次生成未完成时，切视频/退出会删除整个缓存目录（即使 `keep_cache=yes`），
  完整缓存才按 `keep_cache` 保留；
- 性能：命中缓存时容量扫描最多 5 分钟一次（生成前强制）；删目录改异步；
  `progress.txt` 只读末尾 4KB；加载缓存改单次 `readdir` 校验页存在；
- 生成中可预览：已写出的页立即能看，无 VTT 时按 `interval` 估算映射，
  实测 600s/720p 素材（生成 ~2s）在完成前成功显示了 t=150s 的图块，位置与完成后一致；
- 缓存目录名只有 64 位哈希（`v7_<16 位十六进制>`），不含视频名；旧命名/旧版本目录由容量清理逐步淘汰；
  已验证：首次生成 → 目录名无文件名；二次启动命中缓存且刷新 `last_used`；
- 缓存容量管理：总大小达到 `cache_limit_mb`（1 GB）后按 `last_used` 从旧到新清理，
  降到 `cache_low_mb`（512 MB）以下；跳过当前播放的目录；可手动 `thumbpreview-cache-clean`；
- 预览只有一级：按 `interval` 从 sprite 页取图块，误差 ≤ `interval`；
- 默认开关开启（脚本 `enabled=true`，conf 也显式写 `enabled=yes`）；运行时可用 `Alt+t` 切换；
- 调试日志：脚本默认 `debug=false`，但 conf 当前写 `debug=yes`（便于手动测试，测完可改回 `no`）；
  解码器相关日志（ffi 缺失 / DLL 找不到 / 加载失败 / API 过旧 / 连续失败回退 / 加载成功）
  已全部改为 `dbg()`，统一受 `debug` 控制（`87882df`，仅本地提交未推送）；
- 缩略图宽度用 `thumb_size`（英寸）填写：`2.5` → 240×135，`3.0` → 288×162（96 DPI、16:9）；
- 不处理网络流：`current_media()` 继续跳过 `://` 地址（流媒体试验已放弃，见下）；
- `mode=keyframes` 与精确帧（`refine*`）两套旧路径均已删除，conf 无遗留选项；
- **RIFE v4.6（Vulkan / ncnn）补帧接入**（`Alt+5`，默认关闭）：
  - `vs-interp.lua` 新增 `rife` 预设 + 依赖检查 + HDR 拒绝；`input.conf` 新增 `Alt+5`；
  - vpy 为 `vs/60fps-rife-2x.vpy`（2×：24→48 / 25→50 / 30→60），插件与模型放
    `vs/plugins/`、`vs/models/rife-v4.6/`（均不入库）；
  - 实测 RX 9070 XT：1080p 单次推理 29–34ms，mpv 内 30 输出帧约 0.6s（≈20ms/源帧），
    720p ≈14ms、1440p ≈57–74ms；`gpu_id` 默认 0（独显），自动模式可能选到核显（慢 4 倍）；
  - 三条路径已验证：SDR 正常启用、HLG 被拒绝、运行文件缺失时拒绝并提示；
  - 未能从 vpy 读 `_Transfer/_Primaries`（mpv 的 `vf vapoursynth` 不传这些 props），
    所以 HDR 判断放在 Lua 侧；
  - 模型路径含中文会 `RIFE: failed to load model`（ncnn ANSI `fopen`），当前路径为 ASCII；
  - TensorRT（`nvidia_hq`）后端未接入（需要 RTX 40/50）。
- `main` 有未推送的本地提交（解码器日志 `87882df`、RIFE 接入）。

### 已提交并推送

| 提交 | 内容 |
|---|---|
| `fff9a99` | 新增 `thumbpreview.lua` 进度条缩略图预览，并写入本文档 |
| `07e9ab5` | `vs-interp.lua` 的 OSD 时长单位修正（毫秒 → 秒，均 3s） |
| `f1bf36b` | 缩略图生成改为单次 ffmpeg 直出 BGRA sprite 页，并清理死代码/旧流程兼容 |
| `d99ae2e` | 所有 `script-message` 改为显式定向 `script-message-to` |
| `af75708` | 加入精修（两级预览），并删除 `mode=keyframes` |
| `b040d81` | 回退精修（同一位置会闪两次），只保留 sprite；新增 `VERSION` 与 `thumbpreview-version` |
| `fd74a07` | 缩略图统一为 240×240 正方形（9:16 / 16:9 高度一致）；`VERSION` → 1.1.0、`CACHE_VERSION` → 6 |
| `61c5abd` | 尺寸改为英寸（`thumb_size`，2.5 in → 240×135，16:9）；修复 fallback 悬停时间不跟随鼠标 |
| `9b193d8` | `enabled` 由脚本决定（conf 不再覆盖）；重开/首次悬停先读缓存，`reload` 才强制重建 |
| `a88bb78` | 记录流媒体缩略图试验（方案 C）并回退，删除测试脚本/证书/缓存 |
| `3af5c61` | 缩略图缓存加容量管理：达到 1 GB 后按 `last_used` LRU 清理到 512 MB，新增 `thumbpreview-cache-clean` |
| `587c8bd` | 缓存目录名去掉视频名，改为 `v6_<16 位哈希>`（哈希扩为 64 位），删除 `sanitize()`；`VERSION` → 1.6.1 |
| `1e66de2` | 记录 crates.io 调研与 cplugin 结论（本机 mpv 确实支持 DLL 插件） |
| `661c60b` | 缓存页改为 MJPEG（4:2:2，`-q:v 4`），`VERSION` → 1.7.0、`CACHE_VERSION` → 7 |
| `ff7ceb4` | 悬停时把当前页解码成 `page.bgra` 恢复显示（跨页 ~70 ms），`VERSION` → 1.7.1 |
| `9444f78` | 失败冷却、半写页不刷 error、残留临时页清理、扫描节流/异步删目录、readdir 校验 |
| `5121adc` | 生成中可预览（参数已知的临时 meta + 按 interval 估算映射） |
| `00d0f8d` | `rows` 默认改为 10，单页容纳更多图块 |
| `e1b2174` | 悬停页解码改异步 + 预解码下一页 + 生成中占位 + `jpeg_quality`；`VERSION` → 1.9.0 |
| `450e597` | 悬停页改为每页独立文件（修复大量 `overlay-add` 报错），移除 `hover_page_ttl`；`VERSION` → 1.9.1 |
| `190e449` | 新增 `keep_cache`：切视频/退出时立即删缓存；`VERSION` → 1.9.2 |
| `1b792bc` | `keep_cache` 多开保护：`lock_<pid>` 心跳（4s 刷新 / 15s 过期），被占用时跳过删除；`VERSION` → 1.9.3 |
| `b4c955a` | README 审核：补齐配置表、修正缓存路径/预取描述、记录多开与 LRU 限制 |
| `500920d` | 删除缩略图上方的时间标签与“生成中…”占位；`VERSION` → 1.9.4 |
| `fd123e2` | README 记录“跳转后续生成 + 黑页占位”方案（暂缓，未实现） |
| `a51baeb` | 未生成区域立即隐藏旧缩略图并定时重试；`VERSION` → 1.9.5 |
| `0c8f2c1` | 扫动进度条时不解码/不预解码，避免连续起 ffmpeg；`VERSION` → 1.9.6 |
| `6d1b4aa` | 扫动门控 0.15s → 0.35s，生成期间禁预解码；`VERSION` → 1.9.7 |
| `fc356b7` | 完整缓存后改用单个 `page_<pid>.bgra`、禁用预解码；`VERSION` → 1.9.8 |
| `082412f` | 生成未完成时切视频/退出删除残缺缓存目录；`VERSION` → 1.9.9 |
| `0d1906a` | 默认网格与文档对齐（10×10）；`VERSION` → 1.9.10 |
| `373ea74` | 图块提取 + 退出同步删除 + LRU/残留页跳过其它实例 + 清理死代码；`VERSION` → 1.10.0 |
| `e0e2a4f` | `fast_decode` 抽帧加速 + 图块原子写入（`.tmp` + rename）；`VERSION` → 1.11.0 |
| `5940d61` | 进程内 `thumbdec.dll`（自适应页缓存 + 相邻页预取）+ `cols/rows` 限制 1–20；`VERSION` → 1.13.0 |

### 流媒体试验（已放弃）

用独立脚本 `thumbstream.lua` 验证过方案 C，结论是不纳入正式功能，脚本已删除。

| 项 | 结果 |
|---|---|
| 直链 MP4（`vjs.zencdn.net/.../oceans.mp4`，46.6s） | 5 帧约 7s，可用 |
| HLS（`test-streams.mux.dev/x36xhzz`，634s） | 单帧 5~26s（受分片与网络影响），无法接受 |
| 站点 URL | 依赖 yt-dlp；DRM/风控/特殊加密地址经常解析失败，覆盖率不够 |
| HTTPS | ffmpeg 的 OpenSSL 不读 Windows 证书库；`-ca_file` 对 HLS 分片不生效，只能用 `SSL_CERT_FILE`，且 mpv `subprocess.env` 是替换语义，需要先快照父环境 |
| 其它 | 直播/不可 seek 流无意义；`t=0` 可能是黑帧；长视频需要限制帧数，否则请求数量爆炸 |

如果以后要做，建议只针对直链 VOD，并默认 `max_frames=30~60`。

### 两级预览排查结论（供以后参考）

| 结论 | 依据 |
|---|---|
| 同 id 的 `overlay-add` 会替换旧图，不会叠加 | mpv 0.41 的 `cmd_overlay_add` → `replace_overlay()`；实测同 id 依次 add 只保留最后一张 |
| OSC 的 `user-data/osc/draw-preview` 只是占位黑框 + 悬停时间，不画图片 | 内置 `osc.lua` 只发布矩形 ASS 和 `hover-sec`；实测 z 序在 overlay 图片之下 |
| “缩略图显示两次”来自两级预览的回退 | 日志：`15.474` 显示精确帧 `t=0.913`，`15.475` 因 OSC `hover-sec=1.5178` 跳档立即退回 sprite `t=1.067` |
| OSC 的 `hover-sec` 按 0.4~0.6s 一档异步更新 | 日志中依次为 `0.043 → 0.549 → 1.074 → 2.092 → 2.604` |
| 精修输出必须写临时文件再换名 | 沿用上一张精确帧时，可能在 ffmpeg 写入过程中重读 `refine.bgra`（映射失败/半张图） |

### 原生方案调研（crates.io，2026-10-25）

**更正**：本机 mpv 构建启用了 `cplugins`（`mpv --list-features` 可见），
`--script=xxx.dll` 会按 C 插件加载（日志 `Loading cplugin script ...`，二进制含 `mpv_open_cplugin`），
即“DLL 挂载”是官方支持的，之前“没有插件 ABI”的说法作废。

| crate | 版本 | 结论 |
|---|---|---|
| `ez-ffmpeg` | 0.19.3 | 自带 `recipes::thumbnail` / `sprite_sheet`，支持 `hwaccel`；需系统 FFmpeg 7.1–8.x 开发库 |
| `mpv-client-cross` | 4.0.0 | Rust 写 mpv cplugin（cdylib + `mpv_open_cplugin`，支持 Windows）；GPL-3.0 |
| `ffmpeg-next` / `rusty_ffmpeg` | 9.0.0 / 0.17.0+ffmpeg.8.1 | 通用绑定；后者可下载预编译库、Windows 静态链接 |
| `ffmpeg-sidecar` | 2.7.0 | 包 ffmpeg CLI，仍需起进程，不解决延迟 |
| `video-rs` / `media-decode` | 0.12.0 / 0.3.0 | 高层封装；后者视频部分依赖前者 |
| `thumbsdown` / `screens` / `vcsr` / `vimg` | — | **都是 CLI 不是库**，只能参考实现 |
| `hyprforge-video` | 0.1.15 | 运行时 dlopen libmpv 并渲染到内存，但只取首帧 |

**仍存在的硬限制**（实测）：`overlay-add` 只读文件，`memory://` 报
`could not open or read`，cplugin 也绕不过；悬停解码单次 `ffmpeg` 进程约 64 ms，
从源视频随机 seek 单帧 0.27–2.2 s（历史实测）。

**已完成路线**

1. JPEG 页压缩（1.7.0）：929 MB → 约 1/10~1/30，纯 Lua；
2. 悬停页解码（1.7.1）：当前页解码到 `page_<pid>.bgra` 后交给 `overlay-add`，
   换页 ~70 ms，页内 0 ms（1.8.0 起带 pid、离开即删除、生成中可预览）；
3. 若仍要做“原生”（尚未开展）：Rust cplugin（`mpv-client-cross` + `ez-ffmpeg`/`rusty_ffmpeg`），
   RAM LRU + 129 KB 临时 tile；真零磁盘只能上外部覆盖窗口。

### HDR 素材与抽帧速度测试（2026-11-09）

**HDR 缩略图（1.16.0 已实现）**

测试素材 `星降る海.mkv`：3840×2160 / 120fps / HEVC Main10 / **HLG**（arib-std-b67）/ BT.2020 /
Dolby Vision P8.4。当前滤镜链只有 `select + scale/pad`，swscale 只转矩阵、不转传输函数，
所以 HDR 缩略图会发灰偏淡：

| 取样帧（缩到 480×270） | YAVG | SATAVG |
|---|---|---|
| 当前流程（无色彩管理） | 140.6 | **25.8** |
| `zscale` + `tonemap=hable` | 118.7 | 55.2（过饱和，无 gamut mapping） |
| `libplacebo` `bt.2446a` | 108.0 | 35.4 |
| `libplacebo` `bt.2390` + `contrast_recovery=0.4` | 130.1 | 43.5 |

两条可用链路（本机 `ffmpeg.exe` 编译带 `--enable-libzimg --enable-libplacebo`）：

```text
# CPU：纯软件，无额外设备依赖
zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,
tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv

# GPU：画面与播放器一致（mpv.conf 的 tone-mapping=bt.2390 / hdr-contrast-recovery=0.4）
-init_hw_device vulkan=vk -filter_hw_device vk
libplacebo=tonemapping=bt.2390:contrast_recovery=0.4:
colorspace=bt709:color_primaries=bt709:color_trc=bt709:range=tv
```

- 开销可忽略：`select` 在 tonemap 之前，只有被抽中的帧参与映射。
  实测 20s 段（4K120，解 2400 帧 / 抽 5 帧）：无映射 6.19s、zscale 5.97s、libplacebo 6.32s；
  40s 段：zscale 12.72s、libplacebo 12.86s；差异在噪声范围内（≈1%）；
  Vulkan 初始化一次性 +0.1~0.3s；`libplacebo` 不影响 `showinfo` 时间戳（仍为 0/5/10/15），
  VTT 精确帧逻辑不受影响；
- 实现要点（1.16.0）：只在 `video-params/gamma` 为 `pq` / `hlg` 时判定 HDR（BT.2020 原色的 SDR 不重映射）；
  曲线跟随播放器的 `tone-mapping` / `hdr-contrast-recovery`（zscale 不支持的曲线映射到 `hable`）；
  `auto` 下 libplacebo 失败在同一会话内回退 zscale 重试一次；缓存 key 追加 `|hdr=tm1:<tone-mapping>`；
  ffmpeg 不解析 DV RPU，DV 片按基层调色；
- 本机显示器是 HDR（`target-colorspace-hint=auto`、mode=source），播放器**直通 HDR**，
  而缩略图走的是 SDR 参考亮度（~100 nit），实现后可能比画面暗；
  到时可用 zscale 链的 `npl`（标称峰值）或 libplacebo 的目标峰值参数把亮度抬到 200~300 nit 折中。

**mpv 逐帧抽帧速度（对照，不采用）**

被测命令为 thumbfast 式单帧抽取（`--of=image2 --ovc=rawvideo --vf=...format=bgra`）：

| 单帧（t=60s） | 4K120 HLG | 1080p24 SDR |
|---|---|---|
| mpv（`--hwdec=auto`） | **0.39s** | 0.37s |
| mpv（`--hwdec=no`） | 0.28s | — |
| ffmpeg 软件解码 | 1.72s | 0.25s |
| ffmpeg `-hwaccel d3d11va` | 2.14s | — |

完整一套 29 帧：

| 场景 | mpv 逐帧 | ffmpeg 一次性 |
|---|---|---|
| 4K120 HLG，interval=5（采样点正好踩 5s 关键帧） | **9.4s** | 36.4s |
| 4K120 HLG，interval=3（与关键帧错开） | 19.2s | 20.9s（84s 段） |
| 1080p24 SDR，interval=5 | 10.1s | **5.0s** |

结论：ffmpeg 一次性成本与**时长**相关（要解全片），mpv 逐帧与**抽帧数 × 采样点离关键帧的距离**相关。
普通 24~30fps 动画 ffmpeg 快约 2 倍；mpv 只在高帧率 + 稀疏采样 + 采样点正好命中关键帧时占优，不稳定。
另有两条命令的坑：`--pause` 下 mpv 写完帧不退出（须轮询文件再 kill，`--frames=1` 会自动退出且速度相同）；
`--o=` 输出不经过 VO、**不做 HDR 色调映射**（实测 SATAVG 12.5，与 ffmpeg 现状一致）。
**因此生成链路保持「一次 ffmpeg 调用」不变。**

### 关键实测数据


| 项 | 数值 |
|---|---|
| 生成耗时（单独运行） | 旧三段式 54.1s → 单次 ffmpeg **45.8s（−15%）** |
| 生成耗时（边播放边生成） | 78.9s → **61.0s（−23%）** |
| 每次生成写入文件数 | 149 个 → **4 个**（页数 = ceil(帧数/40)） |
| 采样相位误差 | **≤ 1 帧**（`select` 不会累积偏移） |
| 悬停→预览误差 | sprite ≤ `interval`（无额外解码） |
| 磁盘占用 | BGRA：每图块 `tw × th × 4`（240×135 ≈ 127 KB）；4K 140s / interval=1 ≈ 20 MB |
| JPEG 页压缩比 | 极端噪声素材 40 张/页：BGRA 5,184,000 → MJPEG `-q:v 4` (4:2:2) **254,716 字节（≈20×）**；合成素材 30 张/页：**203,724 字节（≈25×）**；真实素材一般在 10–30× |
| 真实长片实测 | 2h26m（8790s）4K、`interval=1`、`rows=10`：88 页 / 8782 帧 / **59 MB**（旧 BGRA 约 929 MB，≈16×） |
| 悬停页解码 | ffmpeg 回退：2400×1350 JPEG → BGRA 约 **66–80 ms**（异步）；DLL：冷页 **6.0–8.3 ms**、命中 0.9 ms；页内换图块 0 ms |
| 相邻页预取 | DLL 线程预解码 ±1 页，命中 **1.5–2.3 ms**（`dll_prefetch=yes`） |
| 渐进预览 | 600s/720p、interval=1、10×10 → 生成 1.99s；t=150s 的页在完成前（t≈2.37s）已能显示，与完成后 VTT 映射一致（sheet_001, offset 6,480,000） |

## 许可

配置与脚本为个人使用整理，第三方着色器、算法与脚本版权归各自作者所有，
详见各文件头部注释（着色器说明文档中已标注上游来源）。
