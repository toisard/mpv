# VapourSynth 插帧

本项目使用 VapourSynth 作为运动补偿插帧（MEMC）运行时，提供两类预设：

- **MVTools**：CPU 运动补偿，兼容性好，支持 10-bit
- **SVPFlow**：GPU/OpenCL，SDR 8-bit

VapourSynth 运行时独立放在 `vapoursynth/`，mpv 根目录不会新增任何 VS DLL。

> 安装脚本默认使用 **VapourSynth R81**（当前已验证的版本，API R4.3），MVTools/SVPFlow 均可正常工作。

## 目录结构

```text
mpv/
├─ vapoursynth/                              # VS 运行时（不提交 Git）
│  ├─ Lib/site-packages/
│  │  └─ vapoursynth/
│  │     ├─ vsscript.dll
│  │     ├─ libvapoursynth.dll
│  │     └─ plugins/
│  │        ├─ mvtools.dll
│  │        ├─ svpflow1_vs.dll               # 可选
│  │        └─ svpflow2_vs.dll               # 可选
├─ portable_config/
│  ├─ input.conf                             # 插帧快捷键
│  ├─ vs/                                    # 插帧脚本
│  │  ├─ 60fps-mvtools-lq.vpy
│  │  ├─ 60fps-mvtools-mq.vpy
│  │  ├─ 60fps-mvtools-hq.vpy
│  │  └─ 60fps-svpflow-mq.vpy
│  └─ scripts/vs-interp.lua                  # 开关、OSD、失败提示
└─ installer/
   ├─ install-vapoursynth.ps1                # VS + MVTools + SVPFlow
   └─ uninstall-vapoursynth.ps1
```

## 安装

```powershell
powershell -ExecutionPolicy Bypass -File installer\install-vapoursynth.ps1
```

需要代理时：

```powershell
powershell -ExecutionPolicy Bypass -File installer\install-vapoursynth.ps1 -Proxy http://127.0.0.1:8080
```

脚本会：

1. 下载 Python 3.14 embeddable 和 **VapourSynth R81** 便携包。
2. 解压到 `vapoursynth/`，安装 VapourSynth wheel。
3. 通过 `pip install vapoursynth-mvtools` 安装 MVTools。
4. 下载 open-svpflow 的 `svpflow1_vs.dll` / `svpflow2_vs.dll`（可用 `-SkipSvpflow` 跳过）。
5. 执行 `python -m vapoursynth register-install`，写入用户环境变量 `VSSCRIPT_PATH`。
6. 运行 Python 和 mpv 的端到端测试。
7. 如果 `input.conf` 还没有插帧快捷键，自动追加。

安装完成后**重新启动 mpv**。如果 mpv 是从已经打开的终端启动的，也要重启该终端，让新的 `VSSCRIPT_PATH` 生效。

### 可选参数

| 参数 | 说明 |
|---|---|
| `-Proxy http://127.0.0.1:8080` | 下载和 pip 使用代理 |
| `-Force` | 重装运行时 |
| `-SkipSvpflow` | 不安装 SVPFlow |
| `-SkipInputConf` | 不修改 `input.conf` |
| `-VsVersion 81` | 指定 VapourSynth 版本，默认 81 |
| `-PythonVersion 3.14.0` | 指定 Python embeddable 版本 |

## 使用

| 快捷键 | 功能 |
|---|---|
| `Alt+1` | MVTools LQ（4K / 低配） |
| `Alt+2` | MVTools MQ（默认推荐） |
| `Alt+3` | MVTools HQ（1080p 高画质） |
| `Alt+4` | SVPFlow MQ（GPU，SDR） |
| `Alt+0` | 关闭 VS 插帧 |
| `Alt+i` | 查看当前状态 |

开启插帧时，Lua 脚本会自动把 mpv 内置的 `interpolation` 设为 `no`，关闭时恢复原值，避免二次插值。

## 工作原理

1. `input.conf` 发送 `script-message-to vs_interp`（mpv 会把脚本名中的 `-` 规范成 `_`）。
2. `vs-interp.lua` 执行 `vf add @vs:vapoursynth="~~/vs/....vpy"`。
3. mpv 读取用户环境变量 `VSSCRIPT_PATH`，加载 `vapoursynth/Lib/site-packages/vapoursynth/vsscript.dll`。
4. `vsscript.dll` 启动便携 Python，并导入 `vapoursynth` 包。
5. VS 自动加载 `Lib/site-packages/vapoursynth/plugins` 下的插件。
6. `.vpy` 输出 60fps：
   - MVTools：`mv.Super` / `mv.Analyse` / `mv.BlockFPS`
   - SVPFlow：`svp1.Super` / `svp1.Analyse` / `svp2.SmoothFps`

mpv 的 `vf vapoursynth` 在每次 seek 时会销毁并重新执行 `.vpy`（见 mpv 源码
`video/filter/vf_vapoursynth.c`）。MVTools/SVPFlow 的重建耗时约 50ms，拖动进度条
没有明显卡顿；该行为对所有 VS 滤镜都存在，因此不适合在滤镜图里放重量级初始化。

