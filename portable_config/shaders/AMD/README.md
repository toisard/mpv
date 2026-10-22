# AMD — FSR1 / CAS 锐化与放大

源自 AMD FidelityFX SDK 的算法移植，**与显卡品牌无关**，任何 GPU 可用。
本目录是全套滤镜里性价比最高的一组：开销低、效果好、4K 实时无压力。

## FSR1（EASU 上采样 + RCAS 锐化）

FSR1 = 类 Lanczos2 的边缘自适应上采样（EASU）+ 对比度自适应锐化（RCAS）。

| 文件 | 阶段 | 说明 |
|---|---|---|
| `AMD_FSR1_RT.glsl` | MAIN | **完整 FSR1**：放大 + 锐化，最常用 |
| `AMD_FSR1_luma_RT.glsl` | LUMA | 同上，只处理亮度 |
| `AMD_FSR1_lite_RT.glsl` | MAIN | 简化版，开销更低 |
| `AMD_FSR1_EASU.glsl` | MAIN | 只保留上采样部分 |
| `AMD_FSR1_EASU_luma_RT.glsl` | LUMA | 只保留上采样（亮度） |
| `AMD_FSR1_RCAS_RT.glsl` | MAIN | 只保留锐化部分 |
| `AMD_FSR1_RCAS_luma_RT.glsl` | LUMA | 只保留锐化（亮度） |
| `AMD_FSR1_RCAS_scl_RT.glsl` | SCALED | 锐化，作用于缩放后的画面 |

参数：`SHARP`（锐化强度，默认 0.2，范围 0–4）、`NDS`（是否同时启用上采样，0/1）。
「放大」的触发阈值为 1.0，即只要有放大就会介入。

## CAS（Contrast Adaptive Sharpening）

| 文件 | 阶段 | 说明 |
|---|---|---|
| `AMD_CAS_AIO_RT.glsl` | MAIN | 一步到位：放大 + 锐化（AIO = all in one）。参数 `STR`(0.5)、`AUS`(0=不放大) |
| `AMD_CAS_luma_RT.glsl` | LUMA | 只锐化亮度，开销最低 |
| `AMD_CAS_scl_RT.glsl` | SCALED | 作用于缩放后的画面 |
| `AMD_BCAS_RT.glsl` | MAIN | 双边加权版 CAS，保边更好。参数 `STR`(0.5)、`SIGMA`(0.1) |

## 建议

| 场景 | 推荐 |
|---|---|
| 只想让 1080p 片源在 4K 屏上别太糊 | `AMD_FSR1_RT`（`--scale=bilinear` 之类随便配，FSR1 自己包办） |
| 只要锐化 | `AMD_CAS_luma_RT`（几乎零成本） |
| 已有不错的上采样 | `AMD_FSR1_RCAS_scl_RT` |
| 边缘要干净、不想出白边 | `AMD_BCAS_RT`（`STR` 调低到 0.3） |

```
--glsl-shaders="~~/shaders/AMD/AMD_CAS_luma_RT.glsl" --glsl-shader-opts=STR=0.35
```

注意：`AMD_FSR1` 与 mpv 的 `--scale` 是叠加关系。用 FSR1 时应把 `--scale` 设成
轻量的算法（如 `bilinear`），否则等于缩放两次。
