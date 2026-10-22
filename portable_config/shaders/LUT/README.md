# LUT — 调色（类 LUT）

非族目录。内嵌的 3D LUT 式的整体调色，一次性改变影调风格。

开销低，4K 可用。但这类滤镜是**强风格化**的，不适合日常默认加载。

## `_fin` 后缀

| 后缀 | 阶段 | 特点 |
|---|---|---|
| 无 | MAIN | 在 RGB 主链中调色，之后仍会被缩放与色调映射处理 |
| `_fin` | OUTPUT | 在链路末端调色，**对 HDR 友好**，不会被后续色调映射二次改写 |

## 文件

| 文件 | 阶段 | 风格 |
|---|---|---|
| `FGCine_freebdl_RT.glsl` | MAIN | 电影感（青橙调、压高光），适合真人电影 |
| `FGCine_freebdl_fin_RT.glsl` | OUTPUT | 同上，HDR 友好版 |
| `Krell_pinkgirl_RT.glsl` | MAIN | 粉红糖水风格，偏日系/偶像/风景 |
| `Krell_pinkgirl_fin_RT.glsl` | OUTPUT | 同上，HDR 友好版 |

参数：`STR`（强度 0–100，默认 100），`FGCine` 另有 `CLUT`（是否启用内嵌 CLUT 表）。

## 用法

```
--glsl-shaders="~~/shaders/LUT/FGCine_freebdl_fin_RT.glsl" --glsl-shader-opts=STR=40
```

建议 `STR=30–60`，100 会明显改变色彩关系。

**HDR 片源请用 `_fin` 版**；否则调色发生在色调映射之前，结果不可预期。
