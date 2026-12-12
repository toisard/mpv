# mpv 手册（stable）中文翻译

> **原文**：<https://mpv.io/manual/stable/>（抓取于 2026-12-12）
> **英文离线版**：`doc/mpv-manual-stable.md`（约 24.9k 行 / 122k 英文单词，可直接 grep）
> **翻译说明**：个人维护的中文译本，仅供本地查阅；**选项名、命令名、属性名一律保留原文**，
> 以免与 `mpv --list-options` / 脚本里的写法不一致。术语首次出现时括注英文。
> 版权归 mpv 项目与原文作者所有，译文仅供参考。
>
> **进度**：`doc/mpv-manual/index.html` 为完整离线中文版，正文与逐条参考条目（选项、属性、输入命令、
> 脚本 API）均已汉化；只保留选项 / 命令 / 属性 / 函数等标识符、代码与命令行示例、URL 以及部分纯配置值
> 为英文，便于与 `mpv --list-options` 等输出逐字对照。本 Markdown 文件保留早期按章翻译的草稿，未与 HTML 版同步。

## 目录（中文）

| 原文标题 | 中文 | 状态 |
|---|---|---|
| SYNOPSIS | 用法概要 | ✅ |
| DESCRIPTION | 描述 | ✅ |
| INTERACTIVE CONTROL | 交互控制 | ✅（说明段） |
| 　Keyboard Control | 　键盘控制 | ✅ |
| 　Mouse Control | 　鼠标控制 | ✅ |
| USAGE | 使用 | ✅（部分） |
| 　Legacy option syntax | 　旧式选项语法 | ✅ |
| 　Escaping spaces and other special characters | 　转义空格与特殊字符 | ✅ |
| 　Paths | 　路径 | ✅ |
| 　Per-File Options | 　按文件选项 | ✅ |
| 　List Options | 　列表选项 | ✅ |
| CONFIGURATION FILES | 配置文件 | ✅ |
| Using mpv from other programs or scripts | 从其它程序或脚本调用 mpv | ✅ |
| TAKING SCREENSHOTS | 截图 | ✅ |
| TERMINAL STATUS LINE | 终端状态行 | ✅ |
| LOW LATENCY PLAYBACK | 低延迟播放 | ✅ |
| RESUMING PLAYBACK | 续播 | ✅ |
| PROTOCOLS | 协议 | ✅ |
| PSEUDO GUI MODE | 伪 GUI 模式 | ✅ |
| OPTIONS | 选项（参考表） | ✅ |
| AUDIO OUTPUT DRIVERS | 音频输出驱动 | ✅ |
| VIDEO OUTPUT DRIVERS | 视频输出驱动 | ✅ |
| AUDIO FILTERS | 音频滤镜 | ✅ |
| VIDEO FILTERS | 视频滤镜 | ✅ |
| ENCODING | 编码（encode 模式） | ✅ |
| COMMAND INTERFACE | 命令接口 | ✅ |
| ON SCREEN CONTROLLER | 屏幕控制器（OSC） | ✅ |
| STATS / CONSOLE / SELECT / CONTEXT MENU / POSITIONING | 统计 / 控制台 / 选择 / 右键菜单 / 窗口定位 | ✅ |
| LUA SCRIPTING / JAVASCRIPT / JSON IPC | Lua / JS / IPC | ✅ |
| CHANGELOG / LIBMPV | 更新日志 / 嵌入 libmpv | ✅ |

---

# SYNOPSIS　用法概要

```text
mpv [options] [file|URL|PLAYLIST|-]

mpv [options] files
```

# DESCRIPTION　描述

mpv 是一个基于 MPlayer 与 mplayer2 的媒体播放器。它支持大量视频文件格式、
音视频编解码器以及各种字幕类型。除磁盘文件外，还可以通过特殊的 URL 类型
从多种来源读取输入。具体支持哪些音视频输出方式取决于所在平台。

想快速上手的用法示例，见本手册末尾。

# INTERACTIVE CONTROL　交互控制

