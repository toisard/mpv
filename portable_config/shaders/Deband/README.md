# Deband — 去色带

非族目录，收纳各家去色带（banding）算法。开销都很低，4K 实时可用。

动画/低码率流媒体的天空、暗部渐变最容易出色带，这类滤镜是该场景下**性价比最高**的一档。

## 两类用法

| 类型 | 阶段 | 适合 |
|---|---|---|
| 源去色带（`hdeband`、`kgradfun_RT`） | LUMA / CHROMA / RGB 预处理 | 片源本身就有色带，在缩放前处理 |
| 后处理去色带（`*_rgb_RT`） | MAIN | 缩放之后在最终画面上补救 |

两者可以叠加：源去色带处理大块渐变，后处理修补残留。

## 文件

| 文件 | 阶段 | 说明 |
|---|---|---|
| `hdeband.glsl` | LUMA/CHROMA/RGB | 源去色带（`f3kdb` 思路的高质量实现），无参数 |
| `hdeband_rgb_RT.glsl` | MAIN | 后处理版。参数 `S`(0) `SI`(50) `SR`(0) `SW`(5) `RADIUS`(16) `SPARSITY`(2) `DIRECTIONS`(8) `TOLERANCE`(0) |
| `kgradfun_RT.glsl` | LUMA/CHROMA/RGB | 源去色带（gradfun 思路），开销最低。参数 `STR`(1.2) `RAD`(16) `DITHER`(1.0) |
| `neo_f3kdb_luma_RT.glsl` | LUMA | 亮度去色带，`f3kdb` 参数体系。`RANGE`(15) `GRAIN`(0) `GRAD` `THR_AVG/MAX/MID`(0.015) `THR_ALL` `AB`(1.5) `AM`(0.15) |
| `neo_f3kdb_rgb_RT.glsl` | MAIN | 后处理版 `f3kdb`，参数同上 |

## 调参要点

- `THR_*` 是“判定为色带的阈值”。调大去得更狠，也更容易把真实渐变抹平；0.01–0.03 是安全区间。
- `GRAIN` 在去色带后回填细颗粒，能有效掩盖残余色带。设 `GRAIN=0` 时画面会显得“过于干净”。
- `kgradfun_RT` 的 `STR` 超过 2.0 会出现明显涂抹。

```
--glsl-shaders="~~/shaders/Deband/kgradfun_RT.glsl" --glsl-shader-opts=STR=1.5
```

推荐起点：先 `neo_f3kdb_luma_RT`（`GRAIN=16`），不够再叠 `hdeband_rgb_RT`。
