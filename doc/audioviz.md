# 音频垂直条可视化（C 插件 audioviz）

由 `portable_config/plugins/audioviz.dll` 提供，在 `portable_config/mpv.conf` 中通过
`script="~~/plugins/audioviz.dll"` 加载。纯 C mpv cplugin，不链接 FFmpeg、不调用外部
`ffmpeg.exe`、不写磁盘缓存；仅对**纯音频文件**生效（视频文件或带视频轨道的文件不显示）。
当前版本 `1.0.2`。

## 工作方式

1. **主播放器检测**
   - 监听 `file-loaded`，仅当本地路径、`aid` 有效且没有真实视频轨时认定为纯音频会话；
     带嵌入式专辑封面的音频（视频轨 `albumart/image=true`）仍按纯音频处理；
   - 会话期间临时将 `force-window` 设为 `yes`（纯音频需要窗口才能绘制 overlay），
     切到非纯音频/文件结束/退出时恢复原值；
   - 监听 `pause`、`seeking`、`speed`、`audio-pts`（回退 `time-pos`）用于同步。
2. **隐藏 libmpv 实例取 PCM**
   - 通过 cplugin 动态符号指针在主进程内创建隐藏 libmpv 实例；
   - 选项：`config=no`、`load-scripts=no`、`idle=yes`、`vo=null`、`vid=no`、`ao=pcm`、
     `ao-pcm-waveheader=no`、`audio-format=s16`、`audio-samplerate=48000`、
     `audio-channels=stereo`、`pause=yes`、`cache=no`、`osc=no` 等；
   - `ao=pcm` 写入 Windows 命名管道 `\\.\pipe\audioviz_<pid>_<id>`；
     由于 `ao=pcm` 是 untimed 输出，使用极小的 `lavfi-complex`
     （`[aid1]asplit[a1][ao];[a1]showwaves=s=16x16:mode=cline:rate=60[vo]`）
     让隐藏实例按实时速率推进音频；
   - 独立读取线程用 overlapped I/O 从命名管道读取 PCM（`s16` 立体声，48kHz）。
3. **同步与时间对齐**
   - 暂停时隐藏实例暂停并停止刷新，overlay 保持最后一帧（冻结画面）；
   - 恢复/seek/切文件时让隐藏实例暂停并 `seek absolute+exact` 到主播放器位置，
     确认完成后清空 PCM 环并重新对齐基准；
   - `speed` 变化通过映射（`PCM 帧 = f(媒体时间, speed)`）保持时间对应，并同步隐藏实例速度；
   - `loop-file` 等导致主播放器位置向后跳变时，销毁并重建隐藏实例；
   - 环形缓冲 2 秒（96000 帧）；渲染时按隐藏实例 `time-pos` 定位 PCM 中的当前播放位置，
     避免 `ao=pcm` 启动/恢复时约 1.36 秒的预写突发导致画面提前。
4. **FFT 与绘制**
   - 1024 点 Hann 窗 FFT（纯 C radix-2，无外部库）；取最近 1024 帧；
   - 对数频段 40Hz–16kHz，按颜色配置横向渐变，带攻击/衰减平滑；
   - 生成 960×160 BGRA 画布（背景 alpha=0 透明，柱条 alpha=230 并按预乘 alpha 写入）；
   - 主线程通过 `overlay-add`（ID 62，`&内存地址` 模式）显示，按 `osd-width/height`
     计算显示区域：高度 = 窗口高度 `height%`，宽度按 6:1 推算并限制最宽 92%，底部居中；
   - 支持窗口缩放、全屏切换（每帧按最新 OSD 尺寸计算）。
5. 不创建缓存目录/磁盘文件；关闭开关销毁隐藏实例与命名管道，重新开启按需重建。

## 配置

配置文件：`portable_config/script-opts/audioviz.conf`（修改后需重启 mpv）。

| 选项 | 默认 | 说明 |
|---|---|---|
| `enabled` | `yes` | 总开关（仅纯音频文件）；运行时 `Alt+v` / `audioviz-toggle` |
| `bars` | `32` | 垂直条数量（8–96） |
| `height` | `20` | 柱状区域高度占窗口高度百分比（5–60）；宽度按画布 6:1 推算，最宽 92% |
| `fps` | `30` | 刷新帧率（15–60） |
| `colors` | 13 色色标（见下） | 柱条横向渐变色，逗号分隔 RRGGBB（可带 `#`），最多 16 个色标；默认蓝 → 紫 → 品红 → 红橙 → 黄 → 黄绿 |

默认色标：
`#4F6CFF,#5F54FF,#7D47FF,#9B3BFF,#C72FFF,#EE33E6,#FF3F99,#FF4F66,#FF6B4A,#FF993D,#FFCB42,#FFE94A,#B8FF4D`

旧配置项 `color_start` / `color_end` 仍兼容（未配置 `colors` 时生效）。

## 快捷键与脚本消息

快捷键（`portable_config/input.conf`）：

| 按键 | 作用 |
|---|---|
| `Alt+v` | 音频可视化开关（仅纯音频文件） |

命令控制台脚本消息：

| 消息 | 作用 |
|---|---|
| `script-message-to audioviz audioviz-toggle [yes\|no\|toggle]` | 音频可视化开关 |
| `script-message-to audioviz audioviz-version` | 显示插件版本 |

## 性能与限制

- 实测（`.test/music.wav` 8 秒 48kHz 立体声，`vo=null`）：
  - 隐藏实例创建约 4ms，加载约 10–30ms，销毁约 6–22ms；
  - `overlay-add` 平均约 0.16–0.21ms，最大约 0.4ms；30fps 下约 26–28 帧/秒；
  - 进程私有内存约 58–63MB（主 mpv + 隐藏实例 + 缓冲），CPU 约 0.06s/秒；
  - 多次开关（5 轮）内存与句柄数稳定；
- 仅纯音频文件生效：
  - 视频文件（即使有音轨）不显示；
  - 带嵌入式专辑封面的音频（`albumart/image=true`）视为纯音频，正常显示垂直条；
  - 网络流（`://`）跳过；
- 暂停冻结最后一帧；恢复时重新 seek 对齐；
- 依赖当前 `mpv.exe` 导出 libmpv 客户端 API（启动时校验已用动态符号）；
- 纯音频 `force-window` 窗口下 mpv 的 `screenshot-to-file window` 可能报
  `No frames available`（mpv 对无视频帧窗口的限制，不影响实际叠加显示）；
- 真实 HLG/其他音频编码未单独做专门测试（PCM 取自 mpv 解码输出，格式统一为 s16/48k/stereo）。

## 源码与构建

源码位于入库的 `.src/cplugin/audioviz/`，编译工具链位于不入库的 `.tmp/w64devkit/`：

- `.src/cplugin/audioviz/audioviz.c`、`Makefile`、`mpv/client.h`
- 工具链：`.tmp/w64devkit/`（w64devkit 2.12.1 / gcc 16.2.0）

```sh
# 在 mpv 根目录重建
.tmp/w64devkit/bin/make.exe -C .src/cplugin/audioviz CC=../../../.tmp/w64devkit/bin/gcc.exe
```

构建后 DLL 输出到 `portable_config/plugins/audioviz.dll`（约 140 KB，仅依赖 KERNEL32/msvcrt）。
该 DLL 为本地构建产物（不入库）；缺少 DLL 时 `mpv.conf` 的 `script` 会报加载错误，可注释该行。

## 许可

插件自身为纯 C，不静态链接 FFmpeg（音频解码与重采样使用 mpv 内置组件）。
