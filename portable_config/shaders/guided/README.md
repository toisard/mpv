# guided — 引导滤波（细节增强/平滑）

何恺明的 Guided Filter（引导滤波）实现：用一幅“引导图”（这里是原图自身或亮度）
来约束滤波结果，从而在**保边**的前提下做细节增强或平滑。

开销低，4K 可用。

| 文件 | 阶段 | 说明 |
|---|---|---|
| `Fast_Guided_enh_rgb_RT.glsl` | MAIN | 细节增强（全色度）。`RAD`(2 半径) `EPS`(0.004 正则) `SUBSAM`(2 降采样因子) `STR`(0.5 强度) |
| `Fast_Guided_enh_luma_RT.glsl` | LUMA | 同上，只处理亮度 |
| `Fast_Guided_smth_rgb_RT.glsl` | MAIN | 细节平滑，参数同上 |
| `Fast_Guided_smth_luma_RT.glsl` | LUMA | 同上，只处理亮度 |
| `Fast_Guided_smth_lite.glsl` | LUMA + RGB | 简化版（AN3223 版），无运行时参数 |

## 参数要点

| 参数 | 作用 |
|---|---|
| `RAD` | 滤波半径，越大影响的纹理尺度越大 |
| `EPS` | 正则化项。**增大 → 越平滑**，减小 → 越锐 |
| `SUBSAM` | 内部降采样，越大越快但精度越低 |
| `STR` | 增强/平滑的最终强度 |

## 用法

```
# 轻量“清晰度”提升（比 USM 更不容易出白边）
--glsl-shaders="~~/shaders/guided/Fast_Guided_enh_luma_RT.glsl" --glsl-shader-opts=STR=0.6

# 降噪（保边）
--glsl-shaders="~~/shaders/guided/Fast_Guided_smth_luma_RT.glsl" --glsl-shader-opts=EPS=0.02
```

## 对比

| 与谁比 | 结论 |
|---|---|
| `USM/unsharp_*` | 引导滤波不会在边缘产生白边，但细节提升幅度更小 |
| `ETC/kBFDN_RT` | 都保边；`kBFDN` 是双边滤波，`guided` 更稳定、更快 |
| `nlmeans/` | `nlmeans` 降噪更强，但会抹纹理，也更慢 |

想要“自然、安全”的微调就选这一组。
