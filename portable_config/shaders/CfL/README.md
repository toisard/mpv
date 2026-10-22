# CfL — Chroma from Luma（色度重建）

用亮度平面的结构信息去引导色度平面还原。核心思路：人眼对色度分辨率不敏感，
所以 4:2:0 片源可以先用亮度的高频细节「猜」出色度应该长什么样。

**双刃剑**（上游原文）：

- 通常比常规算法提升色度清晰度；
- 在亮度与色度弱相关的地方（纯色块、彩色灯光）会过度脑补，出现彩色渗色；
- 效果极度依赖亮度平面质量，亮度噪声会被放大到色度上；
- 计算成本随亮度平面分辨率成倍增加——**4K 下开销很高**。

全部为 CHROMA 阶段。开销从低到高：`CfL_Prediction_Lite` < `FastBilateral_RT` <
`CfL_Prediction_RT` ≈ `JointBilateral_RT` < `kACfL_RT` < `KrigBilateral`。

| 文件 | 说明 |
|---|---|
| `CfL_Prediction_Lite.glsl` | 简化版预测，开销最低 |
| `CfL_Prediction_RT.glsl` | 完整预测。参数 `chroma_offset_x/y`、`distance_coeff`(2.0)、`intensity_coeff`(128.0) |
| `FastBilateral_RT.glsl` | `JointBilateral` 的简化版，双边滤波引导 |
| `JointBilateral_RT.glsl` | 联合双边滤波，质量更好 |
| `kACfL_RT.glsl` | 自适应 CfL，支持 4:2:0/4:2:2。参数 `PB`(0.8) `EP`(2.0) `COX`/`COY` |
| `KrigBilateral.glsl` | 克里金插值版（著名的 `KrigBilateral`），质量最高、开销最大 |

## 使用要点

- **必须放在缩放链路之前**，让它拿到的亮度是片源原始分辨率；
- 片源亮度噪声明显时先降噪（`Deband/` 或 `nlmeans/`）再上 CfL；
- 配合 `--chroma-scale=` 时不要同时用 mpv 的色度重建，二选一。

```
--glsl-shaders="~~/shaders/CfL/kACfL_RT.glsl"
```

动画（色块干净）收益明显；实景高噪点片源容易翻车，建议先试 `_Lite` 对比。
