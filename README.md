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

由 `portable_config/scripts/vs-interp.lua` 驱动，补齐到 60 fps：

| 预设 | 脚本 | 适用 |
|---|---|---|
| MVTools LQ | `vs/60fps-mvtools-lq.vpy` | 低配 / 4K 片源 |
| MVTools MQ | `vs/60fps-mvtools-mq.vpy` | 1080p / 1440p，默认推荐 |
| MVTools HQ | `vs/60fps-mvtools-hq.vpy` | 画质优先 |
| SVPFlow MQ | `vs/60fps-svpflow-mq.vpy` | 需要更强运动补偿 |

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
拼成 sprite sheet，鼠标悬停进度条时显示对应帧。

**版本**：`1.5.1`（脚本内 `VERSION` 是唯一来源，启动时与 `CACHE_VERSION` 一起写入日志；
也可用 `script-message thumbpreview-version` 查询）。

**工作方式**

1. **一次 ffmpeg 调用**完成：按 `interval` 抽帧 → 缩放到固定尺寸（`thumb_size` 英寸，按 96 DPI 换算，默认 2.5 in = 240×135；视频按比例缩进 + 居中补边，不变形）
   → 拼图（`tile`）→ 直接输出 BGRA 原始像素页，不经 PNG 中转；
2. 同时生成 WebVTT，记录「时间区间 → 第几页 + `#xywh` 裁剪区」；
3. 悬停时用 `overlay-add` 从对应页的 BGRA 中裁剪出图块，贴在进度条上方、水平跟随鼠标。

**依赖**：`ffmpeg.exe`（放在 `mpv.exe` 同目录，或加入 `PATH`；也可在配置里写绝对路径）。

**配置**：`portable_config/script-opts/thumbpreview.conf`（改完需重启 mpv）。
配置文件里的值会覆盖脚本内默认值，只改脚本里的数字不会生效。

| 选项 | 默认 | 说明 |
|---|---|---|
| `enabled` | `false` | 是否启用；conf 不写则用脚本默认值，运行时可用 `Alt+t` 切换 |
| `interval` | `1` | 抽帧间隔（秒），只写数字 |
| `thumb_size` | `2.5` | 单张缩略图宽度（英寸），按 96 DPI 换算像素；高度按 16:9 计算（2.5 → 240×135） |
| `cols` / `rows` | `10` / `4` | 每页网格，一页 40 张；整页读取可减小 overlay 文件偏移 |
| `max_height_ratio` | `0.30` | 预览图最大高度占窗口比例（窗口矮时自动缩小） |
| `margin` | `8` | 预览图与进度条的间距 |
| `generate_on_load` | `yes` | 载入后后台生成；`no` = 首次悬停时再生成 |
| `show_status` | `yes` | 生成时用 OSD 显示进度百分比 |
| `debug` | `yes` | 输出调试日志（含各阶段耗时） |
| `cache_dir` | 空 | 默认 `~~/cache/thumbpreview` |
| `fallback` | `auto` | 拿不到 OSC 悬停数据时用鼠标位置估算 |

**脚本消息**（在命令控制台里执行）

| 消息 | 作用 |
|---|---|
| `script-message thumbpreview-reload` | 删除当前缓存并重新生成 |
| `script-message thumbpreview-toggle` | 开 / 关预览 |
| `script-message thumbpreview-interval 2` | 临时改间隔并重新生成，无需重启 |
| `script-message thumbpreview-preview 75.5` | 在指定秒数处显示一次预览 |
| `script-message thumbpreview-hide` | 隐藏预览 |
| `script-message thumbpreview-version` | 显示插件版本与缓存版本 |

**缓存**

- 位置 `portable_config/cache/thumbpreview/<key>/`，key 由文件路径、大小、修改时间与抽帧参数决定，
  同文件同参数只生成一次；
- 目录内容：`sheet_%03d.bgra`（每页一个 BGRA 文件，overlay 直接读取）、
  `thumbs.vtt`、`meta.txt`（最后写入，存在即视为完整）；
