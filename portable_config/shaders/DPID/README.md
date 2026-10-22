# DPID — 细节保留型降采样

DPID = Rapid, Detail-Preserving Image Downscaling。
在缩小画面时按局部细节密度动态加权，尽量保住高频纹理（毛发、织物、文字）。

MAIN 阶段，缩小到窗口/输出尺寸，开销中等。上游提醒：效果未必胜过
`--dscale=bicubic --correct-downscaling=no` 这种简单粗暴的方案，建议 A/B 对比。

| 文件 | 说明 |
|---|---|
| `DPID_RT.glsl` | 完整版。参数 `LBD`（lambda，细节权重，默认 1.0）。越大越保细节，也越容易产生局部振铃 |
| `DPID_lite_RT.glsl` | 简化版（Magpie 移植），开销更低，参数同为 `LBD` |

## 适用场景

- **4K 片源在 1080p 屏播放**：比常规缩放的纹理保留明显更好
- 需要缩小又不想损失细节的录屏/截图
- 不适合：动画（大面积平坦色块，DPID 的加权没有意义）

```
--glsl-shaders="~~/shaders/DPID/DPID_RT.glsl" --glsl-shader-opts=LBD=1.5
```

注意：使用 DPID 时应把 `--dscale` 设为轻量算法，否则等于缩小两次。
两者顺序是 `--dscale` 先执行，DPID 在 MAIN 阶段再做一次细节加权。
