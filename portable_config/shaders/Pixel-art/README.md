# Pixel-art — 像素艺术放大

非族目录。针对像素画/复古游戏画面设计：放大时保持硬边、不糊、不产生半透明过渡。

与普通超分算法的根本区别在于**必须保留像素块边界**，任何插值平滑都是错的。

## 文件

| 文件 | 阶段 | 说明 |
|---|---|---|
| `hqx_x2.glsl` | MAIN | HQx 算法，放大 2 倍。限制最大输出 8192x8192 |
| `hqx_x3.glsl` | MAIN | 放大 3 倍 |
| `hqx_x4.glsl` | MAIN | 放大 4 倍 |
| `hqx_lite_RT.glsl` | MAIN | 简化版，可调倍率。`USF`(4 锐度) `THR`(0.1 阈值) `AAF`(1.0 抗锯齿) |
| `MMPX.glsl` | MAIN | MMPX（Pixel Art Scaler），对 1px 线条与孤立像素处理最好。触发 1.0 |
| `OmniScale_RT.glsl` | MAIN | 通用像素放大。`METRIC`(1) `THR1`(0.082) `THR2X/Y/Z` |
| `superxbr.glsl` | LUMA | Super-xBR 放大 2 倍，只处理亮度 |
| `superxbr_rgb.glsl` | MAIN | Super-xBR 放大 2 倍（RGB） |
| `superxbr_yuv.glsl` | NATIVE | Super-xBR 放大 2 倍（原生 YUV 阶段，开销最低） |
| `pixellate_RT.glsl` | MAIN | **反向**：把画面马赛克化。`PXS`(1.0 像素尺寸) `BLUR`(0.0) |

## 建议

| 场景 | 推荐 |
|---|---|
| 像素游戏 240p/480p → 4K | `MMPX`（2x，需配合其它缩放再放大） |
| 想要更平滑的像素边缘 | `hqx_x4` 或 `superxbr_yuv` |
| 想要绝对硬边 | 不要用 shader，改用 `--scale=nearest` |
| 想要“电视味”的马赛克 | `pixellate_RT`（`PXS=4`） |

## 注意

- 像素画必须关闭 mpv 的抗锯齿式缩放：`--scale=nearest` 或 `--scale=bilinear`
- `hqx` 系列有 8192x8192 的输出上限，4K 屏上 `x4` 容易触顶
- `superxbr_yuv` 在 NATIVE 阶段工作，比 `_rgb` 版本省一个色彩转换

```
--scale=nearest --glsl-shaders="~~/shaders/Pixel-art/MMPX.glsl"
```
