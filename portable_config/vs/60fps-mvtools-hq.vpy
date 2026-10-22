### mpv + VapourSynth 插帧：MVTools HQ
### 适合 1080p 高画质，CPU 占用明显高于 MQ
### 依赖：vapoursynth/Lib/site-packages/vapoursynth/plugins/mvtools.dll

import os
import vapoursynth as vs

core = vs.core
core.num_threads = max(1, min(8, os.cpu_count() or 4))

TARGET_FPS = 60
clip = video_in
src_fps = globals().get("container_fps", 0) or 0


def passthrough(reason):
    print("vs-interp: %s" % reason)
    clip.set_output()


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

        sup = core.mv.Super(clip, pel=2, hpad=8, vpad=8, chroma=True, sharp=2)
        bv = core.mv.Analyse(
            sup,
            isb=True,
            blksize=8,
            search=4,
            searchparam=2,
            chroma=True,
            overlap=4,
        )
        fv = core.mv.Analyse(
            sup,
            isb=False,
            blksize=8,
            search=4,
            searchparam=2,
            chroma=True,
            overlap=4,
        )

        clip = core.mv.BlockFPS(clip, sup, bv, fv, num=TARGET_FPS, den=1)
        clip.set_output()
    except Exception as e:
        print("vs-interp: MVTools 处理失败：%s" % e)
        video_in.set_output()
