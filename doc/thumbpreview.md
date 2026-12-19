# 进度条缩略图预览（C 插件 thumbpreview）

由 `portable_config/plugins/thumbpreview.dll` 提供，在 `portable_config/mpv.conf` 中通过
`script="~~/plugins/thumbpreview.dll"` 加载。纯 C mpv cplugin，**不链接 FFmpeg、不依赖 Lua、
不调用外部 `ffmpeg.exe`、不做后台生成、不写磁盘缓存**。
当前版本 `0.6.5`。

## 工作方式

1. 监听 mpv 内置 OSC 的 Preview API 的 `user-data/osc/draw-preview`（`x`、`y`、`w`、`h`、`hover-sec`）。
   - 使用 mpv 内置 OSC（`portable_config/obs.conf` 为 `osc=yes`，不修改内置 OSC）；
   - 内置 OSC 按视频显示宽高比给出预览框（默认最大边 200px）；插件将该请求框换算为
     **固定 16:9 画框**：长边取原请求框长边（如 200 → 200×113），水平对齐原框中心、
     底边与原框底边对齐；非 16:9 视频在 16:9 画框内等比缩放并补黑边；
2. 悬停时按需取**精确目标帧**（无近似帧、无磁盘缓存）：
   - 插件通过 cplugin 动态符号指针在主 mpv 进程内创建一个隐藏 libmpv 实例
     （`config=no`、`load-scripts=no`、`vo=null`、`ao=null`、`audio=no`、`osc=no`、
     `pause=yes`、`cache=no`、`hwdec=auto-copy`）；首次悬停才创建/加载文件，切文件时停止旧会话释放资源；
   - 对该实例 `seek <sec> absolute+exact`，等 `seeking=false` 且 `time-pos` 到位后调用
     `screenshot-raw`（`flags=video, format=bgra`）直接取得原始 BGRA（`MPV_FORMAT_BYTE_ARRAY`）；
   - 视频缩放与 HDR 色调映射由 mpv 自身的滤镜链完成，插件内不做任何像素色彩运算：
     - SDR：`lavfi=[scale=box_w:box_h:force_original_aspect_ratio=decrease:flags=area,format=bgra]`；
     - HDR（优先 `video-params/gamma` 为 `pq`/`hlg`；缺失时回退 `primaries=bt2020` 或
       `pixelformat` 为 10/12/16-bit）：
       `scale` → `yuv444p10le` → `zscale(t=linear:npl=100)` → `gbrpf32le` → `zscale(p=bt709)` →
       `tonemap(hable, desat=0)` → `zscale(t=bt709:m=bt709:r=tv)` → `bgra`；
   - seek 完成判定要求观察到 `seeking=true` 或 `time-pos` 变化，并在 `time-pos` 与目标误差 ≤0.05s
     且非 seeking 时才截图，避免取到 seek 前的旧帧；隐藏实例收到 `END_FILE`（损坏/缺失文件）
     立即失败，不等待超时；同会话内加载失败的文件会记录失败原因，后续悬停快速失败；
   - 截图几何与数据长度做防御校验，异常尺寸按最近邻缩放居中（正常由 mpv 滤镜缩放）；
   - 异形尺寸视频由 mpv 等比输出到固定 16:9 画框内（如 200×113 画框：
     9:16 输出 64×113、4:3 输出 151×113、21:9 输出 200×86、16:9 输出 200×113），
     插件将 BGRA 帧居中放入 16:9 画布，两侧/上下补黑边；
   - 直接通过 `overlay-add` 的内存地址模式（`&<地址>` + `stride`）显示，
     无临时文件、无磁盘写入；显示区域为固定 16:9 画框。
3. 交互优化：
   - 自适应合并：空闲后的首次悬停立即解码；快速连续移动时仅做 30ms 静默合并，
     鼠标停下后只解码最终位置；首次悬停的 helper 创建/文件加载与合并过程重叠进行；
   - 新请求/鼠标离开会取消旧请求（seek 等待循环检查取消标记），取消不复位快速请求状态，
     扫过已显示帧附近仍保持合并；
   - 鼠标离开、切文件、退出时执行 `overlay-remove`，并停止/销毁隐藏实例释放资源；
     关闭开关（`Alt+t`）会停止当前文件并销毁隐藏实例释放内存，重新开启后按需重建；
   - 日志带锁，按 32 行批量刷新；超过 2 MiB 时启动时截断。
