# CRT — 显像管电视模拟

| 文件 | 阶段 | 说明 |
|---|---|---|
| `crt-lottes.glsl` | MAIN | Timothy Lottes 的 CRT 模拟：扫描线、荫罩、光晕、模糊 |

开销很低，4K 下可用。适合老游戏、复古片源、怀旧风。

参数（`--glsl-shader-opts`）：

| 参数 | 默认 | 含义 |
|---|---|---|
| `SCANLINE_WEIGHT` | 6 | 扫描线强度（0 关闭） |
| `SCANLINE_GAP_BURN` | 0.12 | 扫描线间隙的衰减 |
| `CURVATURE` | 0.0 | 屏幕曲率（0.1 已很明显） |
| `MASK_STRENGTH` | 0.3 | 荫罩掩码强度 |
| `GAMMA` | 2.4 | 模拟伽马 |
| `BLOOM` | 1.5 | 光晕 |
| `BRIGHTNESS_BOOST` | 1.5 | 亮度补偿 |

```
--glsl-shaders="~~/shaders/CRT/crt-lottes.glsl" --glsl-shader-opts=CURVATURE=0.05
```

`input.conf` 里 `1` 键已绑定该滤镜。

注意：这是**破坏性**滤镜。用于 HDR 片源或需要正确色彩的场景时不要加载。
