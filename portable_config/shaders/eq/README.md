# eq — 调色板

一整套影调/色彩调节滤镜。开销都很低，4K 可用。

## 对比度与锐度

| 文件 | 阶段 | 说明 |
|---|---|---|
| `eq_clarity_RT.glsl` | MAIN | 局部对比度（Clarity，类似 Lightroom 的清晰度）。`RAD`(4 半径) `SHIFT`(2.0) `STR`(0.4) `STRD`(0.4 暗部) `STRL`(0.0 亮部) `BM`(3 混合模式) `CD`(50) `CL`(205) |
| `kVibrance_RT.glsl` | MAIN | 高级饱和度：只提升低饱和区域，避免高饱和溢出。`VIB`(0 强度) `VF_R/G/B` 通道权重，`MODE`(1) `SKP`(0.5) `LCS` |

## 色调与风格

| 文件 | 阶段 | 说明 |
|---|---|---|
| `eq_classic_RT.glsl` | MAIN | 仿单色胶片质感。`PS`(2 像素尺寸) `CTRS`(1.0 对比) `SEPIA`(0.1 棕褐色) `GRAIN`(0.05 颗粒) `SOFT`(1.2 柔化) |
| `eq_ntsc_RT.glsl` | MAIN | 仿 NTSC 老电视色彩（偏黄绿、色度溢出）。`CI`(0.8 强度) |
| `eq_rgb_RT.glsl` | MAIN | 任意偏移 RGB 通道。`R/G/B` 偏移量（-1…1） |
| `eq_yiq_RT.glsl` | MAIN | 在 YIQ 空间调节亮度与色度。`TTL`(1.0 总亮度) `Y/I/Q` 三轴增益 |
| `eq_temperature_RT.glsl` | MAIN | 色温增益（与 `color/color_temperature_RT` 类似，参数为偏移量）。`TP`(0.0) |

## HDR 模拟

| 文件 | 阶段 | 说明 |
|---|---|---|
| `eq_HDRR_faux_RT.glsl` | MAIN | 伪 HDRR：局部对比度 + 光晕扩散，让 SDR 画面更有“亮部”。`SOFT`(1) `RAD`(100) `SIGMA`(40) `SHIFT`(0.45) |
| `eq_HDRR_kfaux_RT.glsl` | LUMA | 同上（亮度版，开销更低）。`STR`(1.0) `MC`(1.0) `MB`(0.0) `SIZE`(1) `SHIFT`(0.45) |

## 模拟类

| 文件 | 阶段 | 说明 |
|---|---|---|
| `eq_ColorBlindSim_RT.glsl` | SCALED | 色盲模拟（用于检验可访问性）。`MODE` 选择类型 |

## 建议

- 想“画面更有层次”又不想上 LUT：`eq_clarity_RT`（`STR=0.3`）
- 夜间偏暖：`eq_temperature_RT`
- 老片/怀旧：`eq_classic_RT` 或 `eq_ntsc_RT`
- **HDR 片源不要用 `eq_HDRR_*`**（在 HDR 上会过亮）

```
--glsl-shaders="~~/shaders/eq/eq_clarity_RT.glsl" --glsl-shader-opts=STR=0.3
```
