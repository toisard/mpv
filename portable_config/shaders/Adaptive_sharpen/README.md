# Adaptive_sharpen — 自适应锐化

对比度自适应锐化：平坦区域少加锐（避免放大噪点），边缘区域多加锐。
开销很低，4K 下可用。

| 文件 | 阶段 | 说明 |
|---|---|---|
| `Adaptive_sharpen_RT.glsl` | SCALED | 作用于缩放后的画面，锐化强度随局部对比度自适应 |
| `Adaptive_sharpen_lite_RT.glsl` | SCALED | 简化版（igv 移植），开销更低 |
| `Adaptive_sharpen_lite_luma_RT.glsl` | LUMA | 只处理亮度平面，色度不参与运算，最省 |

参数：`STR`（强度，默认 1.0）。`0.5` 左右适合真人片，`1.0–1.5` 适合动画。

## 与其它锐化的取舍

| 需求 | 选择 |
|---|---|
| 自然、不产生白边 | `Adaptive_sharpen_RT` |
| 最低开销 | `Adaptive_sharpen_lite_luma_RT` |
| 想同时放大 | 用 `AMD/AMD_FSR1_*` 或 `NV/NVScaler_*`（自带锐化） |
| 只要亮度锐化 | `USM/LumaSharpen_RT` 或本目录 `_luma` |

```
--glsl-shaders="~~/shaders/Adaptive_sharpen/Adaptive_sharpen_RT.glsl" --glsl-shader-opts=STR=0.8
```

`STR` 不要超过 2.0，否则在暗部会出现明显的噪点放大。
