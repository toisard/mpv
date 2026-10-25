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
拼成 JPEG sprite 页缓存起来。

> **当前状态**：缓存页是 JPEG（体积约为原 BGRA 的 1/10~1/30）；
> 悬停时把当前页解码成 `page_<pid>_<页名>.bgra` 临时文件（每页一份、不覆写），再交给 `overlay-add`；
> 生成未完成时也能看已写出的页。

**版本**：`1.9.3`（脚本内 `VERSION` 是唯一来源，启动时与 `CACHE_VERSION` 一起写入日志；
也可用 `script-message thumbpreview-version` 查询）。

**工作方式**

1. **一次 ffmpeg 调用**完成：按 `interval` 抽帧 → 缩放到固定尺寸（`thumb_size` 英寸，按 96 DPI 换算，默认 2.5 in = 240×135；视频按比例缩进 + 居中补边，不变形）
   → 拼图（`tile`）→ 输出 **MJPEG** 页（`-q:v 4`，不再写 BGRA）；
2. 同时生成 WebVTT，记录「时间区间 → 第几页 + `#xywh` 裁剪区」；
3. 悬停时把当前页解码成 `<key>/page_<pid>_<页名>.bgra`（每页一份、永不复写），
   再用 `overlay-add` 按 offset/stride 裁出图块显示；
   解码**异步**执行（不阻塞脚本线程），页内移动鼠标不解码；
   默认解码完当前页后**后台预解码下一页**（写入它自己的文件）；
   保留最近 4 个页文件，来回切页不重复解码；
4. 鼠标离开进度条立即删除本进程所有页文件；切文件/退出/重建缓存时同样清掉；
5. **生成中也能预览**：已写出的页可直接显示，页还没写出来时显示“生成中…”占位；
   无 VTT 时按 `interval` 估算映射，生成完成自动换成精确的 VTT 映射。

**依赖**：`ffmpeg.exe`（放在 `mpv.exe` 同目录，或加入 `PATH`；也可在配置里写绝对路径）。

**配置**：`portable_config/script-opts/thumbpreview.conf`（改完需重启 mpv）。
配置文件里的值会覆盖脚本内默认值，只改脚本里的数字不会生效。
下表「默认」是**脚本内**默认值；本仓库的 conf 与脚本不同的是 `rows=10`、`debug=yes`。

| 选项 | 默认 | 说明 |
|---|---|---|
| `enabled` | `true` | 是否启用；运行时可用 `Alt+t` / `thumbpreview-toggle` 切换 |
| `interval` | `1` | 抽帧间隔（秒），只写数字；代码下限 `0.25` |
| `thumb_size` | `2.5` | 单张缩略图宽度（英寸），按 96 DPI 换算像素；高度固定 16:9（2.5 → 240×135） |
| `cols` / `rows` | `10` / `4` | 每页网格；一页最多 `cols×rows` 张（本仓库 conf 为 10×10，即 100 张/页） |
| `max_height_ratio` | `0.30` | 预览图最大高度占窗口比例（窗口矮时自动缩小） |
| `margin` | `8` | 预览图与进度条的间距 |
| `generate_on_load` | `yes` | 载入后后台生成；`no` = 首次悬停时再生成 |
| `show_status` | `yes` | 生成时用 OSD 显示进度百分比 |
| `debug` | `no` | 输出调试日志（含各阶段耗时）；本仓库 conf 为 `yes` |
| `ffmpeg` | 空 | ffmpeg 路径；留空 = 依次查找 `~~/ffmpeg.exe`、`mpv.exe` 同目录、`PATH` |
| `cache_dir` | 空 | 留空 = `~~/cache/thumbpreview`（`~~/cache` 不存在时用 `~~/thumbpreview`） |
| `cache_limit_mb` | `1024` | 缓存总大小上限（MB），达到后按最近访问时间清理；`0` = 不做容量管理 |
| `cache_low_mb` | `512` | 清理后降到的大小（MB）；`0` = 清到空，不能大于上限 |
| `keep_cache` | `yes` | 是否保留缓存；`no` = 切换视频或退出 mpv 时立即删除本次缓存目录（被其它实例占用时跳过） |
| `jpeg_quality` | `4` | 缓存页 JPEG 质量（2–31，越小画质越好/文件越大）；非 4 会生成新的缓存 key |
| `prefetch_page` | `yes` | 悬停后后台预解码下一页（跳页时省一次 ~70 ms） |
| `fallback` | `auto` | 拿不到 OSC 悬停数据时用鼠标位置估算：`auto` / `always` / `never` |
| `fallback_band` | `90` | 估算模式下，窗口底部多少像素算作进度条区域 |
| `show_time` | `no` | 在预览图上方额外显示时间（内置 OSC 已有时间提示） |
| `overlay_id` | `63` | `overlay-add` 使用的 id（0–63），与其它脚本冲突时修改 |