4. 不创建缓存目录、不写 `sheet_*.jpg` / `index.bin` / `meta.txt` / `lock`；
   旧版本遗留的 `portable_config/cache/thumbpreview/` 可手动删除，插件不再读取或写入。

## 方案演进与取舍

早期版本由插件静态链接精简 FFmpeg（libavformat/libavcodec/libswscale/libavutil），
自行打开媒体、seek、解码并做缩放/HDR 转换，DLL 约 10 MB。现在改为不在插件内嵌 FFmpeg，
而是复用 mpv 自身的解复用、解码与滤镜能力，产物体积约 100 KB 级，解码速度也更高。

### 为什么用同进程隐藏 libmpv 实例

- 主播放器公开接口只有 `screenshot-raw`（当前播放帧），没有“按时间解码某一帧”的命令；
  直接让主实例 seek 会打断播放（画面跳动、缓冲/音频状态受影响），不可取；
- 当前 `mpv.exe` 导出了完整 libmpv 客户端 API（`mpv_create`、`mpv_command_node`、
  `mpv_wait_event` 等），cplugin 可通过动态符号指针在主进程内再创建一个隐藏实例，
  无需外部进程、额外 DLL、Lua 或无命名管道/IPC，也没有临时文件；
- 隐藏实例不加载 `mpv.conf`/脚本/插件（`config=no`、`load-scripts=no`），避免递归与弹窗。

### 原型验证数据（2026-12-19，HDR.mkv 4K120 10-bit / RGB.mkv / vertical.mkv）

- 实例创建 + 初始化约 5ms，销毁 37–50ms；`loadfile replace` 到 `FILE_LOADED` 8–97ms；
- 加载后 `video-params/gamma` 立即可用（HDR.mkv 为 `pq/bt.2020`，SDR 为 `bt.1886/bt.709`）；
- `vo=null` 下 `screenshot-raw`（`flags=video, format=bgra`）可返回原始 BGRA，
  `screenshot-raw` 命令本身 2–6ms；输出已缩到目标尺寸时无额外大图转换开销；
- HDR lavfi 链在 `vo=null` 下可直接工作并输出正确 SDR BGRA，无需插件内 C 色调映射；
- 关键约束：必须**先 `scale` 缩小到目标尺寸再做 `zscale/tonemap`**（反过来在 4K 上做
  色调映射曾达 4.6s）；中间使用 `yuv444p10le` 避免奇数高度（如 135/113）在 4:2:0 下报子采样错误；
- 隐藏实例使用 `vo=null` 时 `hwdec=auto-copy` 会选择 `d3d11va-copy`，约 1.44ms/帧，
  比软件解码（约 2.7–2.8ms/帧）快约 1.8–2 倍，且内存峰值更低；
  `hwdec=d3d11va` 零拷贝在 `vo=null` 下不可用，配真实 VO 也无额外收益；
- 内存：空闲主 mpv private 约 28MB；隐藏实例软解 4K HDR 峰值约 486MB，
  `hwdec=auto-copy` 约 279MB（主 mpv + 隐藏实例约 250MB）；销毁后进程 private 仍余约 166MB
  （D3D11/系统分配器保留）。

### 关键瓶颈实测（目标 77.5s，距关键帧 2.5s / 约 300 帧）

| 配置 | seek 完成耗时 |
|---|---|
| 软件解码，无滤镜 | 696ms |
| 软件解码，SDR 缩放链 | 780ms |
| 软件解码，HDR 完整链 | 805–828ms |
| `hwdec=auto` / `auto-safe` / `d3d11va-copy` | 436–493ms |
| `vo=gpu-next` + 零拷贝硬解 | 476–487ms |
| 相对 seek（+1s / -1s） | 601 / 519ms |

结论：首要瓶颈是精确 seek 必须从前一关键帧逐帧解码到目标（关键帧间隔与分辨率/帧率决定下限）；
滤镜链本身仅约 10–100ms；`hwdec=auto-copy` 收益最大；缓存开关、相对 seek、预取均无明显收益。

### 已排除的方案

