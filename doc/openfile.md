# 系统文件对话框（C 插件 openfile）

由 `portable_config/plugins/openfile.dll` 提供，在 `portable_config/mpv.conf` 中通过
`script="~~/plugins/openfile.dll"` 加载。纯 C mpv cplugin，不链接 FFmpeg、不依赖 Lua、
不调用外部程序、不写磁盘缓存；仅支持较新的 Windows（使用 COM `IFileOpenDialog`）。
当前版本 `1.0.0`。

## 功能

| 操作 | 快捷键（`input.conf`） | 脚本消息 | 对话框 |
|---|---|---|---|
| 打开文件（可多选） | `Ctrl+o` | `script-message-to openfile openfile` | “打开文件” |
| 添加字幕 | `Alt+s` | `script-message-to openfile openfile-sub` | “添加字幕” |
| 添加音轨 | `Alt+a` | `script-message-to openfile openfile-audio` | “添加音轨” |

- “打开文件”多选后依次执行 `loadfile <路径> replace`（每个文件替换播放；文件数为 1 时即打开该文件）；
- “添加字幕”执行 `sub-add <路径> auto`（支持多选，逐个添加）；
- “添加音轨”执行 `audio-add <路径> auto`（支持多选，逐个添加）；
- 对话框取消时不执行任何命令，OSD 显示“已取消”；完成时显示处理数量；
- 对话框初始目录为当前用户的 **Videos** 目录（`FOLDERID_Videos`，不记忆上次目录）；
- 过滤列表：打开文件为常见媒体扩展名，字幕为 `srt/ass/ssa/vtt/sub/idx/sup/lrc/pgs`，
  音轨为常见音频扩展名；每类均附加“所有文件”过滤项。

## 实现方式

1. 插件在独立线程上创建 STA（`CoInitializeEx(APARTMENTTHREADED)`），使用
   `IFileOpenDialog` 弹出系统文件对话框；
2. 脚本线程通过 `script-message-to openfile <action>` 收到请求后，唤醒 UI 线程弹出对话框；
   对话框结果经共享队列返回脚本线程，由脚本线程执行 `mpv_command`，
   不阻塞 mpv 事件循环；
3. 路径从 UTF-16 转 UTF-8 后传给 mpv 命令；日志写入 `portable_config/logs/openfile.log`。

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

- `.src/cplugin/openfile/openfile.c`、`Makefile`、`mpv/client.h`
- 工具链：`.tmp/w64devkit/`（w64devkit 2.12.1 / gcc 16.2.0）

```sh
# 在 mpv 根目录重建
.tmp/w64devkit/bin/make.exe -C .src/cplugin/openfile CC=../../../.tmp/w64devkit/bin/gcc.exe
```

构建后 DLL 输出到 `portable_config/plugins/openfile.dll`（约 575 KB，链接
`ole32/uuid/shlwapi/user32`）。该 DLL 为本地构建产物（不入库）；
缺少 DLL 时 `mpv.conf` 的 `script` 会报加载错误，可注释该行。

## 许可

插件自身为纯 C，不静态链接 FFmpeg。
