# QCOM — 高通 SGSR / SGEDS

来自 Snapdragon Game Super Resolution（SGSR）的算法移植。
**与手机/高通硬件无关**，纯 GLSL，任何 GPU 可用。

SGSR = 边缘感知的锐化式放大（本质是带方向判断的 Lanczos + 锐化），
SGEDS 是从 SGSR 里抽出的锐化权重核心，可独立搭配 mpv 的任意 `--scale`。

## 文件

| 文件 | 阶段 | 说明 |
|---|---|---|
| `QCOM_SGSR_RT.glsl` | MAIN | SGSR 上采样。`SHARP`(2.0) `ET`(8.0 边缘阈值) |
| `QCOM_SGSR_luma_RT.glsl` | LUMA | 同上，只处理亮度，开销更低 |
| `QCOM_SGEDS_ms_RT.glsl` | POSTKERNEL | 给 `--scale` 附加锐化。`STR`(4.0) `ET1`(2.0) `ET2`(8.0) `SENS`(0.8)。单边变形（非等比拉伸）时可能无效 |
| `kSGEDS_RT.glsl` | SCALED | 锐化，作用于缩放后的画面。`STR`(1.0) `ET`(64.0) `ECS`(10.0) |

## 建议

| 场景 | 推荐 |
|---|---|
| 4K 屏放 1080p，想比 FSR1 更锐 | `QCOM_SGSR_RT`（`SHARP=1.5`） |
| 已经在用 `--scale=lanczos`，只补锐度 | `QCOM_SGEDS_ms_RT` |
| 只要最轻量的锐化 | `kSGEDS_RT` |

```
--scale=bilinear --glsl-shaders="~~/shaders/QCOM/QCOM_SGSR_RT.glsl" --glsl-shader-opts=SHARP=1.5
```

`SHARP` 默认 2.0 偏猛，实景建议 1.0–1.5，动画可以到 2.5。
与 `NV/NVScaler_RT`、`AMD/AMD_FSR1_RT` 属同类替代方案，三选一即可。
