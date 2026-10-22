# WarpSharp — 线条粗细调节

通过沿边缘法线方向重新采样来“推”像素位置：向外推 = 线条变粗，向内收 = 变细。
视觉上等效于锐化或模糊，但只作用在边缘，不会影响平坦区域。

全部 LUMA 阶段，主要面向 2D 动画的线条处理。开销低。

| 文件 | 说明 |
|---|---|
| `aWarpSharp2_RT.glsl` | 经典 aWarpSharp2。`STR`(4.0 强度，正值加粗/负值收细) `ET`(128.0 边缘阈值) `BP`(2 模糊半径) |
| `aWarpSharp3_RT.glsl` | 新版，用 Scharr 算子做方向判断，横纵可分别控制。`STR_H`(4.0) `STR_V`(4.0) `ET`(128.0) `BP`(2) |
| `kwarpline_RT.glsl` | 针对线条特化的实现。`STR`(5.0) `ET`(128.0) `BP`(3) |

## 调参

- `STR` 为负值时线条收细，适合“线条太糊、边缘发毛”的片源
- `STR` 为正值时线条加粗，适合“线条太细、放大后断裂”的片源
- `ET` 是边缘判定阈值：调低会把噪点也当边缘处理，调高只处理强边缘
- `BP` 影响生效范围，动画建议 2–3，实景 1–2

```
--glsl-shaders="~~/shaders/WarpSharp/aWarpSharp2_RT.glsl" --glsl-shader-opts=STR=-2
```

## 与其它滤镜的顺序

`WarpSharp` 应放在**放大之后**、`Darken`/`Thin` 之前：

```
Anime4K_Upscale → WarpSharp → Anime4K_Thin → Anime4K_Darken
```

顺序错了会出现线条断裂或“鬼影”。
