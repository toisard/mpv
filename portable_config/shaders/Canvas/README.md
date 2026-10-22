# Canvas — 画布/几何工具集合

非族目录。画面变形、裁切、特效与演示用的着色器。除了三个 `_FX` 演示滤镜，
其余开销都极低，4K 无压力。

## 几何与画面适配

| 文件 | 阶段 | 说明 |
|---|---|---|
| `box_crop_RT.glsl` | OUTPUT | 按像素裁掉每一边。参数 `WT/WB/HL/HR` |
| `box_pad_ada.glsl` | MAIN | 自适应填充黑边。**须配 `--keepaspect=no`** |
| `flip_RT.glsl` | MAINPRESUB | 翻转（`FLIP`=1 水平 / 2 垂直 / 3 全翻转） |
| `rotate_RT.glsl` | MAINPRESUB | 旋转任意角度（`ROT`，`FIT` 是否自动适配尺寸） |
| `zoom_RT.glsl` | MAINPRESUB | 变焦（`Z`；负值缩小） |
| `pan_RT.glsl` | MAINPRESUB | 平移（`X`/`Y`，相对值） |
| `keystone_adjust_RT.glsl` | OUTPUT | 梯形校正，四角独立坐标 `TLX/TLY/…/BRY`，`ALGO` 选插值方式 |
| `kNLS_RT.glsl` | SCALED | 非线性拉伸（去黑边用）。**须配 `--keepaspect=no`**。`MODE`/`CTP`/`STR` |
| `NLS_RT.glsl` | MAINPRESUB | 双向非线性拉伸，参数比 `kNLS` 多（`HorizontalStretch`/`VerticalStretch`/`CropAmount`/`BarsAmount`/`CenterProtect`） |

`kNLS` / `NLS` 用于把 21:9 片源铺满 16:9 屏：中心保持不变、边缘拉伸，
比直接 `--keepaspect=no` 变形自然。

## 影调与特效

| 文件 | 阶段 | 说明 |
|---|---|---|
| `AMD_FidelityFX_Lens_RT.glsl` | MAIN | FidelityFX Lens：色差 `CA` + 暗角 `VIG` + 胶片颗粒 `GRAIN_S`/`GRAIN_A` |
| `ASCII_art.glsl` | MAIN | 伪 ASCII 艺术化（`COLOR`/`BKS`/`ALPHA`） |
| `rotateR_FX_RT.glsl` | OUTPUT | 旋转动效（`STEP`/`SPEED`/`NUM`/`D`/`BZ`/`ZOOM`） |
| `MandelbrotSet_lite_FX_RT.glsl` | OUTPUT | 曼德博集合动画（`SPD`） |
| `MandelbrotSet_p3d_FX_RT.glsl` | OUTPUT | 同上，带 3D 视角预设（`PRESET`/`SMTH`） |
| `Seascape_FX_RT.glsl` | OUTPUT | 海景动画（`SPD`/`MX`/`MY`/`MIX`） |

三个 `_FX` 是纯演示用途：**在只有音频播放时它们不会动**，需要外部脚本驱动时间。

## 用法

```
# 21:9 片源铺满 16:9
--keepaspect=no --glsl-shaders="~~/shaders/Canvas/kNLS_RT.glsl"

# 去掉上下共 140 行（如录屏自带的工具条）
--glsl-shaders="~~/shaders/Canvas/box_crop_RT.glsl" --glsl-shader-opts=WT=0
```
