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
├─ doc/                             # 文档（VapourSynth、mpv 手册中文版等）
└─ .backup/                         # 旧配置备份（不入库）
```

## 版本控制范围

`.gitignore` 采用「全部忽略 + 白名单」策略，只有以下内容入库：

| 类别 | 路径 |
|---|---|
| 主配置 | `portable_config/{mpv,input,obs,watch,screenshot,fonts}.conf` |
| 脚本 | `portable_config/scripts/*.lua` |
| 着色器文档 | `portable_config/shaders/README.md`、`portable_config/shaders/*/README.md` |
| 文档 | `README.md`、`doc/vapoursynth.md`、`doc/thumbpreview.md`、`doc/mpv-manual-zh.md`、`doc/mpv-manual-stable.md`、`doc/mpv-manual/**` |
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
| `←` `→` / `Ctrl+←` `Ctrl+→` / `Shift+←` `Shift+→` | 后退 / 前进 5 秒、1 秒、10 秒 |
| `↑` `↓` | 音量 ±5（`Shift` ±10，`Ctrl` ±1） |
| `f` / 双击左键 / `t` | 全屏 / 窗口置顶 |
| `s` | 截图 |
| `,` `.` | 逐帧后退 / 前进 |
| `[` `]` / `\` | 速度 -/+0.1 / 恢复 1× |
| `i` / `Ctrl+i` | 临时 / 常驻显示统计信息 |
| `l` | A-B 循环 |
| `` ` `` | 命令控制台 |
| `m` / 右键 | 显示菜单 |
| `Ctrl+t / d / f / p / s` | 复制 时间 / 时长 / 文件名 / 完整路径 / 当前字幕到剪贴板 |
| `1` `2` `3` `0` | 切换着色器预设、清除着色器 |
| `Alt+1` ~ `Alt+5` | 开启 VapourSynth 插帧（MVTools LQ/MQ/HQ、SVPFlow MQ、RIFE） |
| `Alt+0` / `Alt+i` | 关闭插帧 / 查询插帧状态 |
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

### 进度条缩略图预览（已移除）

原 `thumbpreview` 方案（JPEG sprite 页缓存 + 进程内 `thumbdec.dll` 解码）已于 2026-12-19
手动移除：`portable_config/scripts/thumbpreview.lua`、`portable_config/script-opts/thumbpreview.conf`、
`portable_config/plugins/thumbdec.dll` 与 `crates/thumbdec/` 均不在当前仓库中。
完整的设计文档、配置说明与历史实测数据归档在 [`doc/thumbpreview.md`](doc/thumbpreview.md)。

> 注意：`portable_config/input.conf` 中仍保留 `Alt+t/y/g/r/h` 的 thumbpreview 绑定，待确认是否清理。

### Lua 脚本

| 脚本 | 作用 |
|---|---|
| `vs-interp.lua` | VapourSynth 插帧预设切换与状态查询 |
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
- RIFE 补帧（`Alt+5`）：不支持 HDR（PQ / HLG / BT.2020 会被拒绝），模型路径不能含中文
  （ncnn 用 ANSI `fopen`）；4K 源不建议开。详见 [`doc/vapoursynth.md`](doc/vapoursynth.md)。

## 开发进度

> 临时记录，用于跨会话 / 上下文压缩后恢复进度。事项完成后可精简本节。
> 最后更新：2026-12-19

### 当前状态

- **缩略图预览（thumbpreview）已暂时手动移除**：工作区已删除
  `portable_config/scripts/thumbpreview.lua`、`portable_config/script-opts/thumbpreview.conf`、
  `portable_config/plugins/thumbdec.dll` 与 `crates/thumbdec/`；
  设计文档与历史数据归档在 [`doc/thumbpreview.md`](doc/thumbpreview.md)；
  `input.conf` 中的快捷键绑定尚未清理；`.gitignore` 白名单已清理。
- **RIFE v4.6（Vulkan / ncnn）补帧**（`Alt+5`，默认关闭）：
  - `vs-interp.lua` 含 `rife` 预设 + 依赖检查 + HDR 拒绝，`input.conf` 已加 `Alt+5`；
  - vpy 为 `vs/60fps-rife-2x.vpy`（2×：24→48 / 25→50 / 30→60），插件与模型放
    `vs/plugins/`、`vs/models/rife-v4.6/`（均不入库）；
  - 实测 RX 9070 XT：1080p 单次推理 29–34ms，mpv 内 30 输出帧约 0.6s（≈20ms/源帧），
    720p ≈14ms、1440p ≈57–74ms；`gpu_id` 默认 0（独显），自动模式可能选到核显（慢 4 倍）；
  - SDR 正常启用、HLG 被拒绝、运行文件缺失时拒绝并提示三条路径已验证；
  - 模型路径含中文会 `RIFE: failed to load model`（ncnn ANSI `fopen`），当前路径为 ASCII；
    TensorRT（`nvidia_hq`）后端未接入（需要 RTX 40/50）。
- **mpv 手册中文翻译**已入库：`doc/mpv-manual-zh.md`、`doc/mpv-manual/`（属性与命令参考等章节）。
- `vs-interp.lua`、`info.lua`、`ipc.lua`、`test.lua` 保持现状。
- `main` 与 `origin/main` 已同步。

### 近期相关提交

| 提交 | 内容 |
|---|---|
| `5c2ba84` | Translate property and command reference entries |
| `e8828dc` | Translate remaining mpv manual sections |
| `bc28763` | Document HDR tone mapping and preview toggles（thumbpreview，已归档） |
| `a4c789b` | Add Chinese translation of the mpv manual |
| `0c13127` | Add preview toggles, HDR tone mapping, and priority（thumbpreview，已归档） |
| `0b4f209` | Add RIFE v4.6 Vulkan interpolation preset |
| `87882df` | Route decoder logs through the debug option（thumbpreview，已归档） |

## 许可

配置与脚本为个人使用整理，第三方着色器、算法与脚本版权归各自作者所有，
详见各文件头部注释（着色器说明文档中已标注上游来源）。