- `meta.txt` 里的 `version` 与脚本内 `CACHE_VERSION` 绑定，升级脚本会自动重建旧缓存；
- 参考体积：4K 140 秒素材、`interval=1` → 141 张 / 4 页，约 20 MB。

**性能与注意**

- 按间隔抽帧需要完整解码视频，4K 长片首次生成可能几十秒到几分钟（OSD 显示百分比）；
- 生成期间 ffmpeg 会占用多个 CPU 核心，4K 播放可能掉帧，生成完成后缓存复用；
- 实测 4K 120fps 素材单独生成约 3.1x 实时（软解），边播放边生成约 2.3x 实时；
  一次生成只写 4 个文件（页数与 `cols × rows` 有关），没有逐帧中间文件；
- 中断生成（退出 mpv / 切换文件）后，下次会从头重新生成；
- 悬停预览只读缓存里的 sprite 页，不额外起 ffmpeg，不占 CPU；
- 调试日志在 `portable_config/logs/mpv.log`，搜 `thumbpreview` 可看到
  `抽帧/拼图完成`（含耗时与解码速率）、`预览:` 和 `总耗时`。

**几个实现要点**

- 采样用 `select` 而非 `fps`：`fps` 的 `round=near` 会把采样点整体推迟约半个间隔
  （实测 `interval=5` 时「5 秒」实际取到 7.4 秒的帧）；
- 缩略图直接取自 sprite 页，误差 ≤ `interval`（采样最密到 0.25s，默认 1s）；
  `interval` 越小越准，代价是生成时间与磁盘占用。
- 抽帧 / 缩放 / 拼图 / BGRA 在同一条滤镜链里完成，最终只写 sprite 页：
  相比「逐帧 PNG → 拼图 → 转 BGRA」少写 100+ 个中间文件，实测快约 15%（4K 素材）。
- 缩略图尺寸由 `thumb_size`（英寸）自动换算：`宽 = 英寸 × 96`，`高 = 宽 × 9/16`，默认 2.5 in = 240×135；
  不再需要查询宽高比，也避开顶层 `dwidth/dheight` 在换文件时的残留问题；
- 目录创建/删除通过 mpv 的 `subprocess` 执行（无控制台窗口），不使用 `os.execute`；
- `loop-file` 重播同一文件时不会重复生成（按缓存 key 判定）。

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

## 开发进度

> 临时记录，用于跨会话 / 上下文压缩后恢复进度。事项完成后可精简本节。
> 最后更新：2026-10-25

### 当前状态

- `thumbpreview.lua` **1.5.1**（脚本内 `VERSION`），缓存格式 `CACHE_VERSION=6`；
- 预览只有一级：按 `interval` 从 sprite 页取图块，悬停误差 ≤ `interval`；
- 默认开关开启（脚本 `enabled=true`，conf 也显式写 `enabled=yes`）；运行时可用 `Alt+t` 切换；
- 调试日志关闭（脚本 `debug=false`，conf `debug=no`）；
- 缩略图宽度用 `thumb_size`（英寸）填写：`2.5` → 240×135，`3.0` → 288×162（96 DPI、16:9）；
- 不处理网络流：`current_media()` 继续跳过 `://` 地址（流媒体试验已放弃，见下）；
- `mode=keyframes` 与精确帧（`refine*`）两套旧路径均已删除，conf 无遗留选项；
- `main` 与 `origin/main` 同步。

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

### 方案取舍

| 方案 | 说明 | 结论 |
|---|---|---|
| A：最近采样点匹配 + 磁盘预算自适应 | 悬停误差 ≤ `interval/2`，代价值在磁盘与 page 数 | **未采用**，实验脚本已删除 |
| B：sprite 秒出 + 悬停静止后抽精确帧 | 静止后为帧级准确；4K 单次 0.3~2.2s | **已回退**（`b040d81`）：精修完成后鼠标一动会退回 sprite，同一位置会闪两次 |
| C：流媒体（yt-dlp 解析 + 按时间点 seek） | 直链 MP4 可行；HLS 单帧 5~26s，站点依赖 yt-dlp/证书，成功率低 | **已放弃**：测试脚本、证书、缓存已删除 |

