# NV — NVIDIA Image Scaling（NIS）

**名字里的 NV 只表示算法来源，不要求 NVIDIA 显卡。** 这是 NIS v1.0.3 的 GLSL 移植
（源自 `NVIDIAGameWorks/NVIDIAImageScaling`），AMD/Intel 都能跑，本机已实测通过。

NIS = 边缘方向感知的上采样 + 自适应锐化。特点是锐度高、开销低，观感偏“硬”。

## 文件

| 文件 | 阶段 | 说明 |
|---|---|---|
| `NVScaler_RT.glsl` | MAIN | 上采样（全色度），触发倍率 1.0 |
| `NVScaler_luma_RT.glsl` | LUMA | 上采样（只处理亮度），开销更低 |
| `NVSharpen_RT.glsl` | MAIN | 只锐化（全色度） |
| `NVSharpen_luma_RT.glsl` | LUMA | 只锐化（亮度） |
| `NVSharpen_scl_RT.glsl` | SCALED | 锐化，作用于缩放后的画面 |

共有参数：`SHARP`（锐化量，0.0–1.0，默认 0.5）、`NIS_HDR_MODE`（HDR 模式开关）。

## 注意

- 上游明确提示：**`NVSharpen` 不要和 `NVScaler` 一起用**（NVScaler 内部已含锐化，
  叠加会过冲出白边）。
- `NIS_HDR_MODE` 在 HDR 内容下应设为 1，否则锐化会在 PQ 曲线上作用，暗部表现异常。

## 建议

| 场景 | 推荐 |
|---|---|
| 4K 屏播放 1080p，只要清晰 | `NVScaler_RT`（`SHARP=0.3`） |
| 已在用其它缩放，只补锐度 | `NVSharpen_scl_RT` |
| 想最省算力 | `NVScaler_luma_RT` |

```
--scale=bilinear --glsl-shaders="~~/shaders/NV/NVScaler_RT.glsl" --glsl-shader-opts=SHARP=0.4
```

与 `AMD/AMD_FSR1_RT` 是同类替代品：FSR1 更自然，NIS 更锐。二选一。
