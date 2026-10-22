# ETC — 未分类合集

非族目录。零散工具：降噪、颗粒、去晕轮、局部遮挡、演示与锐化。
除 `TsubaUP` 外开销都很低。

## 降噪与模糊

| 文件 | 阶段 | 说明 |
|---|---|---|
| `denoise_gaussian_RT.glsl` | MAIN | 高斯模糊式降噪。`RAD`(1.0) `K`(4.0) `THR`(0.1) |
| `kBFDN_RT.glsl` | LUMA | 亮度平面双边滤波降噪，保边好。`TAP`(5) `SS`(0.8) `SR`(0.1) |
| `fast_gaussian_blur_RT.glsl` | MAIN | 迭代降采样高斯模糊。`RES`(1024) `PSS`(2)。可用于做背景虚化/发光 |
| `kCCD_RT.glsl` | MAIN | 摄像机色彩降噪（Chrominance Color Denoise），去彩色噪点。`THR`(8.0) |

## 锐化与去伪影

| 文件 | 阶段 | 说明 |
|---|---|---|
| `FineSharp_RT.glsl` | LUMA | 基于亮度的精细锐化。`SSTR`(0.5) `CSTR`(0.1) `LSTR`(1.0) `PSTR`(1.0)。对片源挑剔，要求纯净、纹理不过密 |
| `FineDehalo_lite_RT.glsl` | LUMA | 去晕轮（锐化过度产生的白边光晕）。参数较多，`RX/RY` 是搜索半径，`THMI/THMA` 是阈值区间 |
| `kantiring_ms_RT.glsl` | POSTKERNEL | 抗振铃（缩放后的过冲）。`TAP`(2) `STR`(0.75) |
| `PixelClipper_RT.glsl` | POSTKERNEL | 抗振铃（放大后裁剪异常像素）。`TAPS_scale` `TAPS_cscale` `CLIP_scale`(0.8) `CLIP_cscale`(0.8) `CLIP_dscale`(1.0) |
| `TsubaUP.glsl` | LUMA | 放大 2 倍（触发 1.2），轻量 CNN，适合动画线条 |

## 颗粒

| 文件 | 阶段 | 说明 |
|---|---|---|
| `kgrain_ada_RT.glsl` | LUMA | 自适应生成颗粒：平坦区加数字噪声、纹理区加胶片颗粒。`STR`(0.2) `LS`(20.0) `GRAIN`(模式) `RAD`(4) |
| `kGrainFactory_RT.glsl` | LUMA | 仿胶片颗粒，三层不同尺寸/阈值。`STR_G1/2/3`、`SIZE_G1/2/3`、`TH1..TH4`、`STR_ALL` |

去色带之后补一层颗粒是常用组合：`Deband/` + `kgrain_ada_RT`。

## 影调与区域

| 文件 | 阶段 | 说明 |
|---|---|---|
| `darkside_RT.glsl` | OUTPUT | 四边压暗（晕影）。`DT/DB/DL/DR` 四边，`LV` 亮度 |
| `harmony_RT.glsl` | OUTPUT | 「和谐」指定区域（打码式遮盖）。`X/Y/A/B` 位置尺寸，`SHAPE` 形状，`ROT` 角度，`MODE` 模式 |
| `harmony_3LP_RT.glsl` | OUTPUT | 同时遮盖最多三块区域，参数 `X1/Y1/A1/ROT1` … `X3/ROT3` |

## 用法示例

```
# 去色带 + 补颗粒，消除“死板”的渐变
--glsl-shaders="~~/shaders/Deband/kgradfun_RT.glsl;~~/shaders/ETC/kgrain_ada_RT.glsl"

# 缩放后的振铃
--glsl-shaders="~~/shaders/ETC/kantiring_ms_RT.glsl" --glsl-shader-opts=STR=0.6
```
