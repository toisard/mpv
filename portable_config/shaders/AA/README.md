# AA — 后处理抗锯齿

非族目录，收纳各家的抗锯齿实现。全部为低开销滤镜，4K 下可用。

两类用途：
- **MAIN 阶段**：对最终画面做抗锯齿，适合 3D 游戏录制、原生分辨率偏软的片源。
- **`_md` 变体（POSTKERNEL 阶段）**：把抗锯齿挂在 `--dscale` 上，
  只影响缩小时的采样质量。**必须同时设 `--correct-downscaling=no`**，否则会被 mpv 的
  内建校正重复处理。

| 文件 | 阶段 | 说明 |
|---|---|---|
| `AXAA.glsl` | MAIN | FXAA 改版（BlueSkyDefender），带亚像素与锐化，对动画线条友好 |
| `AXAA_md.glsl` | POSTKERNEL | 同上，作用于 `--dscale` |
| `DLAA_RT.glsl` | MAIN | 后处理抗锯齿。**与 NVIDIA DLAA 无关**，A 卡可跑。参数 `DP`（1=启用深度/亮度边缘检测）、`MODE` |
| `DLAA_md_RT.glsl` | POSTKERNEL | 同上，作用于 `--dscale` |
| `FAAA_RT.glsl` | MAIN | FXAA 改版，参数 `ET`（边缘阈值，默认 8.0）、`DEBUG` |
| `FAAA_md_RT.glsl` | POSTKERNEL | 同上，作用于 `--dscale` |
| `Intel_CMAA2_lite.glsl` | MAIN | Intel CMAA2 简化版（Magpie 移植），开销最低 |
| `Intel_CMAA2_lite_md.glsl` | POSTKERNEL | 同上，作用于 `--dscale` |
| `SMAA_lite_RT.glsl` | MAIN | SMAA 简化版，画质/开销比最好的一档。参数 `THR`(0.05) `MSS`(32) `MSSD`(16) `CR`(25) `MODE` `DEBUG` |
| `SMAA_lite_md_RT.glsl` | POSTKERNEL | 同上，作用于 `--dscale` |

## 建议

- 追求自然：`SMAA_lite_RT`（`THR` 越小越强，0.03 起见效）
- 追求性能：`Intel_CMAA2_lite`
- 收缩小画面：`*_md` + `--correct-downscaling=no`

```
--glsl-shaders="~~/shaders/AA/SMAA_lite_RT.glsl" --glsl-shader-opts=THR=0.04
```
