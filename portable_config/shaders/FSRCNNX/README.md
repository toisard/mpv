# FSRCNNX — 经典超分（SRCNN 简化版）

老牌、稳定、适用范围广的超分算法。LUMA 阶段，触发倍率 > 1.2。
本机 4K 输出下，`_8_0_4_1` 勉强可实时，`_16_0_4_1` 明显吃力。

## 命名解析

```
FSRCNNX_x<倍率>_<特征图>_0_4_1[_distort|_LineArt|_anime_distort].glsl
```

| 片段 | 含义 |
|---|---|
| `x1` | **不放大**，只做修复/锐化（在原生分辨率上工作） |
| `x2` | 放大 2 倍 |
| `8` / `16` / `56` | 特征图数量，质量与开销递增：`8 < 16 < 56` |
| `_distort` | 针对有压缩失真/软化的片源训练的变体 |
| `_LineArt` | 2D 动画线条特调 |
| `_anime_distort` | 动画 + 失真双重特调 |

## 文件

| 文件 | 说明 | 实时性 |
|---|---|---|
| `FSRCNNX_x2_8_0_4_1.glsl` | 最常用的入门档，性价比最高 | 1080p 可，4K 勉强 |
| `FSRCNNX_x2_8_0_4_1_LineArt.glsl` | 动画线条版 | 同上 |
| `FSRCNNX_x2_16_0_4_1.glsl` | 画质提升明显，开销约 2.5 倍 | 1080p 吃力 |
| `FSRCNNX_x2_16_0_4_1_distort.glsl` | 压缩失真片源（老番、低码率） | 吃力 |
| `FSRCNNX_x2_16_0_4_1_anime_distort.glsl` | 动画 + 失真 | 吃力 |
| `FSRCNNX_x1_16_0_4_1_distort.glsl` | 不放大，只修复模糊/失真 | 可 |
| `FSRCNNX_x1_16_0_4_1_anime_distort.glsl` | 同上，动画向 | 可 |

`x1` 两个非常实用：1080p 片源在 4K 屏播放时，用它们做修复而把缩放交给
`AMD/AMD_FSR1_*`，比直接上 `x2` 省得多。

## 建议

| 场景 | 推荐 |
|---|---|
| 720p/1080p 实景 → 1080p 屏 | `FSRCNNX_x2_8_0_4_1` |
| 1080p 老片修复（不放大） | `FSRCNNX_x1_16_0_4_1_distort` |
| 动画 | 交给 `Anime4K/`、`ArtCNN/`，效果更好 |
| 4K 输出 | 用 `x1` 修复 + `AMD_FSR1` 缩放 |

```
--glsl-shaders="~~/shaders/FSRCNNX/FSRCNNX_x2_8_0_4_1.glsl"
```

> 更大号的 `FSRCNNX_x2_56_16_4_1.glsl` 已因 D3D11 常量缓冲超限移除，见上级 `README.md`。