B 回退后只保留 sprite 预览（一次生成、一次显示）。如果后续仍要提高精度，
优先考虑调小 `interval`（误差与生成耗时/磁盘线性相关）。

已验证：`2.mp4` 精确帧 0.08s 就绪；4K 素材该位置 0.35s；单帧 seek 延迟
0.27~2.2s（取决于落在关键帧后的距离）。A 的实测（预算 1MB → interval 1→3.924s、
`t=2.1s` 选 3.924s 图块）仅作为取舍依据保留。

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

### 关键实测数据

测试素材：`test/星降る海.mkv`（4K 120fps Dolby Vision HEVC，140.8s），`interval=1`。

| 项 | 数值 |
|---|---|
| 生成耗时（单独运行） | 旧三段式 54.1s → 单次 ffmpeg **45.8s（−15%）** |
| 生成耗时（边播放边生成） | 78.9s → **61.0s（−23%）** |
| 每次生成写入文件数 | 149 个 → **4 个**（页数 = ceil(帧数/40)） |
| 采样相位误差 | **≤ 1 帧**（`select` 不会累积偏移） |
| 悬停→预览误差 | sprite ≤ `interval`（无额外解码） |
| 磁盘占用 | 每图块 `tw × th × 4` 字节（240×135 ≈ 127KB）；4K 140s / interval=1 ≈ 20MB（4 页） |

### 已修复的问题（便于回溯）

| 现象 | 原因 / 处理 |
|---|---|
| 缩略图不按 `interval` 出现 | 旧配置 `mode=keyframes` 只解关键帧；改默认按间隔取帧并去掉 `max_thumbs` 自动放大间隔（后续已直接删除 `mode`） |
| `interval=5` 时“5 秒”实际取到 7.4s | ffmpeg `fps` 滤镜（`round=near`）整体推迟采样；改用 `select` |
| 缩略图偶尔“显示两次” | 精修完成后 `hover-sec` 跳档会把精确帧退回 sprite；整条精修路径已回退（`b040d81`） |
| 9:16 与 16:9 缩略图高度不一致 | 尺寸改为固定值（`thumb_size` 英寸，默认 2.5 → 240×135），按 96 DPI 换算、高度 16:9，视频按比例缩放后居中补边 |
| 竖屏/特殊比例缩略图变形 | 早期用顶层 `dwidth/dheight`，换文件时仍是上一个文件的尺寸；现已不再依赖宽高比 |
| 生成时弹出 cmd 窗口闪几下 | `os.execute` 会创建控制台；改走 mpv `subprocess`（`CREATE_NO_WINDOW`） |
| 生成永远完不成 | `loop-file` 重播触发 `start-file` → `reset_state()` 中止生成；改为仅换文件时重置 |
| 脚本里 `enabled=false` 不生效 | conf 里写了 `enabled=yes` 覆盖了脚本默认值；已把该项从 conf 移除，默认值以脚本为准 |
| 关掉再开/首次悬停会重建缓存 | `ensure_generated()` 直接调生成；现在先读缓存，确实缺失才生成（`reload` 仍强制重建） |
| 4K 首次生成像“没反应” | 需要完整解码（旧流程 79s）；加 `-progress` 进度 OSD + 单次 ffmpeg 降至 61s |

### 下一步（可选）

1. 精度：调小 `interval`（代码下限 0.25），误差、生成时间与磁盘同步变化；
2. 尺寸：让 `dw/dh` 对齐 OSC `draw-preview` 的规则（`max_thumb_size`/25%），
   可消掉图片底部约 8px 的黑色占位条；
3. 若要恢复精确帧：改成“悬停静止后一次性显示”，避免“精确 → 粗帧”回退；
4. 缓存目录可随时删除重建：`portable_config/cache/thumbpreview`（当前只读 v6）；
5. 临时测试脚本目录（未入库）可随时删除，如 `tp_o/`、`tp_x/`。

## 许可

配置与脚本为个人使用整理，第三方着色器、算法与脚本版权归各自作者所有，
详见各文件头部注释（着色器说明文档中已标注上游来源）。
