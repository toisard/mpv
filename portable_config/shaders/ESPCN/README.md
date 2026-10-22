# ESPCN — 端侧超分（古典 CNN）

ESPCN（Efficient Sub-Pixel CNN）是较早的轻量超分网络。
本目录为 `Lornatang` 的 T91 训练集版本，LUMA 阶段、固定倍率放大。

**重要**：这些是大型计算着色器，**首次加载需要预编译**，mpv 会短暂冻结
（视倍率 2–10 秒），之后才进入播放。

| 文件 | 倍率 | 触发条件（实际放大 >） |
|---|---|---|
| `Lornatang_espcn_T91_x2.glsl` | 2x | 1.2 |
| `Lornatang_espcn_T91_x3.glsl` | 3x | 2.2 |
| `Lornatang_espcn_T91_x4.glsl` | 4x | 3.2 |

## 评价

- 优点是模型小、没有振铃、观感“干净”
- 缺点是**细节恢复能力明显弱于 FSRCNNX / Anime4K**，偏软
- 1080p→4K 实时性接近上限；4x 档基本不具备实时能力

## 建议

只适合“画面不糊但缺乏锐度”的片源。追求细节请用：
`FSRCNNX/`、`Anime4K/`、`CuNNy/`。

```
--glsl-shaders="~~/shaders/ESPCN/Lornatang_espcn_T91_x2.glsl"
```
