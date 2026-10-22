### mpv + VapourSynth 插帧：open-svpflow MQ（GPU，SDR 专用）
### 依赖：vapoursynth/Lib/site-packages/vapoursynth/plugins/svpflow1_vs.dll
###       vapoursynth/Lib/site-packages/vapoursynth/plugins/svpflow2_vs.dll
### 注意：SVPFlow 会强制转成 8-bit YUV420P8，不适合 HDR / 10-bit 片源

import os
import vapoursynth as vs

core = vs.core
core.num_threads = max(1, min(8, os.cpu_count() or 4))

TARGET_FPS = 60
GPU = 1  # OpenCL 不可用时自动回退到 0（纯 CPU）

_here = os.path.dirname(os.path.abspath(__file__))
_plugin_dir = os.path.normpath(
    os.path.join(
        _here,
        "..",
        "..",
        "vapoursynth",
        "Lib",
        "site-packages",
        "vapoursynth",
        "plugins",
    )
)

# 正常情况下 VS 会自动加载插件；这里只做手动兜底。
for _dll in ("svpflow1_vs.dll", "svpflow2_vs.dll"):
    _path = os.path.join(_plugin_dir, _dll)
    if os.path.isfile(_path):
        try:
            core.std.LoadPlugin(_path, altsearchpath=True)
        except vs.Error:
            pass

ANALYSE_OPT = (
    '{"block": {"w": 16, "overlap": 2}, '
    '"main": {"search": {"coarse": {"distance": -1, "trymany": true, '
    '"bad": {"sad": 2000}}}}}'
)
SMOOTH_OPT = (
    '{"rate": {"num": %d, "den": 1, "abs": true}, '
    '"algo": 13, "mask": {"area": 100}}' % TARGET_FPS
)

clip = video_in
src_fps = globals().get("container_fps", 0) or 0


def passthrough(reason):
    print("vs-interp: %s" % reason)
    clip.set_output()


def smooth(clip_in, gpu):
    super_opt = '{"pel": 1, "gpu": %d}' % gpu
    sup = core.svp1.Super(clip_in, super_opt)
    ana = core.svp1.Analyse(sup["clip"], sup["data"], clip_in, ANALYSE_OPT)
    return core.svp2.SmoothFps(
        clip_in,
        sup["clip"],
        sup["data"],
        ana["clip"],
        ana["data"],
        SMOOTH_OPT,
    )


if src_fps <= 1:
    passthrough("源帧率未知，直接输出")
elif src_fps >= TARGET_FPS * 0.9:
    passthrough("源帧率 %.3f 已接近目标帧率，直接输出" % src_fps)
else:
    try:
        clip = core.std.AssumeFPS(
            clip,
            fpsnum=int(round(src_fps * 1000)),
            fpsden=1000,
        )

        # SVPFlow 只接受 8-bit YUV420P8
        if clip.format.id != vs.YUV420P8:
            clip = core.resize.Point(
                clip, format=vs.YUV420P8, dither_type="random"
            )

        try:
            out = smooth(clip, GPU)
        except Exception as e:
            if GPU:
                print("vs-interp: GPU 模式失败，回退 CPU：%s" % e)
                out = smooth(clip, 0)
            else:
                raise

        out.set_output()
    except Exception as e:
        print("vs-interp: SVPFlow 处理失败：%s" % e)
        video_in.set_output()