- 隐藏 `mpv.exe` 子进程 + 辅助 Lua/IPC/临时文件（复杂、启动慢，不采用）；
- 插件内保留 C 语言 HDR 色调映射（HDR 必须由 mpv 滤镜链完成）；
- 继续内嵌 FFmpeg/libjpeg 静态库（体积大、解码较慢、需自行维护格式支持）；
- 后台生成缓存 / 磁盘缓存 / 关键帧近似预览（只做精确帧、磁盘无缓存）。

## 配置

配置文件：`portable_config/script-opts/thumbpreview.conf`（修改后需重启 mpv）。

| 选项 | 默认 | 说明 |
|---|---|---|
| `enabled` | `yes` | 开关（同时控制悬停显示与按需取帧）；运行时 `Alt+t` / `thumbpreview-toggle` |
| `thumb_size` | `2.5` | 备用解码尺寸（OSC 未提供有效请求框时使用，宽度英寸，96 DPI，高度按 16:9，默认 240×135） |

## 快捷键与脚本消息

快捷键（`portable_config/input.conf`）：

| 按键 | 作用 |
|---|---|
| `Alt+t` | 缩略图预览开关（开/关悬停显示与按需取帧） |

命令控制台脚本消息：

| 消息 | 作用 |
|---|---|
| `script-message-to thumbpreview thumbpreview-toggle [yes\|no\|toggle]` | 缩略图预览开关 |
| `script-message-to thumbpreview thumbpreview-version` | 显示插件版本 |

## 性能与限制

- 精确帧耗时主要取决于目标距离前一关键帧的帧数（需逐帧解码到目标）：
  - 本机 `.test/RGB.mkv`（4K60 HEVC，关键帧约 1–3s）：多数位置约 25–160ms；
  - 本机 `.test/HDR.mkv`（4K120 10-bit，关键帧每 5s）：
    - `hwdec=auto-copy`（本机 `d3d11va-copy`）约 1.44ms/帧：
      距关键帧 2.5s（300 帧）约 440ms，最坏 600 帧约 0.9s；
    - 无硬解时自动回落软件解码，约 2.7ms/帧（最坏约 1.6s）；
  - 0.6.0 实测：HDR 77.5s 约 460ms；108.7s（444 帧）约 0.89s；
    快速扫动 186 次请求仅解码最终位置（99ms）；切文件延迟 60–100ms；
  - 0.6.3/0.6.5 复测：HDR 10s 冷 156ms、12.5s 594ms、14.9s 1063ms、60s 47ms、
    108.7s 907ms；RGB 1.2s 冷 250ms、50s 140ms、75s 265ms、95s 31ms；
- HDR 色调映射由 mpv 的 `zscale` + `tonemap=hable` 完成（先缩到缩略图尺寸再映射），
  与 mpv 主画面的 `bt.2390` 渲染接近但非逐像素一致；
- 隐藏实例依赖当前 `mpv.exe` 导出 libmpv 客户端 API（cplugin 动态符号指针，启动时校验全部已用符号）；
- 不处理 `draw-preview.ass` 边框装饰；网络流（`://`）跳过；
- 4K 硬解时隐藏实例内存峰值约 250MB（关闭开关或退出时销毁隐藏实例释放）；
- 真实 HLG（`gamma=hlg`）样本缺少本地测试素材，仅验证了 PQ 样本与 SDR；

## 源码与构建

源码位于入库的 `.src/cplugin/thumbpreview/`，编译工具链位于不入库的 `.tmp/w64devkit/`：

- `.src/cplugin/thumbpreview/thumbpreview.c`、`Makefile`、`mpv/client.h`
- 工具链：`.tmp/w64devkit/`（w64devkit 2.12.1 / gcc 16.2.0）

```sh
# 在 mpv 根目录重建（不再需要 FFmpeg/libjpeg 静态库）
.tmp/w64devkit/bin/make.exe -C .src/cplugin/thumbpreview CC=../../../.tmp/w64devkit/bin/gcc.exe
```

构建后 DLL 输出到 `portable_config/plugins/thumbpreview.dll`，约 108 KB
（仅依赖 KERNEL32/msvcrt，不再静态链接 FFmpeg）。
该 DLL 为本地构建产物（不入库）；缺少 DLL 时 `mpv.conf` 的 `script` 会报加载错误，可注释该行。

## 许可

插件自身为纯 C，不静态链接 FFmpeg（解码与 HDR 转换使用 mpv 内置组件）。
