# EDI — 边缘导向插值

非族目录：把基于边缘方向判断的插值/放大算法归在这里。两大流派：

- **神经网络派**：`nnedi3`（10 个变体）
- **传统数学派**：`DCCI`、`NEDI`

全部放大 2 倍、触发倍率 > 1.2。

## nnedi3

| 文件 | 说明 |
|---|---|
| `nnedi3_nns16_win8x4.glsl` | 最小网络（16 神经元），最快 |
| `nnedi3_nns16_win8x6.glsl` | 16 神经元，窗口 8x6 |
| `nnedi3_nns32_win8x4.glsl` / `_win8x6` | 32 神经元 |
| `nnedi3_nns64_win8x4.glsl` / `_win8x6` | 64 神经元 |
| `nnedi3_nns128_win8x4.glsl` / `_win8x6` | 128 神经元 |
| `nnedi3_nns256_win8x4.glsl` / `_win8x6` | 256 神经元，最高质量 |

- `nns` 数字 = 神经元数量，质量与开销同向递增
- `win8x4` / `win8x6` = 内部窗口尺寸，`8x6` 略好但更慢
- 全部 LUMA 阶段，只放大亮度（色度交给 mpv 的 `--cscale`）

`nnedi3` 的强项是**单帧内的斜线/曲线重建**，对动画线条和实景边缘都有效，
但会产生一定“油画感”，不适合纹理密集的实景。

## 传统算法

| 文件 | 阶段 | 说明 |
|---|---|---|
| `DCCI_RT.glsl` | MAIN | 方向性立方卷积插值（全色度）。参数 `T`(1.15 阈值) `K`(5.0 强度) |
| `DCCI_luma_RT.glsl` | LUMA | 同上，只处理亮度，开销更低 |
| `NEDI_Fast_luma_RT.glsl` | LUMA | 快速 NEDI。参数 `THR`(5000) `CSTR`(2) `C_A`(2) `MV`(8.0) |
| `NEDI_MPDN_luma.glsl` | LUMA | MPDN 版 NEDI，对角线处理更好 |

## 建议

| 场景 | 推荐 |
|---|---|
| 动画 720p→1080p | `nnedi3_nns32_win8x4` |
| 实景但想保留自然感 | `DCCI_luma_RT` |
| 只要最低开销 | `NEDI_Fast_luma_RT` |
| 4K 输出 | 全部吃力，优先考虑 `AMD/AMD_FSR1_*` |

```
--glsl-shaders="~~/shaders/EDI/nnedi3_nns32_win8x4.glsl"
```

`nnedi3` 只放大亮度，务必让 `--cscale` 用较好的算法（如 `bicubic` 以上），
否则色度会成为短板。
