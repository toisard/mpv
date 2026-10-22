# AiUpscale — 基于 FSRCNNX 架构的超分

FSRCNNX 的再训练版本，全系 LUMA 阶段、固定放大倍率。
三个质量档 × 两种题材 × 可选锐化 = 30 个文件。

## 命名解析

```
AiUpscale_<档位>[_Sharp]_<倍率>_<题材>.glsl
          Fast/Medium/HQ      2x/3x/4x   Photo/LineArt
```

| 片段 | 含义 |
|---|---|
| `Fast` | 层数最少，开销最低（无 `_RT` 后缀，参数不可运行时调） |
| `Medium` | 中等 |
| `HQ` | 最高质量，体积接近 1 MB，4K 实时不可行 |
| `_Sharp` | 在超分结果上再叠一层锐化 |
| `Photo` | 实景/真人 |
| `LineArt` | 2D 动画线条特调 |

## 触发条件

| 倍率 | 实际需要放大到 |
|---|---|
| `_2x` | > 1.2 倍 |
| `_3x` | > 2.2 倍 |
| `_4x` | > 3.2 倍 |

未达到阈值时滤镜不工作（可在 `stats` 第二页确认）。

## 文件清单

| 倍率 | Fast | Medium | HQ |
|---|---|---|---|
| 2x | `AiUpscale_Fast_2x_{Photo,LineArt}_RT.glsl` | `AiUpscale_Medium_2x_*`、`Medium_Sharp_2x_*` | `AiUpscale_HQ_2x_*`、`HQ_Sharp_2x_*` |
| 3x | `AiUpscale_Fast_3x_*_RT.glsl` | `AiUpscale_Medium_3x_*`、`Medium_Sharp_3x_*` | `AiUpscale_HQ_3x_*`、`HQ_Sharp_3x_*` |
| 4x | `AiUpscale_Fast_4x_*_RT.glsl` | `AiUpscale_Medium_4x_*`、`Medium_Sharp_4x_*` | `AiUpscale_HQ_4x_*`、`HQ_Sharp_4x_*` |

`Fast_2x_*` 带 `SHARP` 参数（默认 0）。

## 建议

720p 动画 → 1080p：`AiUpscale_Fast_2x_LineArt_RT`
实景旧片修复：`AiUpscale_Medium_2x_Photo`
`HQ` 档只适合截图或离线；4K 屏实时播放时 `Fast` 档也大概率掉帧。