mpv 有一套完全可配置、以命令驱动的控制层，可以用键盘、鼠标或遥控器控制
（**不支持 LIRC**：请把遥控器配置成普通输入设备）。

可通过 `--input-` 系列选项自定义这些行为。

下面列出的绑定**并不完整**。默认绑定的完整列表见 mpv 源码里的
`etc/input.conf`；用户自己的 `input.conf` 与 Lua 脚本都可以追加按键绑定。

按键配置的细节见「COMMAND INTERFACE」与「Key names」两节。

想看某个键实际绑定到什么，用 `--input-test`；`stats` 内置脚本也能列出
按键绑定（并可打印到终端）——默认按 `?` 切换这份列表的显示。

> 默认按键表（Keyboard/Mouse Control）尚未逐行翻译；需要时请对照英文版，
> 或用 `stats` 脚本按 `?` 查看。

# USAGE　使用

以 `-` 开头的命令行参数会被当作选项，其余参数一律当作文件名或 URL。
除了**旗标选项**（flag，以及包含 `yes` 取值的枚举选项）之外，所有选项都需要
以 `--option=value` 的形式给出参数。

一个例外是单独一个 `-`（后面什么都不跟）：它表示从标准输入读取媒体数据。
另外，单独一个 `--` 会让播放器把其后的所有参数都当作文件名，即使它们以 `-`
开头。（想播放名为 `-` 的文件，请写 `./-`。）

每个旗标选项都有一个 `no-` 形式，例如 `--fs` 的反面是 `--no-fs`。
`--fs=yes` 等同于 `--fs`，`--fs=no` 等同于 `--no-fs`。

如果某个选项标注了「(XXX only)」，说明它只在配合 XXX 选项使用、或构建时
启用了 XXX 的情况下才有效。

## Legacy option syntax　旧式选项语法

`--option=value` 的写法并不是强制要求，旧式的 `-option value` 和
`-option=value` 也能用。这主要是为了兼容 MPlayer，**应当尽量避免使用**：
它们的语义未来随时可能变化。

举例：旧式写法会把选项后面的参数当作文件名。`mpv -fs no` 会尝试播放一个
名叫 `no` 的文件，因为 `--fs` 是无需参数的旗标选项。如果某个选项的语义变成
「参数可选」，这种写法就会失效。

对以 `--` 开头的选项，mpv 要求用 `=` 传值。例如 `mpv --log-file f.txt`
会失败：`--log-file` 需要一个值，而 `f.txt` 会被当成要播放的普通文件
（就像 `mpv f.txt` 那样）。

未来的计划是：`-option value` 这种写法将不再支持，单 `-` 选项的行为与 `--` 一致。

> 空格/特殊字符转义、路径、按文件选项、列表选项（USAGE 的其余小节）已直接译入
> `doc/mpv-manual/index.html`，本文件不再重复。

# CONFIGURATION FILES　配置文件

## Location and Syntax　位置与语法

所有选项都可以写进配置文件，每次启动 mpv 时读取。系统级配置文件 `mpv.conf`
位于系统配置目录（如 `/etc/mpv` 或 `/usr/local/etc/mpv`），用户级的是
`~/.config/mpv/mpv.conf`。平台差异（尤其 Windows 路径）见「FILES」一节。

优先级：用户级选项覆盖系统级；命令行选项覆盖前两者。
配置文件的语法是 `option=value`；`#` 之后的内容视为注释。
无需取值的选项写 `yes` 启用、写 `no` 关闭；省略取值时默认等同于 `yes`。
连子选项（suboption）也可以这样写。

示例配置：

```ini
# 不允许新窗口大于屏幕。
autofit-larger=100%x100%
# 可用时启用硬解（=yes 可省略）。
hwdec
# 空格不必转义。
osd-playing-msg=File: ${filename}
```

## Escaping special characters　转义特殊字符

做法与命令行选项相同。配置项的值可以用 `"`、`'`，或前文提到的定长语法
`%n%` 括起来——效果等同于把引号内的内容原样作为命令行选项传入。
这一层**不解析** C 风格转义（个别选项会自行处理，属历史遗留，将来可能改动）。
这里不经过 shell，所以只有以下情况需要引号：值里含有 `#`；值以 `"`、`'` 或 `%`
开头；值首尾有空白。

