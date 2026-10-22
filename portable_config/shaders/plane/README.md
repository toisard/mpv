# plane — 平面/通道工具

诊断与特殊用途：屏蔽通道、四宫格对比、平面偏移。
开销极低。主要不是“提升画质”，而是**排查问题**用。

| 文件 | 阶段 | 说明 |
|---|---|---|
| `plane_block_RT.glsl` | LUMA / CHROMA | 屏蔽指定平面（显示为黑/灰/白）。`Y`/`U`/`V`(1=显示, 0=屏蔽) `MODE`(填充色) |
| `plane_split_RT.glsl` | NATIVE / MAINPRESUB | 屏蔽通道 + 四宫格对比（Y//Cb//Cr）。`MODE` |
| `plane_splitV2_RT.glsl` | SCALED / OUTPUT | 同上，RGB 四宫格（R//G//B）。`MODE` |
| `plane_shift_yuv_RT.glsl` | NATIVE | YUV 平面偏移（诊断色度错位/色度采样错误）。`YX/YY`、`UX/UY`、`VX/VY` |
| `plane_shift_rgb_RT.glsl` | MAINPRESUB | RGB 平面偏移（制作色差效果）。`RX/RY`、`GX/GY`、`BX/BY` |

## 典型用途

| 目的 | 用法 |
|---|---|
| 判断色度是否错位（“红边/绿边”） | `plane_split_RT` 看 Cb/Cr 是否与 Y 对齐 |
| 检查片源是不是单色平面 | `plane_block_RT`（`Y=0`，只看色度） |
| 做复古色差（故障风） | `plane_shift_rgb_RT`（`RX=2: BX=-2`） |
| 确认某滤镜只影响亮度 | 配合 `plane_split` 前后对比 |

```
# 只看亮度平面
--glsl-shaders="~~/shaders/plane/plane_block_RT.glsl" --glsl-shader-opts=U=0:V=0

# 轻微色差
--glsl-shaders="~~/shaders/plane/plane_shift_rgb_RT.glsl" --glsl-shader-opts=RX=1.5:BX=-1.5
```

`plane_shift_*` 的偏移单位是像素，超过 4 会明显“重影”。
