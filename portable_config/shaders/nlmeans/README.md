# nlmeans — 非局部均值降噪

Non-Local Means：在画面里寻找“相似图块”做加权平均，因此能在**保留纹理**的同时
去掉随机噪声，比高斯模糊式降噪强得多，代价是算力。

变体质量与开销递增：`_fast` < `_s`/`lq` < 无后缀。

## 文件

| 文件 | 阶段 | 说明 |
|---|---|---|
| `nlmeans.glsl` | LUMA + CHROMA | 完整版（AN3223 实现），质量最好 | 
| `nlmeans_dx.glsl` | LUMA + CHROMA | 同上，**d3d11 后端的特调变体**。在 D3D11 下优先用这个 |
| `nlmeans_lq.glsl` | LUMA + CHROMA | 低质量版（低采样数），快很多 |
| `nlmeans_lq_dx.glsl` | LUMA + CHROMA | 同上，d3d11 特调 |
| `nlmeans_luma_RT.glsl` | LUMA | 只处理亮度（色噪交给 `ETC/kCCD_RT`）。`REF`(0) |
| `nlmeans_temporal.glsl` | LUMA + CHROMA | 利用前帧做参考，静态画面降噪更强 |
| `nlmeans_temporal_dx.glsl` | LUMA + CHROMA | 同上，d3d11 特调 |
| `knlm_lite_RT.glsl` | LUMA | 轻量化实现。`STR`(0.05) |
| `knlm2_RT.glsl` | LUMA | 双边 + 低频分离的实现。`S`(2) `A`(2) `H`(1.2) `WMODE`(1) `WREF`(1.0) `HFO`(0) `SIGMA_S`(3.0) `SIGMA_R`(0.1) |

## 选择建议

| 场景 | 推荐 |
|---|---|
| D3D11 下想用完整版 | `nlmeans_dx` |
| 4K 实时、只要压噪点 | `knlm_lite_RT`（`STR=0.05`） |
| 动画（大面积平坦） | `knlm2_RT` |
| 老片、噪点极重 | `nlmeans_temporal_dx` |

## 重要：降噪强度与位置

- `nlmeans` 系列**不要放在放大之后**，应在链路最前面处理源噪声，
  否则会把放大算法“编造”出来的细节当成噪声抹掉
- `STR` / `SIGMA_R` 过大时画面会出现“油画感”，尤其动画
- 与 `Deband/` 组合时，先降噪再去色带（噪声会干扰色带判定）

```
--glsl-shaders="~~/shaders/nlmeans/knlm_lite_RT.glsl" --glsl-shader-opts=STR=0.05
```