## Putting Command Line Options into the Configuration File　把命令行选项写进配置文件

几乎所有命令行选项都能写进配置文件，对照关系：

| 命令行 | 配置文件写法 |
|---|---|
| `--flag` | `flag` |
| `-opt val` | `opt=val` |
| `--opt=val` | `opt=val` |
| `-opt "has spaces"` | `opt=has spaces` |

## File-specific Configuration Files　按文件配置

可以为单个文件写专用配置：比如给 `video.avi` 建一个 `video.avi.conf`，
放进 `~/.config/mpv/`；也可以放在被测文件所在目录。**两种方式都要求打开
`--use-filedir-conf`**（命令行或全局配置里均可）。

若同目录下找到了文件专用配置，则不再从 `~/.config/mpv` 加载同名的文件配置。
此外 `--use-filedir-conf` 还会启用「目录级配置」：mpv 先尝试读取被测文件
同目录的 `mpv.conf`，再读取文件专用配置。

以这种方式加载的选项被标记为 **file-local**，当前文件停止播放时会被重置。

## Profiles　配置档（profile）

为了管理不同场景的配置，可以在配置文件里定义 profile。profile 以方括号里的
名字开始，例如 `[my-profile]`，其后所有选项都属于该 profile。
可用 `profile-desc` 写一句说明（`--profile=help` 会显示它）。
要结束一个 profile，另起一个，或用 `default` 回到普通选项。

- `--profile=help` 列出所有 profile；`--show-profile=<名字>` 查看其内容
- 启动时用 `--profile=<名字>` 应用；运行时用 `apply-profile <名字>` 命令

示例：

```ini
# 普通顶层选项
fullscreen=yes

# 可用 --profile=big-cache 启用的 profile
[big-cache]
cache=yes
demuxer-max-bytes=512MiB
demuxer-readahead-secs=20

[network]
profile-desc="profile for content over network"
force-window=immediate
# 也可以包含其它 profile
profile=big-cache

[reduce-judder]
video-sync=display-resample
interpolation=yes

# 再次定义同名 profile 会「扩展」它
[network]
demuxer-max-back-bytes=512MiB
# 引用内置 profile
profile=low-latency
```

## Runtime profiles　运行时配置档

可以用 `apply-profile` 在运行时应用 profile。这个操作是「破坏性」的
（profile 里每一项都直接设为选项值、覆盖原值），所以不能简单地「启用/关闭」。

部分补救办法：让 profile 在覆盖前先备份旧值，之后用
`apply-profile <名字> restore` 还原。这由 `profile-restore` 选项控制：

**default** — 什么都不做，无法还原（默认）。

**copy** — 应用 profile 时，先把所有涉及选项的旧值备份，再设为 profile 值；
执行 restore 时把选项恢复为备份值。每个 profile 有各自的备份列表；
如果备份已存在（例如连续两次 `apply-profile`），不会覆盖它；restore 会删除备份。

> 注意：restore 不是「撤销操作」，只是把选项值拷回旧值。例如 `vf-add` 是向
> `vf` 列表追加一项；restore 会把整个 `vf` 列表拷回去，**不会**执行 `vf-remove`。
>
> 如果 profile 递归引用了其它 profile，被引用 profile 的选项视作本 profile 的
> 一部分一起备份；但不会单独恢复被引用的 profile。

**copy-equal** — 与 `copy` 类似，但只恢复「当前值仍等于 profile 设定值」的选项，
避免把用户交互改过的选项也重置。

示例：

```ini
[something]
profile-restore=copy-equal
vf-add=rotate=PI/2     # 旋转 90 度
```

```text
set vf vflip
apply-profile something
vf add hflip
apply-profile something
# 此时 vf == vflip,rotate=PI/2,hflip,rotate=PI/2
apply-profile something restore
# 此时 vf == vflip
```

## Conditional auto profiles　条件自动配置档