**脚本消息**（在命令控制台里执行）

| 消息 | 作用 |
|---|---|
| `script-message thumbpreview-reload` | 删除当前缓存并重新生成 |
| `script-message thumbpreview-toggle` | 开 / 关预览 |
| `script-message thumbpreview-interval 2` | 临时改间隔并重新生成，无需重启 |
| `script-message thumbpreview-preview 75.5` | 在指定秒数处显示一次预览 |
| `script-message thumbpreview-hide` | 隐藏预览 |
| `script-message thumbpreview-version` | 显示插件版本与缓存版本 |
| `script-message thumbpreview-cache-clean` | 按容量阈值手动清理一次缓存（OSD 报告目录数与释放体积） |

**缓存**

- 位置由 `cache_dir` 决定（留空 = `~~/cache/thumbpreview`，`~~/cache` 不存在则 `~~/thumbpreview`）；
  key 形如 `v7_<16 位哈希>`，不含视频名；哈希覆盖文件路径、大小、修改时间与抽帧参数，
  同文件同参数只生成一次；
- 目录内容：`sheet_%03d.jpg`（每页一张 MJPEG）、`thumbs.vtt`、
  `meta.txt`（记录 `page_format=jpeg`、页尺寸等，最后写入，存在即视为完整）、
  `last_used`（LRU 时间）、`lock_<pid>`（运行中的实例标记，退出时删除）；
  另外悬停时会在同目录生成 `page_<pid>_<页名>.bgra`（每页一份，最多保留最近 4 个；
  鼠标离开/切文件/退出时全部删除），它只是显示用的临时文件，不属于长期缓存。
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
- 重建缓存（`thumbpreview-reload`）和 `thumbpreview-interval` 复用同一目录时不会异步删目录，
  避免与新的生成进程竞争；缓存由生成流程自行清理。
- 多开保护：正在使用某个缓存目录的实例每 4 秒刷新 `<key>/lock_<pid>`（内容为 epoch 秒）。
  删除前会看这个目录里是否有其它实例的新鲜心跳，有就**跳过删除**，交给最后一个使用者退出时处理；
  超过 15 秒未刷新视为对方已退出（崩溃/被杀），其标记会被顺手清掉。
- 代价：每次播放都会重新抽帧生成；适合临时播放 / 移动硬盘 / 不想留清理痕迹的场景。

**性能与注意**

- 按间隔抽帧需要完整解码视频，4K 长片首次生成可能几十秒到几分钟（OSD 显示百分比）；
- 生成期间 ffmpeg 会占用多个 CPU 核心，4K 播放可能掉帧，生成完成后缓存复用；
- 实测 4K 120fps 素材单独生成约 3.1x 实时（软解），边播放边生成约 2.3x 实时；
  JPEG 编码额外开销很小，一次生成只写页数+2 个文件，没有逐帧中间文件；
- 中断生成（退出 mpv / 切换文件）后，下次会从头重新生成；
- 悬停：同页内换位置不额外起 ffmpeg；跨页解码是**异步**的，不阻塞脚本线程；
  解码完当前页会在后台预解码下一页；已解码的页保留最近 4 个，来回切页 0 解码；
  鼠标离开立即删除所有页文件，解码是异步的，不影响视频/OSD 响应；
- 生成中：已写出的页可以立即预览（600s/720p 素材生成约 2s，实测 t=150s 的页在
  生成完成前就能显示）；估算映射与完成后的 VTT 映射一致（同一图块/偏移）；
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
  采用「整页解码到一个独立文件并复用」而不是「每张图块解码一次」：
  一页最多 `cols×rows` 张（本仓库 conf 为 100），页内移动 0 解码；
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
- 缩略图容量清理只跳过**本实例**正在播放的目录，不检查其它实例的 `lock_<pid>`；
  多开且缓存总量达到上限时，理论上可能删到别的实例正在使用的目录
  （`keep_cache=no` 的删除逻辑已做占用检查，不受此影响）。

## 开发进度

> 临时记录，用于跨会话 / 上下文压缩后恢复进度。事项完成后可精简本节。
> 最后更新：2026-10-25

