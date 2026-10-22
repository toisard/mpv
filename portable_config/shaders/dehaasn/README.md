# dehaasn — 预缩小去混叠

名字来自“反哈斯”（de-Haas）：某位核心开发者认为这类算法没有意义，因此得名。
实际作用是——**源分辨率远大于输出分辨率时**，先对亮度和色度做一次带抗混叠的预缩小，
避免直接让 `--dscale` 处理产生摩尔纹与锯齿。

**只在“片源尺寸远大于输出尺寸”时使用**（例如 4K 片源在 1080p 屏播放）。
片源 ≤ 输出分辨率时不要加载，纯粹浪费算力。

| 文件 | 阶段 | 说明 |
|---|---|---|
| `dehaasn.glsl` | LUMA / CHROMA | 预缩小亮度与色度平面，无参数，最直接 |
| `dehaasn_ads_luma_RT.glsl` | LUMA | 特殊用途：用于**两次整数倍放大之间**（通用）。`VAL1`(1.2) `VAL2`(2) |
| `dehaasn_ads_rgb_RT.glsl` | MAIN | 同上，RGB 版本 |

## 用法

```
# 4K 片源 → 1080p 屏
--glsl-shaders="~~/shaders/dehaasn/dehaasn.glsl"
```

## 对比

| 方案 | 效果 |
|---|---|
| `dehaasn.glsl` | 结构保留更好，摩尔纹明显减少 |
| `--dscale=lanczos` | 更锐，但高频内容容易出摩尔纹 |
| `DPID/DPID_RT` | 更偏“保细节”，抗混叠弱于 dehaasn |

`dehaasn` 之后仍会走 `--dscale`，所以 `--dscale` 建议用较轻的算法（`bicubic` 即可），
不要两层都上重算法。

顺序要求：`dehaasn` 必须在缩放链路的**最前面**。
