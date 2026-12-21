# 系统文件对话框（C 插件 openfile）

由 `portable_config/scripts/openfile.dll` 提供，放在 mpv 的 `scripts` 目录中随 mpv 启动
自动加载（无需在 `mpv.conf` 中显式写 `script=`）。纯 C mpv cplugin，不链接 FFmpeg、不依赖 Lua、
不写磁盘缓存；仅支持较新的 Windows（使用 COM `IFileOpenDialog`）。当前版本 `1.1.1`。

对话框由 `portable_config/scripts/openfile-helper/openfile-dialog.exe` 弹出（放在 `scripts`
子目录中，避免被 mpv 当作脚本扫描；不带 UTF-8 清单的独立进程，ACP=936）。这样可以正常显示
`desktop.ini` 中以 GBK 编码的本地化文件夹名（如 `application` 下的目录），避免 mpv 的
`activeCodePage=UTF-8` 导致的中文乱码。

## 功能

| 操作 | 快捷键（`input.conf`） | 脚本消息 | 对话框 |
|---|---|---|---|
| 打开文件（可多选） | `Ctrl+o` | `script-message-to openfile openfile` | “打开文件” |
| 添加字幕 | `Alt+s` | `script-message-to openfile openfile-sub` | “添加字幕” |
| 添加音轨 | `Alt+a` | `script-message-to openfile openfile-audio` | “添加音轨” |

- “打开文件”多选时把全部文件加入播放列表并播放第一个（首个 `loadfile <路径> replace`，其余 `loadfile <路径> append`）；
- “添加字幕”执行 `sub-add <路径> auto`（支持多选，逐个添加）；
- “添加音轨”执行 `audio-add <路径> auto`（支持多选，逐个添加）；
- 对话框取消时不执行任何命令，OSD 显示“已取消”；完成时显示处理数量；
- 对话框初始目录为当前用户的 **Videos** 目录（`FOLDERID_Videos`，不记忆上次目录）；
- 过滤列表：打开文件为常见媒体扩展名，字幕为 `srt/ass/ssa/vtt/sub/idx/sup/lrc/pgs`，
  音轨为常见音频扩展名；每类均附加“所有文件”过滤项。

## 实现方式

1. 脚本线程通过 `script-message-to openfile <action>` 收到请求后，由后台线程启动同目录的
   `openfile-dialog.exe <open|sub|audio> <结果文件> <父进程PID>`；脚本线程本身不阻塞，
   继续处理 mpv 事件；
2. helper 是普通 Win32 进程（无 UTF-8 清单，ACP=936），在 STA 线程上用
   `IFileOpenDialog` 弹出系统文件对话框（`FOS_ALLOWMULTISELECT` 用于打开文件）；
   helper 监视父进程，父进程退出时自动结束；
3. 选中的路径以 UTF-16LE（无 BOM）写入临时结果文件（首行数量，其后每行一个路径）；
   helper 退出后后台线程读取结果，经队列交给脚本线程执行 `mpv_command`（路径转 UTF-8），
   并删除临时文件；
4. 对话框已打开时再次触发会提示“对话框已打开”；结果文件格式异常会在日志中记录；
5. 日志写入 `portable_config/logs/openfile.log`。

## 快捷键

已在 `portable_config/input.conf` 中配置：

```conf
# ============ 文件对话框 ============
Ctrl+o script-message-to openfile openfile # 打开文件（系统对话框，可多选）
Alt+s script-message-to openfile openfile-sub # 添加字幕
Alt+a script-message-to openfile openfile-audio # 添加音轨
```

如需改键，修改 `input.conf` 中对应行即可；也可在命令控制台用
`script-message-to openfile openfile|openfile-sub|openfile-audio` 手动触发。

## 源码与构建

源码位于入库的 `.src/cplugin/openfile/`，编译工具链位于不入库的 `.tmp/w64devkit/`：

- `.src/cplugin/openfile/openfile.c`（插件）、`openfile-dialog.c`（对话框 helper）、
  `dialog.c`/`dialog.h`（对话框核心与共享定义）、`Makefile`、`mpv/client.h`
- 工具链：`.tmp/w64devkit/`（w64devkit 2.12.1 / gcc 16.2.0）

```sh
# 在 mpv 根目录重建（同时生成 openfile.dll 与 openfile-dialog.exe）
.tmp/w64devkit/bin/make.exe -C .src/cplugin/openfile CC=../../../.tmp/w64devkit/bin/gcc.exe
```

构建产物输出到 `portable_config/scripts/`：`openfile.dll`（约 110 KB，链接
`ole32/uuid/shlwapi/user32`）与 `openfile-helper/openfile-dialog.exe`（约 580 KB）。
`openfile.dll` 随仓库提交；`openfile-dialog.exe` 为本地构建产物（不入库）。
缺少 `openfile.dll` 时 mpv 不会加载该插件；缺少 `openfile-dialog.exe`
时对话框无法弹出，OSD 会提示“无法启动文件对话框”。

## 许可

插件自身为纯 C，不静态链接 FFmpeg。
