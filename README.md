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

## 许可

配置与脚本为个人使用整理，第三方着色器、算法与脚本版权归各自作者所有，
详见各文件头部注释（着色器说明文档中已标注上游来源）。
