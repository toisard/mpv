# deint — 单帧反交错

处理隔行扫描（interlaced）片源。**单帧**实现：只用当前场的相邻行插值，
不依赖前一场、不改变帧率——因此比 mpv 内建的 `--deinterlace`（yadif/bwdif）
更不容易在快速运动画面出 combing（梳齿），代价是垂直分辨率恢复不如多场算法。

| 文件 | 阶段 | 说明 |
|---|---|---|
| `deint_swa.glsl` | NATIVE | SWA（Sliding Window Averaging）反交错，全色度 |
| `deint_swa_luma.glsl` | LUMA | 同上，只处理亮度平面 |
| `deint_swa_RT.glsl` | SCALED | 同上，作用于缩放后的画面。`L`(1.0 权重) `PCT`(50 混合百分比) |

## 用法

```
# 方案一：用 shader 反交错（须关闭内建反交错）
--deinterlace=no --glsl-shaders="~~/shaders/deint/deint_swa.glsl"

# 方案二：内建反交错 + shader 修补
--deinterlace=yes --glsl-shaders="~~/shaders/deint/deint_swa_RT.glsl"
```

## 选择

| 片源 | 建议 |
|---|---|
| 确实是隔行（DVD、旧电视录制） | `deint_swa` |
| 反交错后仍有残余梳齿 | 追加 `deint_swa_RT`（`PCT` 调低到 30） |
| 逐行片源 | **不要加载**，会白白损失锐度 |

判断是否为隔行：按 `i` 打开 stats，看 `Video` 行的 `interlaced` 标记，
或目视检查运动画面是否出现横向锯齿。