带 `profile-cond` 的 profile 会在条件匹配时**自动应用**（除非禁用了 auto profile）。
该选项的值是一个 Lua 表达式：结果为真则应用；出错或为假则不应用。
这段 Lua 代码**不在沙箱中**运行。

条件里用到的标识符会被解释为属性：如 `pause` 取当前暂停状态。
名称里的 `_` 会先替换为 `-`，所以 `playback_time` 对应属性 `playback-time`。
（不能直接写 `playback-time`，那会被当成减法。）

更稳妥的写法是 `p.property_name` 或 `get("property-name", 默认值)`：
「标识符→属性」的魔法在将来引入同名 Lua 标识符时会失效。

属性不存在时返回 `nil`，可能在表达式中引发错误——这类错误只记在 verbose 日志里，
并按「假」处理。

任一被引用的属性变化都会重新求值；只有从「假/出错」变成「真」时才应用 profile。
机制本身会尝试「反应用」，但需要给 profile 设置 `profile-restore`；
另一种做法是另写一个条件相反的 profile 来撤销。

可以使用递归 profile，但**不建议**在条件 profile 里引用其它条件 profile，
容易出现难以理解的行为。

示例：

```ini
# 让 HD 视频变「好看」
[something]
profile-desc=HD video sucks
profile-cond=width >= 1280
hue=-50
```

```ini
# 只让路径含 youtube / youtu.be 的视频变亮
[youtube]
profile-cond=path:find('youtu%.?be')
gamma=20
```

```ini
# 进入全屏时旋转画面，退出时还原
[something]
profile-desc=Mess up video when entering fullscreen
profile-cond=fullscreen
profile-restore=copy
vf-add=rotate=PI/2
```

> **警告**：属性每变化一次就重新求值。若条件里用 `p.playback_time`，
> 相当于每帧求值一次，可能很慢。

该特性由内部 Lua 脚本实现，条件脚本的环境包含：

- **隐式环境表**：访问未在 `_G` 中定义的标识符时读取同名 mpv 属性（`_`→`-`），
  值等于 `mp.get_property_native(name)`；内部用属性缓存（只更新「可观察」属性，
  不可观察的属性会一直停在初始值）。`_` 本身存在于属性名时请用 `get()`。
- **`p`**：只访问属性的魔法表（不像环境表那样优先取 `_G` 变量）。
- **`get(name [, def])`**：读取属性，`nil` 时返回 `def`。与 `mp.get_property_native`
  的区别是它走属性缓存、启用变更检测（动态 auto profile 依赖这一点），
  且不返回错误值。上述魔法表都以它为后端；它不做 `_` 替换。
- 另外提供与普通 mpv Lua 脚本相同的环境（如 `math`）。

> **警告**：此特性可能随时改动，mpv 升级后你可能需要调整 profile。

## Legacy auto profiles　旧式自动配置档

部分 profile 会通过旧机制自动加载，例如：

```ini
[extension.mkv]
profile-desc="profile for .mkv files"
vf=vflip
```

profile 名为 `类型.名称`：类型可以是 `protocol`（当前输入/输出协议，见
`--list-protocols`）或 `extension`（当前文件**路径的扩展名**，不是文件格式）。

此机制能力有限，已被软弃用，建议改用条件自动 profile。

# Using mpv from other programs or scripts　从其它程序或脚本调用 mpv

三种方式：

- **作为普通进程调用**。此时**不要解析终端输出**——它是给人看的，随时可能变；
  终端行为本身也可能变，不保证兼容。你的代码应在 `--terminal=no` 下也能工作。
  不要用往 stdin 发终端控制码的方式模拟输入；需要交互控制请用
  `--input-ipc-server` / `--input-ipc-client`，它提供基于 Unix domain socket
  （Windows 为命名管道）的 JSON IPC。视场景可加 `--no-config` 或 `--config-dir`，
  避免和日常 CLI 播放的用户配置冲突。IPC 协议本身**不保证安全**，也不以安全为目标。
- **使用 libmpv**：把 mpv 作为另一个程序的播放后端时推荐。C API 与 CLI/脚本 API
  非常接近；虽然默认值不同，但可以配置得与 CLI 播放器一致（只是没有命令行解析）。
  见「EMBEDDING INTO OTHER PROGRAMS (LIBMPV)」。
