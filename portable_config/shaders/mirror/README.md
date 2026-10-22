# mirror — 镜像

画面镜像与竖屏视频的填充处理。开销低。

| 文件 | 阶段 | 说明 |
|---|---|---|
| `mirror_RT.glsl` | OUTPUT | 局部镜像。`REF`(1 参考方向) `MODE`(1 镜像模式) |
| `mirror_sp_RT.glsl` | MAIN | **竖屏视频专用**镜像（把画面内容镜像到两侧）。**须配 `--keepaspect=no`**。`ROW`(1 排列方式) `FILL`(0 是否填充) |
| `mirror_fill_sp_RT.glsl` | MAIN | 竖屏视频的**背景镜像填充**（模糊/变暗的镜像作为背景，中间保持原画面）。**须配 `--keepaspect=no`**。`RAD`(4 模糊半径) `BRT`(1.0 背景亮度) |

## 典型用法：竖屏视频在横屏显示

手机拍摄的竖屏视频直接播放在 16:9 屏幕上，左右是黑边。两种处理：

```
# 左右用镜像内容填满（不模糊）
--keepaspect=no --glsl-shaders="~~/shaders/mirror/mirror_sp_RT.glsl"

# 左右用模糊镜像做背景（观感更安静，推荐）
--keepaspect=no --glsl-shaders="~~/shaders/mirror/mirror_fill_sp_RT.glsl" --glsl-shader-opts=RAD=6:BRT=0.7
```

## 说明

- `mirror_fill_sp_RT` 的 `BRT` 调到 0.5–0.7 比较舒服；1.0 时背景会和主体抢注意力
- `mirror_RT` 用于一般的局部镜像，不与 `_sp` 系列混用
- 这些滤镜都要求 `--keepaspect=no`，否则 mpv 会先加黑边，镜像就作用在黑边上
