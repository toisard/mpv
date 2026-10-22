# ACNet — 2D 动画超分/降噪

仅适合 2D 动画。两组架构：

- **ACNet / acnet3**（CNN）：`ACNet_HDN_RT`、`acnet3_gan`、`acnet3_hdn_RT`
- **ARNet**（ResNet）：`arnet_b4/b8/b16/b24/b32/b48/b64` × `hdn` / `le`

全部为 LUMA 阶段、固定放大 2 倍、触发条件为实际放大倍率 > 1.2。

## 变体含义

| 标记 | 含义 |
|---|---|
| `hdn` | 带降噪（denoise），适合噪点/压缩痕迹重的片源 |
| `le` | 非降噪变体，保留纹理与线条（上游 wiki 未收录，按其与 `hdn` 成对出现推断） |
| `gan` | 细节增强（GAN 训练），更锐利，也更容易产生振铃 |
| `b4…b64` | 网络宽度，数字越大质量越高、开销越大：`b4 < b8 < b16 < b24 < b32 < b48 < b64` |

`ACNet_HDN_RT` 有 `HDN` 参数可切换降噪强度分支。

## 文件与开销

| 文件 | 大小 | 建议 |
|---|---|---|
| `arnet_b4_hdn.glsl` / `arnet_b4_le.glsl` | ~130 KB | 4K 屏实时唯一勉强可试的一档 |
| `arnet_b8_*` | ~200 KB | 1080p 尚可 |
| `arnet_b16_*` | ~330 KB | 1080p 吃力 |
| `arnet_b24_*` / `arnet_b32_*` | 0.5–0.8 MB | 不实时 |
| `arnet_b48_*` / `arnet_b64_*` | 1.2–1.6 MB | 不实时 |
| `acnet3_gan.glsl` / `acnet3_hdn_RT.glsl` | ~1.4 MB | 不实时 |
| `ACNet_HDN_RT.glsl` | ~1.4 MB | 不实时 |

首次加载需要预编译，体积越大卡顿越久（b64 级别可达 10 秒以上）。

## 用法

```
--glsl-shaders="~~/shaders/ACNet/arnet_b8_hdn.glsl"
```

动画片降噪推荐 `hdn`；画质已经干净、只想放大时用 `le`，避免降噪糊掉线条。