- **作为用户脚本**（Lua / JavaScript / C 插件）：想「增强」CLI 播放器时推荐，
  脚本可访问完整的 client API，这是第三方扩展的标准做法。

三种方式都基于 client API，也就是核心提供的：OPTIONS、输入命令、属性、
事件（见 C API）、钩子。

# TAKING SCREENSHOTS　截图

用 `screenshot` 命令截图，默认绑定 `s` 键。文件以 `mpv-shotNNNN.jpg` 存到
工作目录，取第一个可用编号，**不会覆盖**已有文件。伪 GUI 模式下会存到别处，
见「PSEUDO GUI MODE」。

截图通常包含视频滤镜链**末端、未缩放**的画面与字幕。
默认 `S` 截图不含字幕，`s` 含字幕。

与 MPlayer 不同，**不需要** `screenshot` 视频滤镜——mpv 从未需要过它，且该滤镜已被移除。

# TERMINAL STATUS LINE　终端状态行

播放期间 mpv 在终端显示状态，例如：

```text
AV: 00:03:12 / 00:24:25 (13%) A-V: -0.000
```

可用 `--term-status-msg` 覆盖。状态行里可能出现的项（附可手动取值的属性）：

- `AV:` / `V:`（仅视频）/ `A:`（仅音频）
- 当前时间，`HH:MM:SS`（`playback-time`）
- 文件总时长，未知时省略（`duration`）
- 播放速度，如 `x2.0`；仅在非正常速度时显示。这是**用户请求**的速度，
  不是实际速度（一般应相同，除非播放跟不上）（`speed`）
- 播放百分比，如 `(13%)`（`percent-pos`）；正常由位置/时长计算，
  不可得时可能退回按字节位置等估算
- 音画同步，如 `A-V:  0.000`：音视频时间差，正常应接近 0；
  持续增大可能说明有问题（`avsync`）
- 累计同步变化，如 `ct: -0.417`：正常不可见；出现通常说明音频「缺失」
  或可丢帧不足（`total-avsync-change`）
- 编码状态 `{...}`：仅在编码模式出现
- 显示同步状态 `DS: 2.500/13`（`display-sync-active` 为真时）：
  前者是每帧平均 vsync 数（如 60Hz 屏播 24Hz 视频约 2.5），
  比例除不尽或帧时机不准时会抖动（`vsync-ratio`）；后者是估算的
  「超时 vsync」次数（`vo-delayed-frame-count`，启发式，无法确定）
- 丢帧 `Dropped: 4`，非 0 才显示；帧率高于屏幕或渲染太慢时会增长，
  「卡顿」或未能按时显示也会计数（`frame-drop-count`）。
  若启用了 `--framedrop` 的解码器丢帧，会追加为 `Dropped: 4/34`
  （`decoder-frame-drop-count`）
- 缓存状态 `Cache:  2s/134KB`，流缓存启用时显示：前者是 demuxer 里
  已缓冲的秒数，后者是估算的缓冲大小（KB）（`demuxer-cache-duration`、
  `demuxer-cache-state`）

# LOW LATENCY PLAYBACK　低延迟播放

mpv 面向普通播放做了优化，会尽量多缓冲，这会增加延迟；想降低延迟只能
针对性关闭一些功能。

内置 `low-latency` profile 会应用一批可降延迟的选项：`--profile=low-latency`，
内容可用 `--show-profile=low-latency` 查看（有些选项较冷门，每个版本可能变）。
注意其中部分选项会降低画质。

大部分延迟其实来自不合适的计时行为。可用 `--untimed` 关掉，但除非「无音频且
输入以恒定速率喂数据」，否则大概率会坏。

另一个常见问题是 MJPEG 流：它们不声明正确帧率。可以试 `--untimed` 或
`--correct-pts=no --container-fps-override=60`。

直播场景下，暂停、略低的播放速率或「缓冲」停顿都会让数据积压；
开启 demuxer 缓存时可手动跳过。实验性的 `drop-buffers` 命令能丢弃缓冲数据，
但破坏性很强。

