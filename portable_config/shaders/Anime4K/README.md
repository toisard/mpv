# Anime4K — 2D 动画超分套件

仅适合 2D 动画。上游 Anime4K v4 系列，按模块组合使用。

> 目录内另有打包自带的 `.文档.txt`（分类速查），本文件是逐文件说明。

## 质量/开销档位

后缀越大质量越高、开销越大：`_S < _M < _L < _VL < _UL < _UUL`，
`US` 是最低档（3D 游戏专用）。

## 预处理与收尾

| 文件 | 说明 |
|---|---|
| `Anime4K_AutoDownscalePre_x2.glsl` | 两次整数倍放大之间的预降采样（x2 档），配合多级放大使用 |
| `Anime4K_AutoDownscalePre_x4.glsl` | 同上（x4 档） |
| `Anime4K_Clamp_Highlights.glsl` | 高光压制，防止放大后出现过曝/振铃。**建议作为第一个滤镜加载** |

## 放大（Upscale）

| 文件 | 说明 |
|---|---|
| `Anime4K_Upscale_Original_x2.glsl` | 原版算法放大 2 倍 |
| `Anime4K_Upscale_CNN_x2_S/M/L/UL/VL.glsl` | CNN 放大 2 倍，五档质量 |
| `Anime4K_Upscale_GAN_x2_S/M/UL.glsl` | GAN 放大 2 倍，细节更强也更锐 |
| `Anime4K_Upscale_GAN_x3_L/VL.glsl` | GAN 放大 3 倍 |
| `Anime4K_Upscale_GAN_x4_UL/UUL.glsl` | GAN 放大 4 倍（体积最大，约 1 MB） |
| `Anime4K_Upscale_DoG_x2.glsl` | 高斯差分（DoG）放大 2 倍，无神经网络，开销低 |
| `Anime4K_Upscale_Original_x2.glsl` | 初代算法 |
| `Anime4K_Upscale_Deblur_DoG_x2.glsl` | 放大 2 倍 + DoG 去模糊 |
| `Anime4K_Upscale_Deblur_Original_x2.glsl` | 放大 2 倍 + 原版去模糊 |
| `Anime4K_Upscale_Denoise_CNN_x2_S/M/L/UL/VL.glsl` | 放大 2 倍 + CNN 降噪 |
| `Anime4K_Upscale_DTD_x2.glsl` | 放大 2 倍 + Darken/Thin/Deblur 三合一 |

放大类触发条件：实际放大倍率 > 1.2。

## 修复（Restore）

| 文件 | 说明 |
|---|---|
| `Anime4K_Restore_CNN_S/M/L/UL/VL.glsl` | 伪影修复 + 锐化 |
| `Anime4K_Restore_CNN_Soft_S/M/L/UL/VL.glsl` | 柔和版，自带抗锯齿，不易出硬边 |
| `Anime4K_Restore_GAN_UL.glsl` | GAN 修复，最强也最重 |
| `Anime4K_Restore_GAN_UL_R2.glsl` | 同上，第二版权重 |
| `Anime4K_Restore_GAN_UUL.glsl` | 最高档 |

## 后处理模块

| 文件 | 说明 |
|---|---|
| `Anime4K_Darken_Fast/HQ/VeryFast.glsl` | 线条加深（三档） |
| `Anime4K_Thin_Fast/HQ/VeryFast.glsl` | 线条收细（三档） |
| `Anime4K_Deblur_DoG.glsl` | DoG 去模糊 |
| `Anime4K_Deblur_Original.glsl` | 原版去模糊 |
| `Anime4K_Denoise_Bilateral_Mean.glsl` | 双边均值降噪，最快 |
| `Anime4K_Denoise_Bilateral_Median.glsl` | 双边中值降噪，保边 |
| `Anime4K_Denoise_Bilateral_Mode.glsl` | 双边众数降噪，最强 |

## 一体包与 3D 专用

| 文件 | 说明 |
|---|---|
| `Anime4K_AIO_optQ.glsl` | 全功能整合（锐化 + 2/4 倍放大），画质/性能均衡，**新手上手首选** |
| `Anime4K_3DGraphics_Upscale_x2_US.glsl` | 3D 游戏画面放大 2 倍 |
| `Anime4K_3DGraphics_AA_Upscale_x2_US.glsl` | 同上 + 抗锯齿 |

## 常用组合

1080p 动画 → 4K（吃力但可用）：

```
--glsl-shaders="~~/shaders/Anime4K/Anime4K_Clamp_Highlights.glsl;~~/shaders/Anime4K/Anime4K_Upscale_CNN_x2_M.glsl"
```

720p 老番修复：

```
--glsl-shaders="~~/shaders/Anime4K/Anime4K_Clamp_Highlights.glsl;~~/shaders/Anime4K/Anime4K_Upscale_Denoise_CNN_x2_S.glsl;~~/shaders/Anime4K/Anime4K_Thin_Fast.glsl;~~/shaders/Anime4K/Anime4K_Darken_Fast.glsl"
```

一站式：

```
--glsl-shaders="~~/shaders/Anime4K/Anime4K_Clamp_Highlights.glsl;~~/shaders/Anime4K/Anime4K_AIO_optQ.glsl"
```

`_UL`/`_UUL`/`GAN_x4` 在 4K 输出下不具备实时能力。
