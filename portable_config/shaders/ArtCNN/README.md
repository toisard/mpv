# ArtCNN — 2D 动画超分（C4F 系列）

仅适合 2D 动画。上游 ArtCNN 的 GLSL 实现，LUMA 阶段放大 2 倍，触发倍率 > 1.2。

## 命名解析

```
ArtCNN[_Legacy|_v0]_C4F<位宽>[_DS|_DN][_CMP|_RGB|_YCbCr|_Chroma]
```

| 片段 | 含义 |
|---|---|
| `C4F8` / `C4F16` / `C4F32` | 每层通道数 4、位深 8/16/32；质量 `C4F8 < C4F16 < C4F32`，开销相反 |
| `_DS` | 带降噪，结果偏锐利 |
| `_DN` | 带降噪 |
| `_Legacy` / `_v0` | 旧版本（v1.4.1 / v0） |
| `_CMP` | 计算着色器变体（对后端敏感，D3D11 下若异常请改用非 `_CMP` 版本） |
| `_RGB` | 在 MAIN（RGB）阶段工作 |
| `_YCbCr` / `_Chroma` | 色度还原 |

## 文件

| 文件 | 说明 | 实时性 |
|---|---|---|
| `ArtCNN_C4F16.glsl` | 现行主力，画质/开销平衡 | 1080p 可 |
| `ArtCNN_C4F16_DN.glsl` | 同上 + 降噪 | 1080p 可 |
| `ArtCNN_C4F16_DS.glsl` | 同上 + 降噪偏锐 | 1080p 可 |
| `ArtCNN_C4F32.glsl` | 高画质档 | 1080p 吃力 |
| `ArtCNN_C4F32_DN.glsl` | 高画质 + 降噪 | 吃力 |
| `ArtCNN_C4F32_DS.glsl` | 高画质 + 降噪偏锐 | 吃力 |
| `ArtCNN_Legacy_C4F16_RGB.glsl` | 旧版 C4F16，MAIN 阶段放大 | 可 |
| `ArtCNN_Legacy_C4F16_YCbCr.glsl` | 旧版，色度还原 | 低开销 |
| `ArtCNN_Legacy_C4F16_DS_YCbCr.glsl` | 旧版，色度还原 + 降噪 | 低开销 |
| `ArtCNN_v0_C4F8.glsl` | 最老版本，开销最低 | 4K 可试 |
| `ArtCNN_v0_C4F8_DS.glsl` | v0 + 降噪偏锐 | 低 |
| `ArtCNN_v0_C4F8_CMP.glsl` | v0 计算着色器变体 | 低 |
| `ArtCNN_v0_C4F8_DS_CMP.glsl` | v0 + 降噪，计算着色器 | 低 |

> 旧版 `ArtCNN_Legacy_C4F32_{RGB,YCbCr,DS_YCbCr,Chroma}.glsl` 已在本机实测中
> 因 D3D11 常量缓冲超限而移除，见上级 `README.md`。

## 建议

- 动画 1080p→4K：`ArtCNN_C4F16`（更省）或 `ArtCNN_C4F32`（更好看）
- 片源有噪点：加 `_DN`
- 想省算力：`ArtCNN_v0_C4F8`