有些情况下手动调整 TCP 缓冲区大小等也有帮助。此外可尝试：

- `--opengl-glfinish=yes`：减少图形驱动里的缓冲
- `--opengl-swapinterval=0`：同上
- `--vo=xv`：同上
- 无音频时 `--framedrop=no --speed=1.01` 对直播源可能有帮助（效果不稳定）

# RESUMING PLAYBACK　续播

mpv 能记住当前文件的播放位置并在下次播放时续播，涉及：

- `quit-watch-later` 命令（默认绑定 `Shift+Q`）
- `write-watch-later-config` 命令
- `--save-position-on-quit` 选项

「总是用绑定 `quit-watch-later` 的键退出」与「用 `--save-position-on-quit`」的区别：
后者即使通过非按键方式退出（例如点窗口标题栏的关闭按钮）也会保存；
但如果 mpv 被强制结束、来不及保存（例如不关 mpv 直接关机），位置就不会保存。

mpv 还会保存播放开始后被修改过的**其它选项**（如音量、所选音轨/字幕），
下次播放同一文件时恢复。保存哪些可用 `--watch-later-options` 配置。

这样应用的选项标记为 file-local，相关文件停止播放时重置。

播放包含多个条目的播放列表时，mpv 会检查其中是否有条目带续播配置；
有则从该条目重新开始播放。例如对第 5 集用过 `quit-watch-later`，
之后整个列表播放时会自动从第 5 集续播。

更多相关选项见「Watch Later」一节。

---

# 翻译进度

| 章节 | 英文词数 | 状态 |
|---|---|---|
| SYNOPSIS / DESCRIPTION | 79 | ✅ |
| INTERACTIVE CONTROL（说明部分） | ~200 | ✅；默认按键表 ⬜ |
| USAGE（全部） | ~1.4k | ✅ |
| CONFIGURATION FILES（全部） | ~1.9k | ✅ |
| Using mpv from other programs | 293 | ✅ |
| TAKING SCREENSHOTS | 106 | ✅ |
| TERMINAL STATUS LINE | 419 | ✅ |
| LOW LATENCY PLAYBACK | 250 | ✅ |
| RESUMING PLAYBACK | 248 | ✅ |
| PROTOCOLS | 1279 | ✅ |
| PSEUDO GUI MODE | 249 | ✅ |
| OPTIONS（参考表） | **54.8k** | ✅ 节译：常用选项速查表 + 全部分类导语；单条选项说明保留英文 |
| AUDIO/VIDEO OUTPUT DRIVERS | 5.9k | ✅ 节译（语法说明 + 常用驱动速查表）；单个驱动说明保留英文 |
| AUDIO/VIDEO FILTERS | 7.1k | ✅ 节译（语法 / 列表管理全译 + 常用滤镜速查表）；单个滤镜说明保留英文 |
| ENCODING | 0.4k | ✅ 节译（常用选项速查表） |
| COMMAND INTERFACE（参考表） | **26k** | ✅ 说明部分全译（input.conf/语法/按键/前缀/同步异步/钩子/属性）；命令与事件列表保留英文 |
| ON SCREEN CONTROLLER / STATS / CONSOLE / SELECT / CONTEXT MENU / POSITIONING | 5.9k | ✅ 说明与按键表全译；配置项说明保留英文（已加快查表） |
| LUA SCRIPTING / JAVASCRIPT / JSON IPC | 8.7k | ✅ 正文全译；各 API 函数 / 命令逐条细则保留英文（已加中文速查表） |
| FILES（含 Windows / macOS）/ ENVIRONMENT VARIABLES / EXIT CODES / OPTICAL DRIVES / C PLUGINS / 嵌入 libmpv / CHANGELOG | ~2.2k | ✅ 全译 |

# 后续计划

1. 指南与参考章节的「说明性文字」已基本汉化，进度同步到 `doc/mpv-manual/index.html`。
2. 剩余：驱动 / 滤镜 / 编码 / OSC 等章节正文，Lua / JS / JSON IPC 说明。
