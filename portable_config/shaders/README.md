# mpv 着色器集合

mpv 的 GLSL 用户着色器（`--glsl-shaders`），共 **35 个分类目录 / 370 个 `.glsl`**。
每个子目录内的 `README.md` 逐个说明该目录下的每个滤镜。

所有滤镜的原始出处见各文件头部注释；上游仓库与分类文档：
<https://github.com/hooke007/mpv_PlayKit/wiki/4_GLSL>

---

## 本机实测（2026-10）

| 项 | 值 |
|---|---|
| GPU | AMD Radeon RX 9070 XT（RDNA4） |
| 输出 | `vo=gpu-next` / `gpu-api=d3d11` / `gpu-context=d3d11,winvk` |
| 显示 | 4K @144 Hz HDR |

对 395 个滤镜逐个启动加载验证（`--no-config --vo=gpu-next --gpu-api=d3d11`，1280x720 输出）：

- **370 个加载正常**
- **25 个在 D3D11 下无法编译**，已移除（见下）
- 被移除的 25 个改用 `--gpu-api=vulkan --gpu-context=winvk` 复测，**全部正常**

### 结论：本 pack 没有「A 卡专用不可用」的滤镜

失败原因全部是 **D3D11 后端的常量缓冲槽位上限**：

```
Too many constant buffers in shader
error X4567: maximum cbuffer exceeded. target has 14 slots, manual bind to slot 16 failed
```

这是 `spirv-cross`（GLSL→HLSL）的硬限制，**与显卡品牌无关，N 卡走 D3D11 同样失败**。
名字带 `NV` 的目录是 NVIDIA Image Scaling 的 GLSL 移植，A 卡可以正常跑；
名字带 `DLAA` 的滤镜也与 NVIDIA DLAA 无关。

### 已移除清单（25 个）

| 文件 | 说明 |
|---|---|
| `Ani/`（整个目录，4 个） | ARTCNN 架构动画超分，全套超出 D3D11 槽位上限；同类算法请用 `ArtCNN/` |
| `ArtCNN/ArtCNN_Legacy_C4F32_{Chroma,DS_YCbCr,RGB,YCbCr}.glsl` | 旧版 C4F32；现行 `ArtCNN_C4F32*` 及 `Legacy_C4F16*` 均正常 |
| `CuNNy/*_vk.glsl`（16 个） | 上游定义 `_vk` 后缀即「须使用 vulkan 后端」，与 `gpu-api=d3d11` 天然冲突；非 `_vk` 同名变体仍在 |
| `FSRCNNX/FSRCNNX_x2_56_16_4_1.glsl` | 最大号 FSRCNNX；同族 `_8_0_4_1`、`_16_0_4_1` 仍在 |

需要时从上游 `hooke007/mpv_PlayKit` 着色器包重新获取；或把 `mpv.conf` 的
`gpu-api` 改为 `vulkan` 后即可使用。

---

## 用法

加载（多个用 `;` 分隔，顺序即处理顺序）：

```
--glsl-shaders="~~/shaders/AA/FAAA_RT.glsl"
--glsl-shaders="~~/shaders/Anime4K/Anime4K_Clamp_Highlights.glsl;~~/shaders/Anime4K/Anime4K_AIO_optQ.glsl"
```

运行时切换（`input.conf`）：

```
Alt+s change-list glsl-shaders set "~~/shaders/AMD/AMD_FSR1_RT.glsl"
Alt+d change-list glsl-shaders clr ""
```

带 `_RT` 后缀的滤镜支持运行时调参（`//!PARAM`）：

```
# 启动时指定
--glsl-shader-opts=STR=0.8
# 运行时改（键位绑定或控制台）
change-list glsl-shader-opts set STR=0.8
```

用 `i`/`2` 打开 `stats` 第二页可确认滤镜是否真的被激活
（`//!WHEN` 条件不满足时滤镜会被跳过）。

---

## 命名后缀（上游统一定义）

| 后缀 | 含义 |
|---|---|
| `_x2` `_3x` `_4x` | 固定放大倍率 |
| `_luma` | 起始阶段 LUMA（只处理亮度平面） |
| `_rgb` `_RGB` | 起始阶段 MAIN（处理 RGB） |
| `_scl` | 起始阶段 SCALED |
| `_md` `_ms` | 起始阶段 POSTKERNEL（给 `--scale` / `--dscale` 附加效果） |
| `_RT` | 支持运行时调节内部参数 |
| `_lite` | 轻量/简化版（不等于质量差） |
| `_dx` | 兼容 `d3d11` 后端的特调变体 |
| `_vk` | 必须使用 vulkan 后端 |
| `_CMP` | 计算着色器（可能只适用部分后端） |
| `_FX` | 带动态效果 |
| `_fin` | 末段（OUTPUT）处理，常用于 HDR 友好的 LUT |
| `_CC` | 对原型的色彩偏移做补偿 |

放大类滤镜普遍带触发条件 `//!WHEN OUTPUT.w LUMA.w / 1.2 >`：
**只有实际放大倍率超过阈值才会生效**，1080p 片源在 1080p 窗口下播放时不会工作。

---

## 选型建议

**先明确一点**：这些 AI 超分滤镜都是「用 shader 现算」的，不是 ONNX 推理。
在 4K 输出下，绝大多数放大类滤镜的算力需求远超实时播放能力，
**4K 屏全屏播放 1080p 片源时基本不具备可用性**，更适合 720p→1080p 或截图/离线。

按开销从低到高：

| 档位 | 代表 | 4K 实时可行性 |
|---|---|---|
| 极低 | `AMD/AMD_CAS_*`、`USM/LumaSharpen_RT`、`deband/neo_f3kdb_*`、`AA/*`、`color/*`、`Canvas/*`（几何/特效） | 可以 |
| 低 | `NV/NVSharpen_*`、`AMD/AMD_FSR1_*`、`SSim/*`、`MagicKernel/*`、`Deband/hdeband*`、`ETC/*` | 基本可以 |
| 中 | `FSRCNNX_x2_8_0_4_1`、`Anime4K/*_S/_M`、`ArtCNN_C4F16`、`CuNNy_fast*`、`RAISR/ravu_*_r2` | 1080p 可，4K 吃力 |
| 高 | `FSRCNNX_x2_16_0_4_1`、`Anime4K/*_L/_VL`、`CuNNy_4x*`、`RAISR/ravu_*_r3`、`ESPCN` | 1080p 勉强 |
| 极高 | `ESRGAN/*`、`AiUpscale_HQ*`、`ACNet/arnet_b64*`、`RAISR/ravu_*_r4` | 不建议实时 |

`ESPCN/`、`ESRGAN/`、`AiUpscale_HQ*`、`ACNet/`、`RAISR/` 体积达数百 KB 至 5 MB，
**首次加载会有数秒到数十秒的着色器预编译卡顿**（mpv 会短暂无响应），之后才进入播放。

**动画片**优先 `Anime4K/`、`ArtCNN/`、`CuNNy/`；
**实景**优先 `FSRCNNX/`、`AiUpscale/*_Photo*`、`RAISR/`、`NV/NVScaler*`。