### 当前状态

- `thumbpreview.lua` **1.9.3**（脚本内 `VERSION`），缓存格式 `CACHE_VERSION=7`；
- 缓存页改为 **MJPEG**（`sheet_%03d.jpg`，`-q:v 4`，4:2:2）：同素材下为 BGRA 的 1/10~1/30；
  已验证：10×3 网格（30 张/页）单页 204 KB（BGRA 同等内容 5.18 MB）；页尺寸与 meta/VTT 一致
  （240×135、10×4 → 2400×540；rows=3 → 2400×405）；二次启动命中缓存不重生；
- 悬停：把当前页解码成 `<key>/page_<pid>_<页名>.bgra`，再 `overlay-add`；
  解码**异步**（不阻塞脚本线程），并默认后台预解码下一页；
  实测 2400×1350 页解码 **68–80 ms**（异步），已解码页命中 ~0 ms，页内移动 0 解码；
- 临时页：每页一个文件、永不复写，最多保留最近 4 个；
  鼠标离开/切文件/退出/重建缓存时全部删除；`hover_page_ttl`（延迟删除）已移除；
- 修复日志大量 `overlay-add 失败 / could not open or read`：旧实现所有页共用
  `page_<pid>.bgra`，切页/预取会覆写或删除正在被 `overlay-add` 读的文件；
  实测（interval=0.25、4 页、120ms 一次跨页来回切页）报错数 = 0，隐藏后残留临时页 = 0；
- 可配置：`jpeg_quality`（非 4 会生成新 key）、`prefetch_page`、`keep_cache`（`no` = 切视频/退出
  立即删缓存，异步删 + 1 秒后补删；重建/改间隔复用同一目录时不删）；
  多开同一视频时靠 `lock_<pid>` 心跳（每 4 秒，15 秒过期）判定占用，被占用就跳过删除；
  生成中目标页未写出时显示“生成中…”占位；
- 健壮性：生成失败后 30s 内不因悬停自动重试；生成中读缺页不再刷 error（降为 dbg）；
  `enabled=false` 时 `thumbpreview-interval` 不再强制生成；残留 `page_<pid>_*.bgra` 超过
  1 小时自动清理，重建缓存不删其它实例的临时页；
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

### 关键实测数据

测试素材：`test/星降る海.mkv`（4K 120fps Dolby Vision HEVC，140.8s），`interval=1`。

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
| 悬停页解码 | 2400×1350 JPEG → BGRA 约 **66–80 ms**（异步，不阻塞脚本线程）；2400×540 同量级；页内换图块 0 ms |
| 预解码下一页 | 解码完成后后台预取下一页（~60 ms）；下一页直接命中已解码文件 `~0 ms`（1.9.1 起不再 rename） |
| 渐进预览 | 600s/720p、interval=1、10×10 → 生成 1.99s；t=150s 的页在完成前（t≈2.37s）已能显示，与完成后 VTT 映射一致（sheet_001, offset 6,480,000） |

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
| 脚本里 `enabled=false` 不生效 | conf 的 `enabled=yes` 会覆盖脚本默认值（`mp.options` 的正常行为）；运行时用 `Alt+t` 切换，不回写 conf |
| 关掉再开/首次悬停会重建缓存 | `ensure_generated()` 直接调生成；现在先读缓存，确实缺失才生成（`reload` 仍强制重建） |
| 4K 首次生成像“没反应” | 需要完整解码（旧流程 79s）；加 `-progress` 进度 OSD + 单次 ffmpeg 降至 61s |

### 下一步（可选）

1. 精度：调小 `interval`（代码下限 0.25），误差、生成时间与磁盘同步变化；
2. 尺寸：让 `dw/dh` 对齐 OSC `draw-preview` 的规则（`max_thumb_size`/25%），
   可消掉图片底部约 8px 的黑色占位条；
3. 若要恢复精确帧：改成“悬停静止后一次性显示”，避免“精确 → 粗帧”回退；
4. 缓存目录可随时整目录删除重建（`portable_config/cache/thumbpreview`），当前格式为 `v7`；
5. 不想留缓存时用 `keep_cache=no`；需多开同一视频时建议保持 `yes`，避免互相删页；
6. 临时测试脚本（不入库）用完即删：`tp_*.lua`、`tp_*.log`、`tp_cache/`。

## 许可

配置与脚本为个人使用整理，第三方着色器、算法与脚本版权归各自作者所有，
详见各文件头部注释（着色器说明文档中已标注上游来源）。
