# USM — 反锐化掩模（Unsharp Mask）

非族目录。基于“原图 − 模糊 = 高频细节，再按强度加回”的经典锐化族。
开销都很低，4K 实时可用。

| 文件 | 阶段 | 说明 |
|---|---|---|
| `GEGL_unsharp_mask_RT.glsl` | MAIN | GEGL 版，全色度。`RAD`(3.0 半径) `AMT`(0.5 强度) `THR`(0 阈值) `MODE`(1) |
| `GEGL_unsharp_mask_luma_RT.glsl` | LUMA | 同上，只处理亮度 |
| `GEGL_unsharp_mask_scl_RT.glsl` | SCALED | 同上，作用于缩放后的画面 |
| `LumaSharpen_RT.glsl` | LUMA | ReShade 的 LumaSharpen 移植，观感最讨喜。`SHARP`(0.65) `SC`(0.035) `CM`(2) `PTN`(4) `SHIFT`(1.0) |
| `minblur_usm.glsl` | LUMA | 用“最小值滤波后再模糊”作为基底，避免把噪点当成细节 |
| `unsharp_masking_RT.glsl` | SCALED | 传统 USM。`SHARP`(1.0) |
| `unsharp_RT.glsl` | SCALED | USM 的基础实现。`WIDTH`(1.0 模糊半径) `SHARP`(1.0) |
| `sharpen_complexV2_RT.glsl` | SCALED | `unsharp_RT` 锐化部分的改进版。`CB`(2.0) `M`(0.6) `E`(0.2) `ES`(2.0) |

## 选择建议

| 需求 | 推荐 |
|---|---|
| 日常最省事、观感好 | `LumaSharpen_RT`（`SHARP=0.5`） |
| 片源有噪点，怕被放大 | `minblur_usm` |
| 想精细控制半径/强度 | `GEGL_unsharp_mask_scl_RT` |
| 只改亮度 | 一律用 `_luma` 变体 |

## 注意

USM 是最容易“用过”的一类滤镜。`AMT`/`SHARP` 超过 1.0 就会在暗部边界出现
明显白边，且 HDR 内容下会加剧高光溢出。

```
--glsl-shaders="~~/shaders/USM/LumaSharpen_RT.glsl" --glsl-shader-opts=SHARP=0.5
```
