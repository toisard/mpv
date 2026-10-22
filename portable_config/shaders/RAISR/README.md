# RAISR — Google RAISR 超分

RAISR（Rapid and Accurate Image Super Resolution）：把图像分块、按梯度特征查表后
加权重建。没有神经网络，但查表数据被内联成巨型常量数组，
**文件体积 1.5–5 MB，首次加载的预编译等待可能长达数十秒**（期间 mpv 无响应）。

本目录 47 个文件，分 `ravu`（bjin 的改进版）与 `Intel_RAISR` 两支。

## 命名规则

```
ravu[_lite][_zoom][_ar|_pc]_<倍率>_r<半径>[_chroma|_rgb|_yuv].glsl
```

| 片段 | 含义 |
|---|---|
| `r2` / `r3` / `r4` | 滤波器半径，质量与开销递增：`r2 < r3 < r4` |
| `_lite` | 进一步降低开销的简化版 |
| `_zoom` | 支持任意倍率缩放（非整数倍） |
| `_ar` | 带抗振铃（anti-ringing） |
| `_pc` | 特调变体（倾向未知，建议 A/B 对比） |
| `_rgb` | MAIN 阶段（全色度） |
| `_yuv` | NATIVE 阶段（原生 YUV，最省一次转换） |
| `_chroma` | CHROMA 阶段，只做色度还原 |
| 无后缀 | LUMA 阶段，只处理亮度 |

固定倍率的触发阈值：`_2x` → 1.2，`_3x` → 2.2，`_4x` → 3.2；`_zoom` 系列为 1.0。

## 文件清单

### ravu 固定倍率

| 文件 | 说明 |
|---|---|
| `ravu_r2.glsl` / `ravu_r2_rgb.glsl` / `ravu_r2_yuv.glsl` | r2 放大 2 倍（亮度 / RGB / 原生 YUV） |
| `ravu_r3.glsl` / `ravu_r3_rgb.glsl` / `ravu_r3_yuv.glsl` | r3 放大 2 倍 |
| `ravu_r4.glsl` / `ravu_r4_rgb.glsl` / `ravu_r4_yuv.glsl` | r4 放大 2 倍，最高画质也最重 |
| `ravu_3x_r2.glsl` / `_rgb` / `_yuv` | r2 放大 3 倍（触发 2.2） |
| `ravu_3x_r3.glsl` / `_rgb` / `_yuv` | r3 放大 3 倍 |
| `ravu_3x_r4.glsl` / `_rgb` / `_yuv` | r4 放大 3 倍 |

### ravu 任意倍率（zoom）

| 文件 | 说明 |
|---|---|
| `ravu_zoom_r2.glsl` / `_rgb` / `_yuv` / `_chroma` | 任意倍率，r2 |
| `ravu_zoom_r3.glsl` / `_rgb` / `_yuv` / `_chroma` | 任意倍率，r3（推荐档） |
| `ravu_zoom_ar_r2.glsl` / `_rgb` / `_yuv` | 任意倍率 + 抗振铃，r2 |
| `ravu_zoom_ar_r3.glsl` / `_rgb` / `_yuv` | 任意倍率 + 抗振铃，r3 |
| `ravu_zoom_pc_r3.glsl` / `_rgb` | 特调变体，r3 |

### ravu 轻量版

| 文件 | 说明 |
|---|---|
| `ravu_lite_r2.glsl` / `ravu_lite_r3.glsl` / `ravu_lite_r4.glsl` | 简化实现，开销降低 |
| `ravu_lite_ar_r2.glsl` / `_r3` / `_r4` | 简化 + 抗振铃 |

### Intel 版

| 文件 | 说明 |
|---|---|
| `Intel_RAISR_x1d5_highres.glsl` | 放大 1.5 倍（触发 1.0） |
| `Intel_RAISR_x1d5_denoise.glsl` | 放大 1.5 倍 + 降噪 |
| `Intel_RAISR_x2_highres.glsl` | 放大 2 倍 |
| `Intel_RAISR_x2_highres_sharp.glsl` | 放大 2 倍 + 锐化 |
| `Intel_RAISR_x2_lowres.glsl` | 放大 2 倍（针对低分辨率源优化） |
| `Intel_RAISR_x2_lowres_sharp.glsl` | 同上 + 锐化 |
| `Intel_RAISR_x2_denoise.glsl` | 放大 2 倍 + 降噪 |

## 选择建议

| 场景 | 推荐 |
|---|---|
| 4K 屏放 1080p，要实时 | **不建议用 RAISR**（4K 输出下 r2 也吃力） |
| 1080p 输出 | `ravu_zoom_r2_yuv` 或 `ravu_lite_r2` |
| 追求画质、可接受卡顿 | `ravu_zoom_ar_r3` |
| 老片有噪点 | `Intel_RAISR_x2_denoise` |

`ravu_zoom_*` 系列能处理任意倍率，是 RAISR 里最实用的分支。

```
--glsl-shaders="~~/shaders/RAISR/ravu_zoom_r2_yuv.glsl"
```
