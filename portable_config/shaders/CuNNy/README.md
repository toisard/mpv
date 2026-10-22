# CuNNy — 2D 动漫超分

仅适合 2D 动漫。LUMA 阶段放大 2 倍，触发倍率 > 1.2。
基于紧凑 CNN，开销明显低于 Anime4K/ArtCNN 的高档位。

## 命名解析

```
CuNNy_<规模>_<DS|SOFT>[_vk].glsl
```

| 片段 | 含义 |
|---|---|
| 规模 | 质量与开销递增：`veryfast` < `faster` < `fast` < `2x12` < `3x12` < `4x12` < `4x16` < `4x24` < `4x32` < `8x32` |
| `_DS` | 带降噪 |
| `_SOFT` | 自带抗锯齿，边缘更柔和，不易出硬边 |
| `_vk` | **须使用 vulkan 后端**（上游定义），已按本机 D3D11 配置移除 |

## 文件（19 个）

| 文件 | 说明 | 开销 |
|---|---|---|
| `CuNNy_veryfast_SOFT.glsl` | 最快档 + 抗锯齿 | 极低 |
| `CuNNy_faster_DS.glsl` / `CuNNy_faster_SOFT.glsl` | 次快档 | 低 |
| `CuNNy_fast_DS.glsl` / `CuNNy_fast_SOFT.glsl` | 快档 | 低 |
| `CuNNy_2x12_DS.glsl` / `CuNNy_2x12_SOFT.glsl` | 起步画质档 | 中 |
| `CuNNy_3x12_DS.glsl` / `CuNNy_3x12_SOFT.glsl` | | 中 |
| `CuNNy_4x12_DS.glsl` / `CuNNy_4x12_SOFT.glsl` | | 中高 |
| `CuNNy_4x16_DS.glsl` / `CuNNy_4x16_SOFT.glsl` | | 高 |
| `CuNNy_4x24_DS.glsl` / `CuNNy_4x24_SOFT.glsl` | | 高 |
| `CuNNy_4x32_DS.glsl` / `CuNNy_4x32_SOFT.glsl` | | 很高 |
| `CuNNy_8x32_DS.glsl` | 最大档（仅 DS） | 最高 |

文件体积从 ~30 KB（veryfast）到 ~1 MB（8x32），首次加载的预编译等待时间同比例增长。

## 建议

- 想“几乎没有代价地”让动画锐一点：`CuNNy_veryfast_SOFT` 或 `CuNNy_fast_SOFT`
- 1080p 动画 → 4K 且要实时：`CuNNy_2x12_SOFT` 是上限，再往上会掉帧
- 片源有噪点：选 `_DS`
- 片源线条已有明显锯齿：选 `_SOFT`

```
--glsl-shaders="~~/shaders/CuNNy/CuNNy_fast_SOFT.glsl"
```
