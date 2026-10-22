# SSim — 结构相似度导向的缩放优化

对 mpv 内建缩放算法的“后校正”：用 SSIM（结构相似度）指标去修正缩放造成的结构损失。

**上游警告**：这类滤镜在数学上与 mpv 的内部缩放器配对推导而来，
**只适合与 mpv 自带缩放配合，不适合与其它用户着色器叠加**，
否则会出现双重处理。

| 文件 | 阶段 | 说明 |
|---|---|---|
| `SSimDownscaler_RT.glsl` | POSTKERNEL | 缩小优化，**只能配 `--dscale`**。参数 `THR`（0.0 阈值）`DEBUG` |
| `SSimSuperRes_RT.glsl` | POSTKERNEL | 放大优化，**只能配 `--scale`**。参数 `THR`（0.1 阈值）`DEBUG` |

## 用法

```
# 放大：让 --scale 的结果更接近理想结构
--scale=lanczos --glsl-shaders="~~/shaders/SSim/SSimSuperRes_RT.glsl"

# 缩小：让 --dscale 少损失细节
--dscale=lanczos --glsl-shaders="~~/shaders/SSim/SSimDownscaler_RT.glsl"
```

## 说明

- `THR` 越小越激进，0.1 是常用起点；调过头会让画面发脆、出现振铃
- 开销很低，4K 可用
- **不要**同时用 `--correct-downscaling=yes` 与 `SSimDownscaler`，二者目的重叠

这两个属于“微调”类滤镜：提升幅度不如换缩放算法明显，但几乎没有代价。
