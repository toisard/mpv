# ESRGAN — Real-ESRGAN 超分（SRVGGNet 架构）

**体积最大、开销最高**的一组。全部为 MAIN 阶段，多数放大 2 倍、触发倍率 > 1.2。
初次加载需要预编译，**mpv 会冻结十秒以上**（有些模型接近半分钟）。

上游只收录 SRVGGNet 架构（实时性相对可接受的那类），完整 ESRGAN 不在其中。

## 动画专用（放大 2 倍）

| 文件 | 说明 |
|---|---|
| `the_database_AnimeJaNaiV2L1_x2.glsl` | AnimeJaNai v2，线条清晰、伪影少 |
| `the_database_AnimeJaNaiV3L1_HD_x2.glsl` | v3 HD 版，更锐 |
| `the_database_AnimeJaNaiV3L1_sharp_HD_x2.glsl` | v3 锐化版，出片最“利”，也最容易过冲 |
| `W2xEX_AnimeVideo_Mini_x2.glsl` | W2xEX 精简版，开销相对最低 |
| `W2xEX_AnimeVideo_MiniV1d5_x2.glsl` | 精简版 v1.5 |
| `W2xEX_AnimeVideo_MiniV1d7_x2.glsl` | 精简版 v1.7 |
| `W2xEX_AnimeVideo_MiniV1d8_x2.glsl` | 精简版 v1.8 |
| `Zarxrax_DigitalFlim_SUC_x2.glsl` | 数字动画修复 + 放大 2 倍 |

## 通用/修复

| 文件 | 说明 |
|---|---|
| `W2xEX_Omni_MiniV2_x2.glsl` | 通用题材放大 2 倍（非动画专用） |
| `Zarxrax_Anime1080Fixer_SUC_x1.glsl` | **不放大**，只修复 1080p 动画的压缩伪影 |
| `Zarxrax_HurrDeblur_SUC_x1.glsl` | 只去模糊，不放大 |

带 `_x1` 的两个适合 1080p 片源直接播放：不改变分辨率，只做修复。

## 实时性

| 输出分辨率 | 结论 |
|---|---|
| 1080p | `Mini` 系列勉强可实时 |
| 4K | **不可用**，即使 `Mini` 也远不及 |

这类滤镜真正的用途是截图、离线重编码、以及“不在乎掉帧、只要画质”的场合。

```
--glsl-shaders="~~/shaders/ESRGAN/W2xEX_AnimeVideo_Mini_x2.glsl"
```

如果只想试一次看效果，建议用 `Zarxrax_Anime1080Fixer_SUC_x1`（不放大，开销最低）。
