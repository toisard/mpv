# color — 色彩调整工具

非族目录。偏“工程化”的色彩处理：电平扩展/收缩、色彩空间转换、色温、色觉辅助。
开销极低，4K 无压力。多数没有可调参数，属于一次性修正。

## 电平与色域

| 文件 | 阶段 | 说明 |
|---|---|---|
| `colorlevel_expand.glsl` | MAINPRESUB | 有限范围（TV, 16-235）→ 全范围（0-255），全色度 |
| `colorlevel_expand_luma.glsl` | LUMA | 同上，只处理亮度 |
| `colorlevel_expand_chroma.glsl` | CHROMA | 同上，只处理色度 |
| `colorlevel_shrink.glsl` | MAINPRESUB | 全范围 → 有限范围（压缩） |
| `colorlevel_shrink_luma.glsl` | LUMA | 同上，只处理亮度 |
| `colorlevel_shrink_chroma.glsl` | CHROMA | 同上，只处理色度 |
| `colorprim_601_to_709.glsl` | MAINPRESUB | BT.601 → BT.709 色域转换，修复标错色彩空间的 SD 片源 |

**电平类滤镜只在片源标签错误时才需要**。mpv 默认已按 `--video-params` 正确处理
`--video-range`，重复使用会导致对比度被二次拉伸（黑位变灰或死黑）。

## 色温与反色

| 文件 | 阶段 | 说明 |
|---|---|---|
| `color_temperature_RT.glsl` | MAIN | 色温调节。`TP`（目标色温，默认 6504 K；调低偏暖，调高偏冷） |
| `color_alt_rgb.glsl` | MAINPRESUB | RGB 完全反色（负片效果） |
| `color_alt_luma.glsl` | LUMA | 只反转亮度（类似底片） |

## 特殊用途

| 文件 | 阶段 | 说明 |
|---|---|---|
| `color_hold_RT.glsl` | OUTPUT | 只保留指定颜色，其余去色。`R/G/B` 为目标色，`SIM` 相似度，`BLEND` 混合量，`BKCM` 灰度模式 |
| `color_BlindAid_RT.glsl` | OUTPUT | 色觉辅助（增强红绿区分度）。`MODE` 选择类型 |

## 用法

```
# 夜间偏暖（类似 f.lux）
--glsl-shaders="~~/shaders/color/color_temperature_RT.glsl" --glsl-shader-opts=TP=5500

# 只保留红色（“辛德勒名单”效果）
--glsl-shaders="~~/shaders/color/color_hold_RT.glsl" --glsl-shader-opts=R=1:BLEND=1
```

`color_hold_RT` / `color_BlindAid_RT` 在 OUTPUT 阶段，对 HDR 内容不确定，
HDR 片源建议先在 SDR 下验证。