`VSSCRIPT_PATH` 是 R74+ 引入的官方机制，当前 mpv 0.41 已支持。它保存的是绝对路径，移动播放器目录后重新运行安装脚本即可刷新。

## 调参

每个 `.vpy` 顶部都有 `TARGET_FPS = 60`，可以改成 48、72、120 等。修改后无需重启 mpv，重新按一次对应快捷键即可重新加载。

MVTools 预设的主要差异：

| 预设 | Super | Analyse |
|---|---|---|
| LQ | `pel=1` | `blksize=16, search=2, searchparam=1` |
| MQ | `pel=2` | `blksize=16, search=3, searchparam=2` |
| HQ | `pel=2, sharp=2` | `blksize=8, search=4, searchparam=2, overlap=4` |

SVPFlow 脚本顶部的 `GPU = 1` 表示使用 OpenCL。GPU 初始化失败时会自动回退到 `GPU = 0`（纯 CPU）。

## 已知限制

- **VFR 视频**：`container_fps` 不可靠时脚本会直接原样输出，不插帧。
- **源帧率已经接近 60fps**：脚本会直接透传，避免无效计算。
- **SVPFlow 只支持 8-bit YUV420P8**：HDR / 10-bit 片源请用 MVTools。
- **4K + MVTools**：CPU 压力较大，建议 LQ 或 SVPFlow。
- **`hwdec=auto`**：VS 滤镜需要系统内存帧，mpv 会自动下载。若出现掉帧，可把 `mpv.conf` 改成 `hwdec=auto-copy`。

## 排错

1. 确认 `VSSCRIPT_PATH`：
   ```powershell
   echo $env:VSSCRIPT_PATH
   ```
   应指向 `...\vapoursynth\Lib\site-packages\vapoursynth\vsscript.dll`。

2. 检查 VS 环境：
   ```powershell
   vapoursynth\python.exe -m vapoursynth check-env
   ```
   如果提示 Visual C++ 运行库过旧，安装：
   <https://aka.ms/vc14/vc_redist.x64.exe>

3. 检查插件：
   ```powershell
   vapoursynth\python.exe -c "import vapoursynth as vs; print(vs.__version__); print(hasattr(vs.core,'mv'), hasattr(vs.core,'svp1'))"
   ```
   应输出 `R81` 和 `True True`（未安装 SVPFlow 时第二个为 `False`）。

4. 查看 mpv 日志：
   ```powershell
   mpv.com --vf=vapoursynth="~~/vs/60fps-mvtools-mq.vpy" --msg-level=vf=debug video.mkv
   ```

5. 如果提示 `Failed to load VapourSynth VSScript library`，通常是 `VSSCRIPT_PATH` 未生效或路径错误。重启 mpv / 终端，或重新运行安装脚本。

6. 首次开启时日志可能出现 `Frame requested during init!` 和 `Returning black dummy frame with 0 duration`。这是 mpv 的 VS 桥与 MVTools FPS 滤镜的已知提示，后续输出仍按目标帧率运行；以播放统计里的帧率为准即可。

## 更新

重新运行安装脚本即可：

```powershell
powershell -ExecutionPolicy Bypass -File installer\install-vapoursynth.ps1 -Force
```

`-Force` 会重装运行时；不加 `-Force` 时会保留现有安装。

## 卸载

```powershell
powershell -ExecutionPolicy Bypass -File installer\uninstall-vapoursynth.ps1
```

同时删除插帧脚本和快捷键：

```powershell
powershell -ExecutionPolicy Bypass -File installer\uninstall-vapoursynth.ps1 -RemoveConfig
```

## 关于 RIFE / DRBA

本仓库曾包含 RIFE v4.6 与 DRBA v2 lite 的 DirectML 预设（`Alt+5` / `Alt+6`），
但在当前环境的 vsort + DirectML 组合下无法稳定工作，已撤回：

- 预设脚本、快捷键和 `installer/install-vs-mlrt.ps1` 均已移除；
- 相关文件仍可从 Git 历史 `be33d71` 找回，例如
  `git show be33d71:portable_config/vs/60fps-rife-dml.vpy`；
- `vapoursynth/` 下的 `vsort.dll`、`vsort/`（onnxruntime/DirectML）、`models/` 和
  `vsmlrt.py` 也已删除，运行时现在只保留 MVTools 与 SVPFlow；需要重试时先按上面的
  Git 历史恢复脚本和预设，再重新安装。

如果之后要重新尝试，先确认三件事：vsort 是否仍依赖 VapourSynth API3（R80+ 已移除）、
DirectML 适配器与驱动是否可用、ONNX 模型的输入输出是否与 `vsmlrt.py` 的封装一致。
当前运行时已升级到 R81；若重试时拿到的 vsort 仍是 API3 构建，需要临时装回 R79。
