# MagicKernel — 魔术核重采样

一种基于解析核的重采样算法，支持**任意倍率放大与缩小**（不像多数 shader 只能整数倍）。
除了 FSRCNNX 那类 AI 超分，它在通用重采样里通常好于 `lanczos3`。

MAIN 阶段，开销低，4K 可用。无运行时参数。

| 文件 | 说明 |
|---|---|
| `Magic_Kernel_Classic.glsl` | 2011 年初版算法，最柔和 |
| `Magic_Kernel_Sharp2013.glsl` | 2013 锐化版，边缘更硬 |
| `Magic_Kernel_Sharp2021.glsl` | 2021 锐化版，当前推荐（锐度与振铃平衡最好） |
| `Magic_Kernel_Sharp2021_lut.glsl` | 同上的预计算查表加速版，**优先用这个** |

## 用法

MagicKernel 工作在 MAIN 阶段、作用于“缩放前”的画面，因此需要把 mpv 自身的
缩放降级，避免重复处理：

```
--scale=bilinear --glsl-shaders="~~/shaders/MagicKernel/Magic_Kernel_Sharp2021_lut.glsl"
```

## 评价

| 对比对象 | 结论 |
|---|---|
| `--scale=lanczos` | MagicKernel 边缘更干净、环形伪影更少 |
| `FSRCNNX_x2_8_0_4_1` | 细节恢复不如 FSRCNNX，但开销低一个数量级 |
| `AMD_FSR1` | 风格接近；FSR1 更锐，MagicKernel 更自然 |

适合“不想上 AI 超分，但嫌弃 lanczos 糊”的日常场景。
