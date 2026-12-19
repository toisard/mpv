/*
 * thumbpreview cplugin
 *
 * Exact-frame hover thumbnail preview for the OSC seekbar:
 *   - no background generation, no disk cache, no bundled FFmpeg/libjpeg
 *   - creates a hidden libmpv instance inside the player process
 *   - scales the hidden instance into a fixed 16:9 preview frame using mpv's
 *     own video filters (scale + zscale/tonemap for HDR) and screenshot-raw
 *     (bgra); non-16:9 videos are letterboxed with black bars
 *   - copies the BGRA frame into a tile of the requested size and shows it via
 *     overlay-add
 */

#define _CRT_SECURE_NO_WARNINGS

#include <windows.h>

#include <math.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <mpv/client.h>

#define PLUGIN_VERSION "0.6.5"
#define OVERLAY_ID "63"
#define THUMB_W 240
#define THUMB_H 135
#define DEBOUNCE_QUIET_MS 30
#define RAPID_WINDOW_MS 180
#define HELPER_SEEK_TIMEOUT_MS 15000
#define HELPER_LOAD_TIMEOUT_MS 15000
#define SEEK_TOL_SEC 0.05
#define LOG_TRUNCATE_BYTES (2 * 1024 * 1024)

static const char *VF_SDR_FMT =
    "lavfi=[scale=%d:%d:force_original_aspect_ratio=decrease:flags=area,"
    "format=bgra]";

static const char *VF_HDR_FMT =
    "lavfi=[scale=%d:%d:force_original_aspect_ratio=decrease:flags=area,"
    "format=yuv444p10le,zscale=t=linear:npl=100,format=gbrpf32le,"
    "zscale=p=bt709,tonemap=tonemap=hable:desat=0,"
    "zscale=t=bt709:m=bt709:r=tv,format=bgra]";

typedef struct {
    int enabled;
    double thumb_size;
    int tw;
    int th;
} Config;

typedef struct {
    int active;
    int gen;
    char path[2048];
    double duration;
} Session;

typedef struct {
    char path[2048];
    double sec;
    int gen;
    int tw;
    int th;
} DemandRequest;

typedef struct {
    int gen;
    uint32_t id;
    double sec;
    unsigned char *pixels;
    int w;
    int h;
    double decode_ms;
    char diag[160];
} DemandResult;

static mpv_handle *g_mpv;
static FILE *g_log;
static SRWLOCK g_log_lock = SRWLOCK_INIT;
static int g_log_lines;
static LARGE_INTEGER g_qpc_freq;
static int g_worker_ok = 1;

static Config g_cfg = {
    .enabled = 1,
    .thumb_size = 2.5,
    .tw = THUMB_W,
    .th = THUMB_H,
};

static int g_enabled = 1;

static int g_overlay_active;
static int g_desired_valid;
static int g_desired_x = 100;
static int g_desired_y = 100;
static int g_desired_w = THUMB_W;
static int g_desired_h = THUMB_H;
static double g_desired_sec;

static Session g_session;
static uint64_t g_session_next_gen = 1;

/* Last decoded exact frame (in memory only). */
static unsigned char *g_pixels;
static int g_pixels_w;
static int g_pixels_h;
static int g_pixels_gen;
static double g_pixels_sec = -1.0;

/* On-demand worker state. */
static CRITICAL_SECTION g_demand_cs;
static CONDITION_VARIABLE g_demand_cv;
static HANDLE g_demand_thread;
static volatile LONG g_demand_stop;
static volatile LONG g_demand_reset_seq;
static volatile LONG g_demand_req_id;
static volatile LONG g_demand_next_id = 1;
static volatile LONG g_demand_last_done_id;
static DemandRequest g_demand_req;
static DemandResult g_demand_result;
static int g_demand_result_ready;
static int g_demand_release_helper;
static LONG g_demand_req_tick;
static LONG g_demand_req_rapid;

/* ------------------------------------------------------------------------- */
/* Logging / basic helpers                                                   */
/* ------------------------------------------------------------------------- */

static void log_line(const char *fmt, ...)
{
    char msg[2048];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(msg, sizeof(msg), fmt, ap);
    va_end(ap);
    if (n < 0)
        return;

    AcquireSRWLockExclusive(&g_log_lock);
    if (g_log) {
        fprintf(g_log, "[%llu] %s\n", (unsigned long long)GetTickCount64(), msg);
        if ((++g_log_lines & 31) == 0)
            fflush(g_log);
    } else {
        fprintf(stderr, "[thumbpreview-c] %s\n", msg);
    }
    ReleaseSRWLockExclusive(&g_log_lock);
}

static int symbols_ok(void)
{
    return mpv_create && mpv_initialize && mpv_terminate_destroy &&
           mpv_set_option_string && mpv_set_property_string &&
           mpv_get_property_string && mpv_get_property && mpv_command &&
           mpv_command_node && mpv_free && mpv_free_node_contents &&
           mpv_error_string && mpv_wait_event && mpv_wakeup &&
           mpv_observe_property && mpv_client_name &&
           mpv_client_api_version;
}

static double now_ms(void)
{
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    return (double)t.QuadPart * 1000.0 / (double)g_qpc_freq.QuadPart;
}

static int expand_path(mpv_handle *h, const char *input, char *out,
                       size_t out_size)
{
    mpv_node values[2];
    mpv_node_list list = {0};
    list.num = 2;
    list.values = values;

    values[0].format = MPV_FORMAT_STRING;
    values[0].u.string = (char *)"expand-path";
    values[1].format = MPV_FORMAT_STRING;
    values[1].u.string = (char *)input;

    mpv_node args;
    args.format = MPV_FORMAT_NODE_ARRAY;
    args.u.list = &list;

    mpv_node result = {0};
    int r = mpv_command_node(h, &args, &result);
    if (r < 0)
        return 0;

    int ok = 0;
    if (result.format == MPV_FORMAT_STRING && result.u.string) {
        snprintf(out, out_size, "%s", result.u.string);
        ok = 1;
    }
    mpv_free_node_contents(&result);
    return ok;
}

static int utf8_to_wide(const char *src, wchar_t *dst, size_t dst_count)
{
    if (!src || !dst || dst_count == 0)
        return 0;
    int n = MultiByteToWideChar(CP_UTF8, 0, src, -1, dst, (int)dst_count);
    return n > 0;
}

static char *trim_ws(char *s)
{
    while (*s == ' ' || *s == '\t')
        s++;
    size_t len = strlen(s);
    while (len > 0 && (s[len - 1] == ' ' || s[len - 1] == '\t' ||
                       s[len - 1] == '\r' || s[len - 1] == '\n'))
        s[--len] = '\0';
    return s;
}

static int parse_bool(const char *v, int def)
{
    if (!v)
        return def;
    if (_stricmp(v, "yes") == 0 || _stricmp(v, "true") == 0 ||
        _stricmp(v, "on") == 0 || strcmp(v, "1") == 0)
        return 1;
    if (_stricmp(v, "no") == 0 || _stricmp(v, "false") == 0 ||
        _stricmp(v, "off") == 0 || strcmp(v, "0") == 0)
        return 0;
    return def;
}

static int parse_toggle_arg(const char *arg, int current)
{
    if (!arg || _stricmp(arg, "toggle") == 0)
        return !current;
    return parse_bool(arg, current);
}

/* ------------------------------------------------------------------------- */
/* Config                                                                    */
/* ------------------------------------------------------------------------- */

static void config_compute_dims(void)
{
    int tw = (int)(g_cfg.thumb_size * 96.0 + 0.5);
    if (tw < 32)
        tw = 32;
    if (tw > 960)
        tw = 960;
    if (tw & 1)
        tw--;
    int th = (int)(tw * 9.0 / 16.0 + 0.5);
    if (th < 16)
        th = 16;
    g_cfg.tw = tw;
    g_cfg.th = th;
}

static void load_config(mpv_handle *h)
{
    g_cfg.enabled = 1;
    g_cfg.thumb_size = 2.5;

    char path[1024];
    wchar_t wpath[2048];
    if (expand_path(h, "~~/script-opts/thumbpreview.conf", path, sizeof(path)) &&
        utf8_to_wide(path, wpath, 2048)) {
        FILE *f = _wfopen(wpath, L"rb");
        if (f) {
            char line[512];
            int first = 1;
            while (fgets(line, sizeof(line), f)) {
                char *s = line;
                if (first) {
                    first = 0;
                    if ((unsigned char)s[0] == 0xEF &&
                        (unsigned char)s[1] == 0xBB &&
                        (unsigned char)s[2] == 0xBF)
                        s += 3;
                }
                s = trim_ws(s);
                if (!s[0] || s[0] == '#' || s[0] == ';')
                    continue;
                char *eq = strchr(s, '=');
                if (!eq)
                    continue;
                *eq = '\0';
                char *key = trim_ws(s);
                char *val = trim_ws(eq + 1);
                if (strcmp(key, "enabled") == 0) {
                    g_cfg.enabled = parse_bool(val, g_cfg.enabled);
                } else if (strcmp(key, "thumb_size") == 0) {
                    g_cfg.thumb_size = atof(val);
                }
            }
            fclose(f);
        }
    }

    if (!(g_cfg.thumb_size > 0.0))
        g_cfg.thumb_size = 2.5;
    config_compute_dims();
}

/* ------------------------------------------------------------------------- */
/* Overlay                                                                   */
/* ------------------------------------------------------------------------- */

static void remove_overlay(void)
{
    if (!g_overlay_active)
        return;
    const char *args[] = {"overlay-remove", OVERLAY_ID, NULL};
    int r = mpv_command(g_mpv, (const char **)args);
    log_line("overlay-remove -> %d", r);
    g_overlay_active = 0;
}

static int display_pixels(void)
{
    if (!g_pixels || g_pixels_w <= 0 || g_pixels_h <= 0)
        return -1;
    if (!g_enabled || !g_desired_valid)
        return -1;

    int dw = g_desired_w;
    int dh = g_desired_h;
    double tile_aspect = (double)g_pixels_w / (double)g_pixels_h;
    if ((double)dw / (double)(dh > 0 ? dh : 1) > tile_aspect) {
        dw = (int)(dh * tile_aspect + 0.5);
    } else {
        dh = (int)(dw / tile_aspect + 0.5);
    }
    if (dw < 1)
        dw = 1;
    if (dh < 1)
        dh = 1;
    int dx = g_desired_x + (g_desired_w - dw) / 2;
    int dy = g_desired_y + (g_desired_h - dh) / 2;

    char file_arg[32];
    char x_s[24], y_s[24], w_s[24], h_s[24], stride_s[24], tw_s[24], th_s[24];
    snprintf(file_arg, sizeof(file_arg), "&%llu",
             (unsigned long long)(uintptr_t)g_pixels);
    snprintf(x_s, sizeof(x_s), "%d", dx);
    snprintf(y_s, sizeof(y_s), "%d", dy);
    snprintf(w_s, sizeof(w_s), "%d", dw);
    snprintf(h_s, sizeof(h_s), "%d", dh);
    snprintf(stride_s, sizeof(stride_s), "%d", g_pixels_w * 4);
    snprintf(tw_s, sizeof(tw_s), "%d", g_pixels_w);
    snprintf(th_s, sizeof(th_s), "%d", g_pixels_h);

    const char *args[] = {
        "overlay-add",
        OVERLAY_ID,
        x_s,
        y_s,
        file_arg,
        "0",
        "bgra",
        tw_s,
        th_s,
        stride_s,
        w_s,
        h_s,
        NULL,
    };
    int r = mpv_command(g_mpv, (const char **)args);
    g_overlay_active = (r >= 0);
    log_line("overlay-add: t=%.3f src=%dx%d box=%d,%d %dx%d -> %d",
             g_desired_sec, g_pixels_w, g_pixels_h, dx, dy, dw, dh, r);
    return r;
}

/* ------------------------------------------------------------------------- */
/* Hidden libmpv helper                                                      */
/* ------------------------------------------------------------------------- */

static void helper_drain(mpv_handle *h)
{
    while (mpv_wait_event(h, 0)->event_id != MPV_EVENT_NONE) {
    }
}

static int helper_get_str(mpv_handle *h, const char *name, char *out,
                          size_t n)
{
    out[0] = '\0';
    char *s = mpv_get_property_string(h, name);
    if (!s)
        return 0;
    snprintf(out, n, "%s", s);
    mpv_free(s);
    return out[0] != '\0';
}

static int helper_cancelled(LONG my_id, LONG my_reset)
{
    return InterlockedCompareExchange(&g_demand_stop, 0, 0) != 0 ||
           InterlockedCompareExchange(&g_demand_req_id, 0, 0) != my_id ||
           InterlockedCompareExchange(&g_demand_reset_seq, 0, 0) != my_reset;
}

static mpv_handle *helper_create(void)
{
    if (!symbols_ok()) {
        log_line("helper: missing mpv client symbols");
        return NULL;
    }
    double t0 = now_ms();
    mpv_handle *h = mpv_create();
    if (!h) {
        log_line("helper: mpv_create failed");
        return NULL;
    }

    static const char *opts[][2] = {
        {"config", "no"},
        {"load-scripts", "no"},
        {"idle", "yes"},
        {"vo", "null"},
        {"ao", "null"},
        {"audio", "no"},
        {"osc", "no"},
        {"ytdl", "no"},
        {"input-default-bindings", "no"},
        {"pause", "yes"},
        {"cache", "no"},
        {"hwdec", "auto-copy"},
        {"osd-level", "0"},
        {"sub-auto", "no"},
        {"audio-file-auto", "no"},
        {"terminal", "no"},
        {"msg-level", "all=error"},
    };
    for (size_t i = 0; i < sizeof(opts) / sizeof(opts[0]); i++) {
        int r = mpv_set_option_string(h, opts[i][0], opts[i][1]);
        if (r < 0) {
            log_line("helper: option %s=%s -> %d (%s)", opts[i][0],
                     opts[i][1], r, mpv_error_string(r));
        }
    }
    int r = mpv_initialize(h);
    if (r < 0) {
        log_line("helper: mpv_initialize -> %d (%s)", r,
                 mpv_error_string(r));
        mpv_terminate_destroy(h);
        return NULL;
    }
    log_line("helper: created in %.1f ms", now_ms() - t0);
    return h;
}

static int helper_session_cancelled(LONG my_reset)
{
    return InterlockedCompareExchange(&g_demand_stop, 0, 0) != 0 ||
           InterlockedCompareExchange(&g_demand_reset_seq, 0, 0) != my_reset;
}

static int helper_wait_file_loaded(mpv_handle *h, const DemandRequest *req,
                                   LONG my_reset, char *err, size_t err_len)
{
    double t0 = now_ms();
    while (now_ms() - t0 < HELPER_LOAD_TIMEOUT_MS) {
        if (helper_session_cancelled(my_reset)) {
            snprintf(err, err_len, "cancelled");
            return 0;
        }
        mpv_event *ev = mpv_wait_event(h, 0.02);
        if (ev->event_id == MPV_EVENT_FILE_LOADED)
            return 1;
        if (ev->event_id == MPV_EVENT_END_FILE) {
            mpv_event_end_file *ef = ev->data;
            if (ef && ef->reason == MPV_END_FILE_REASON_ERROR) {
                snprintf(err, err_len, "end-file error %d (%s)", ef->error,
                         mpv_error_string(ef->error));
            } else if (ef && ef->reason == MPV_END_FILE_REASON_EOF) {
                snprintf(err, err_len, "end-file eof");
            } else {
                snprintf(err, err_len, "end-file reason=%d",
                         ef ? (int)ef->reason : -1);
            }
            log_line("helper: load failed (%s): %s", req->path, err);
            return 0;
        }
    }
    snprintf(err, err_len, "load timeout");
    log_line("helper: load timeout (%s)", req->path);
    return 0;
}

static int helper_is_hdr(mpv_handle *h, LONG my_reset, char *err,
                         size_t err_len, char *info, size_t info_len)
{
    char gamma[64] = "";
    char prim[64] = "";
    char pixfmt[64] = "";
    double tg = now_ms();
    int got_prim = 0;
    while (now_ms() - tg < 3000) {
        if (helper_session_cancelled(my_reset)) {
            snprintf(err, err_len, "cancelled");
            return -1;
        }
        if (helper_get_str(h, "video-params/gamma", gamma, sizeof(gamma)))
            break;
        if (!got_prim &&
            helper_get_str(h, "video-params/primaries", prim, sizeof(prim)))
            got_prim = 1;
        if (got_prim && now_ms() - tg > 200)
            break;
        mpv_wait_event(h, 0.01);
    }
    int hdr = strcmp(gamma, "pq") == 0 || strcmp(gamma, "hlg") == 0;
    const char *src = hdr ? "gamma" : "sdr";
    if (!hdr && gamma[0] == '\0') {
        if (!prim[0])
            helper_get_str(h, "video-params/primaries", prim, sizeof(prim));
        if (strstr(prim, "2020")) {
            hdr = 1;
            src = "primaries";
        } else {
            helper_get_str(h, "video-params/pixelformat", pixfmt,
                           sizeof(pixfmt));
            if (strstr(pixfmt, "p010") || strstr(pixfmt, "p016") ||
                strstr(pixfmt, "p210") || strstr(pixfmt, "p410") ||
                strstr(pixfmt, "10le") || strstr(pixfmt, "12le") ||
                strstr(pixfmt, "16le") || strstr(pixfmt, "10be") ||
                strstr(pixfmt, "12be") || strstr(pixfmt, "16be")) {
                hdr = 1;
                src = "pixelformat";
            }
        }
    }
    snprintf(info, info_len, "gamma=%s primaries=%s pixfmt=%s via=%s",
             gamma[0] ? gamma : "none", prim[0] ? prim : "none",
             pixfmt[0] ? pixfmt : "none", src);
    return hdr;
}

static int helper_load_file(mpv_handle *h, const DemandRequest *req,
                            LONG my_reset, char *err, size_t err_len)
{
    helper_drain(h);
    double t0 = now_ms();
    const char *args[] = {"loadfile", req->path, "replace", NULL};
    int r = mpv_command(h, args);
    if (r < 0) {
        snprintf(err, err_len, "loadfile cmd %d (%s)", r,
                 mpv_error_string(r));
        log_line("helper: loadfile failed %s (%s)", req->path, err);
        return 0;
    }
    mpv_set_property_string(h, "pause", "yes");
    if (!helper_wait_file_loaded(h, req, my_reset, err, err_len))
        return 0;
    mpv_set_property_string(h, "pause", "yes");

    char info[192] = "";
    int hdr = helper_is_hdr(h, my_reset, err, err_len, info, sizeof(info));
    if (hdr < 0)
        return 0;
    char vf[1024];
    if (hdr) {
        snprintf(vf, sizeof(vf), VF_HDR_FMT, req->tw, req->th);
    } else {
        snprintf(vf, sizeof(vf), VF_SDR_FMT, req->tw, req->th);
    }
    int rv = mpv_set_property_string(h, "vf", vf);
    if (rv < 0) {
        snprintf(err, err_len, "set vf failed %d (%s)", rv,
                 mpv_error_string(rv));
        log_line("helper: set vf failed %s (%s)", req->path, err);
        return 0;
    }
    char hwdec[64] = "";
    helper_get_str(h, "hwdec-current", hwdec, sizeof(hwdec));
    log_line("helper: load ok in %.0f ms %s (%s) hwdec=%s vf=%d",
             now_ms() - t0, info, hdr ? "HDR" : "SDR",
             hwdec[0] ? hwdec : "no", rv);
    return 1;
}

static int node_get_int(mpv_node_list *list, const char *key, int *out)
{
    for (int i = 0; list && i < list->num; i++) {
        if (!list->keys[i] || strcmp(list->keys[i], key) != 0)
            continue;
        mpv_node *v = &list->values[i];
        if (v->format == MPV_FORMAT_INT64) {
            *out = (int)v->u.int64;
            return 1;
        }
    }
    return 0;
}

static unsigned char *helper_capture(mpv_handle *h, const DemandRequest *req,
                                     LONG my_id, LONG my_reset,
                                     double *ms_out, char *diag,
                                     size_t diag_len, char *err,
                                     size_t err_len)
{
    double t0 = now_ms();
    double tpos_before = -1;
    mpv_get_property(h, "time-pos", MPV_FORMAT_DOUBLE, &tpos_before);
    char secs[32];
    snprintf(secs, sizeof(secs), "%.6f", req->sec);

    const char *seek_args[] = {"seek", secs, "absolute+exact", NULL};
    int r = mpv_command(h, seek_args);
    if (r < 0) {
        snprintf(err, err_len, "seek cmd %d (%s)", r, mpv_error_string(r));
        return NULL;
    }

    double t_seek = 0;
    double tpos = -1;
    int ready = 0;
    int saw_seeking = 0;
    int pos_changed = 0;
    while (now_ms() - t0 < HELPER_SEEK_TIMEOUT_MS) {
        if (helper_cancelled(my_id, my_reset)) {
            snprintf(err, err_len, "cancelled");
            return NULL;
        }
        mpv_event *ev = mpv_wait_event(h, 0.002);
        if (ev->event_id == MPV_EVENT_END_FILE) {
            mpv_event_end_file *ef = ev->data;
            snprintf(err, err_len, "seek ended reason=%d error=%d",
                     ef ? (int)ef->reason : -1, ef ? ef->error : 0);
            return NULL;
        }
        int seeking = 0;
        mpv_get_property(h, "seeking", MPV_FORMAT_FLAG, &seeking);
        mpv_get_property(h, "time-pos", MPV_FORMAT_DOUBLE, &tpos);
        if (seeking)
            saw_seeking = 1;
        if (tpos_before >= 0 && fabs(tpos - tpos_before) > 0.0005)
            pos_changed = 1;
        if (!seeking && tpos >= 0 && fabs(tpos - req->sec) <= SEEK_TOL_SEC) {
            if (saw_seeking || pos_changed ||
                fabs(tpos_before - req->sec) <= 0.001) {
                ready = 1;
                t_seek = now_ms() - t0;
                break;
            }
        }
    }
    if (!ready) {
        snprintf(err, err_len,
                 "seek timeout sec=%.3f tpos=%.3f before=%.3f saw=%d moved=%d",
                 req->sec, tpos, tpos_before, saw_seeking, pos_changed);
        return NULL;
    }

    double ts = now_ms();
    mpv_node_list list = {0};
    mpv_node vals[3];
    char *keys[3] = {"_name", "flags", "format"};
    memset(vals, 0, sizeof(vals));
    vals[0].format = MPV_FORMAT_STRING;
    vals[0].u.string = "screenshot-raw";
    vals[1].format = MPV_FORMAT_STRING;
    vals[1].u.string = "video";
    vals[2].format = MPV_FORMAT_STRING;
    vals[2].u.string = "bgra";
    list.num = 3;
    list.keys = keys;
    list.values = vals;
    mpv_node cmd = {0};
    cmd.format = MPV_FORMAT_NODE_MAP;
    cmd.u.list = &list;
    mpv_node result = {0};
    r = mpv_command_node(h, &cmd, &result);
    double t_shot = now_ms() - ts;
    if (r < 0 || result.format != MPV_FORMAT_NODE_MAP) {
        snprintf(err, err_len, "screenshot-raw %d (%s)", r,
                 mpv_error_string(r));
        if (r >= 0)
            mpv_free_node_contents(&result);
        return NULL;
    }

    int rw = 0, rh = 0, stride = 0;
    unsigned char *data = NULL;
    size_t data_size = 0;
    mpv_node_list *rl = result.u.list;
    node_get_int(rl, "w", &rw);
    node_get_int(rl, "h", &rh);
    node_get_int(rl, "stride", &stride);
    for (int i = 0; rl && i < rl->num; i++) {
        if (!rl->keys[i] || strcmp(rl->keys[i], "data") != 0)
            continue;
        mpv_node *v = &rl->values[i];
        if (v->format == MPV_FORMAT_BYTE_ARRAY && v->u.ba) {
            data = v->u.ba->data;
            data_size = v->u.ba->size;
        }
    }

    unsigned char *tile = NULL;
    int copied_w = 0, copied_h = 0;
    int scaled = 0;
    int tw = req->tw;
    int th = req->th;
    int geom_ok = data && rw > 0 && rh > 0 && stride > 0 && tw > 0 && th > 0 &&
                  (size_t)stride >= (size_t)rw * 4 &&
                  data_size >= (size_t)stride * (size_t)(rh - 1) +
                                  (size_t)rw * 4;
    if (!geom_ok) {
        snprintf(err, err_len,
                 "bad screenshot rw=%d rh=%d stride=%d size=%zu", rw, rh,
                 stride, data_size);
    } else if (!helper_cancelled(my_id, my_reset)) {
        tile = calloc((size_t)tw * (size_t)th, 4);
        if (!tile) {
            snprintf(err, err_len, "tile alloc %dx%d failed", tw, th);
        } else {
            for (int i = 0; i < tw * th; i++)
                tile[i * 4 + 3] = 255;
            if (rw <= tw && rh <= th) {
                copied_w = rw;
                copied_h = rh;
                int ox = (tw - copied_w) / 2;
                int oy = (th - copied_h) / 2;
                for (int y = 0; y < copied_h; y++) {
                    const unsigned char *src = data + (size_t)y * stride;
                    unsigned char *dst =
                        tile + ((size_t)(oy + y) * tw + ox) * 4;
                    memcpy(dst, src, (size_t)copied_w * 4);
                    for (int x = 0; x < copied_w; x++)
                        dst[x * 4 + 3] = 255;
                }
            } else {
                scaled = 1;
                double sx = (double)tw / (double)rw;
                double sy = (double)th / (double)rh;
                double s = sx < sy ? sx : sy;
                int sw = (int)(rw * s + 0.5);
                int sh = (int)(rh * s + 0.5);
                if (sw < 1)
                    sw = 1;
                if (sw > tw)
                    sw = tw;
                if (sh < 1)
                    sh = 1;
                if (sh > th)
                    sh = th;
                copied_w = sw;
                copied_h = sh;
                int ox = (tw - sw) / 2;
                int oy = (th - sh) / 2;
                for (int y = 0; y < sh; y++) {
                    int srcy = (int)(((long long)y * rh) / sh);
                    if (srcy >= rh)
                        srcy = rh - 1;
                    const unsigned char *src = data + (size_t)srcy * stride;
                    unsigned char *dst =
                        tile + ((size_t)(oy + y) * tw + ox) * 4;
                    for (int x = 0; x < sw; x++) {
                        int srcx = (int)(((long long)x * rw) / sw);
                        if (srcx >= rw)
                            srcx = rw - 1;
                        const unsigned char *sp = src + (size_t)srcx * 4;
                        dst[x * 4 + 0] = sp[0];
                        dst[x * 4 + 1] = sp[1];
                        dst[x * 4 + 2] = sp[2];
                        dst[x * 4 + 3] = 255;
                    }
                }
            }
        }
    }
    mpv_free_node_contents(&result);

    if (!tile || helper_cancelled(my_id, my_reset)) {
        free(tile);
        if (helper_cancelled(my_id, my_reset))
            snprintf(err, err_len, "cancelled");
        return NULL;
    }

    double total = now_ms() - t0;
    if (ms_out)
        *ms_out = total;
    if (diag && diag_len > 0) {
        snprintf(diag, diag_len,
                 "seek=%.0fms shot=%.0fms src=%dx%d copy=%dx%d scale=%d",
                 t_seek, t_shot, rw, rh, copied_w, copied_h, scaled);
    }
    return tile;
}

static int store_demand_result(const DemandRequest *req, LONG my_id,
                               unsigned char *pixels, double decode_ms,
                               const char *diag)
{
    int stored = 0;
    EnterCriticalSection(&g_demand_cs);
    if (pixels && my_id == g_demand_req_id && req->gen == g_demand_req.gen) {
        if (g_demand_result_ready) {
            free(g_demand_result.pixels);
            g_demand_result_ready = 0;
        }
        g_demand_result.gen = req->gen;
        g_demand_result.id = (uint32_t)my_id;
        g_demand_result.sec = req->sec;
        g_demand_result.pixels = pixels;
        g_demand_result.w = req->tw;
        g_demand_result.h = req->th;
        g_demand_result.decode_ms = decode_ms;
        snprintf(g_demand_result.diag, sizeof(g_demand_result.diag), "%s",
                 diag ? diag : "");
        g_demand_result_ready = 1;
        stored = 1;
    }
    LeaveCriticalSection(&g_demand_cs);
    if (stored)
        mpv_wakeup(g_mpv);
    return stored;
}

static DWORD WINAPI demand_worker(void *unused)
{
    (void)unused;
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);

    mpv_handle *h = NULL;
    int helper_ready = 0;
    int helper_has_file = 0;
    int helper_gen = -1;
    int helper_w = 0;
    int helper_h = 0;
    int helper_dead = 0;
    int helper_failed_gen = -1;
    char helper_path[2048] = "";
    char helper_failed_path[2048] = "";
    char helper_error[256] = "";
    LONG seen_reset = InterlockedCompareExchange(&g_demand_reset_seq, 0, 0);

    EnterCriticalSection(&g_demand_cs);
    while (1) {
        while (!g_demand_stop) {
            if (InterlockedCompareExchange(&g_demand_reset_seq, 0, 0) !=
                seen_reset)
                break;
            if (g_demand_req_id != 0 && g_demand_req_id != g_demand_last_done_id)
                break;
            SleepConditionVariableCS(&g_demand_cv, &g_demand_cs, INFINITE);
        }
        if (g_demand_stop)
            break;

        LONG cur_reset = InterlockedCompareExchange(&g_demand_reset_seq, 0, 0);
        if (cur_reset != seen_reset) {
            seen_reset = cur_reset;
            int destroy = g_demand_release_helper;
            g_demand_release_helper = 0;
            int need_stop = h && helper_has_file;
            helper_ready = 0;
            helper_has_file = 0;
            helper_gen = -1;
            helper_w = 0;
            helper_h = 0;
            helper_path[0] = '\0';
            helper_failed_gen = -1;
            helper_failed_path[0] = '\0';
            helper_error[0] = '\0';
            if (destroy)
                helper_dead = 0;
            LeaveCriticalSection(&g_demand_cs);
            if (need_stop) {
                const char *stop_args[] = {"stop", NULL};
                int rr = mpv_command(h, stop_args);
                helper_drain(h);
                log_line("helper: stop session -> %d", rr);
            }
            if (h && destroy) {
                double td = now_ms();
                mpv_terminate_destroy(h);
                h = NULL;
                log_line("helper: released in %.1f ms (disabled)",
                         now_ms() - td);
            }
            EnterCriticalSection(&g_demand_cs);
            continue;
        }

        /* Overlap helper creation/file loading with request coalescing: start
         * loading as soon as a request for a new session appears, while later
         * hover updates keep updating the pending target. */
        DemandRequest pre_req = g_demand_req;
        int need_pre = !h || !helper_ready || helper_gen != pre_req.gen ||
                       helper_w != pre_req.tw || helper_h != pre_req.th ||
                       strcmp(helper_path, pre_req.path) != 0;
        if (need_pre) {
            int already_failed = helper_failed_gen == pre_req.gen &&
                                 strcmp(helper_failed_path, pre_req.path) == 0;
            if (!already_failed) {
                LeaveCriticalSection(&g_demand_cs);
                if (!h && !helper_dead) {
                    h = helper_create();
                    if (!h) {
                        helper_dead = 1;
                        snprintf(helper_error, sizeof(helper_error),
                                 "helper create failed");
                        log_line("helper: unavailable, hover preview disabled");
                    }
                }
                if (h && (!helper_ready || helper_gen != pre_req.gen ||
                          helper_w != pre_req.tw || helper_h != pre_req.th ||
                          strcmp(helper_path, pre_req.path) != 0)) {
                    helper_ready = 0;
                    helper_has_file = 1;
                    helper_w = 0;
                    helper_h = 0;
                    char lerr[192] = "";
                    if (helper_load_file(h, &pre_req, cur_reset, lerr,
                                         sizeof(lerr))) {
                        helper_ready = 1;
                        helper_gen = pre_req.gen;
                        helper_w = pre_req.tw;
                        helper_h = pre_req.th;
                        snprintf(helper_path, sizeof(helper_path), "%s",
                                 pre_req.path);
                        helper_error[0] = '\0';
                    } else {
                        snprintf(helper_error, sizeof(helper_error), "%s",
                                 lerr[0] ? lerr : "load failed");
                        if (strcmp(lerr, "cancelled") != 0) {
                            helper_failed_gen = pre_req.gen;
                            snprintf(helper_failed_path,
                                     sizeof(helper_failed_path), "%s",
                                     pre_req.path);
                        }
                    }
                }
                EnterCriticalSection(&g_demand_cs);
                if (g_demand_stop)
                    break;
                if (InterlockedCompareExchange(&g_demand_reset_seq, 0, 0) !=
                    seen_reset)
                    continue;
            }
        }

        /* Adaptive debounce: isolated requests decode immediately; bursts of
         * rapid updates wait for a short quiet period and only decode the
         * final position. */
        int stable = 0;
        while (!g_demand_stop) {
            if (InterlockedCompareExchange(&g_demand_reset_seq, 0, 0) !=
                seen_reset)
                break;
            LONG id = g_demand_req_id;
            if (id == 0 || id == g_demand_last_done_id) {
                SleepConditionVariableCS(&g_demand_cv, &g_demand_cs,
                                         INFINITE);
                continue;
            }
            if (!InterlockedCompareExchange(&g_demand_req_rapid, 0, 0)) {
                stable = 1;
                break;
            }
            DWORD now = (DWORD)GetTickCount64();
            DWORD tick = (DWORD)InterlockedCompareExchange(&g_demand_req_tick,
                                                           0, 0);
            DWORD age = now - tick;
            if (age >= DEBOUNCE_QUIET_MS) {
                stable = 1;
                break;
            }
            SleepConditionVariableCS(&g_demand_cv, &g_demand_cs,
                                     DEBOUNCE_QUIET_MS - age);
        }
        if (g_demand_stop)
            break;
        if (!stable)
            continue;

        LONG my_id = g_demand_req_id;
        DemandRequest req = g_demand_req;
        g_demand_last_done_id = my_id;
        LeaveCriticalSection(&g_demand_cs);

        int stored = 0;
        if (h && helper_ready && helper_gen == req.gen &&
            helper_w == req.tw && helper_h == req.th &&
            strcmp(helper_path, req.path) == 0 &&
            !helper_cancelled(my_id, seen_reset)) {
            double ms = 0;
            char diag[160] = "";
            char cap_err[192] = "";
            unsigned char *pixels = helper_capture(
                h, &req, my_id, seen_reset, &ms, diag, sizeof(diag),
                cap_err, sizeof(cap_err));
            if (pixels) {
                stored = store_demand_result(&req, my_id, pixels, ms, diag);
                if (!stored)
                    free(pixels);
            } else if (strcmp(cap_err, "cancelled") != 0) {
                log_line("demand: failed sec=%.3f reason=%s path=%s", req.sec,
                         cap_err[0] ? cap_err : "capture failed", req.path);
            } else {
                log_line("demand: cancelled sec=%.3f", req.sec);
            }
        } else if (!helper_cancelled(my_id, seen_reset)) {
            log_line("demand: failed sec=%.3f reason=%s path=%s", req.sec,
                     helper_error[0] ? helper_error : "helper not ready",
                     req.path);
        }

        EnterCriticalSection(&g_demand_cs);
        if (!stored && g_demand_req_id == my_id) {
            /* Allow the same hover time to be retried later. */
            InterlockedExchange(&g_demand_req_id, 0);
        }
    }
    LeaveCriticalSection(&g_demand_cs);

    if (h) {
        double t0 = now_ms();
        mpv_terminate_destroy(h);
        log_line("helper: destroyed in %.1f ms", now_ms() - t0);
    }
    return 0;
}

static void desired_target_dims(int *tw, int *th)
{
    int w = g_desired_w > 0 ? g_desired_w : g_cfg.tw;
    int h = g_desired_h > 0 ? g_desired_h : g_cfg.th;
    const int max_dim = 960;
    int mx = w > h ? w : h;
    if (mx > max_dim) {
        w = (int)((double)w * max_dim / mx + 0.5);
        h = (int)((double)h * max_dim / mx + 0.5);
    }
    if (w < 1)
        w = 1;
    if (h < 1)
        h = 1;
    *tw = w;
    *th = h;
}

static int pixels_match_desired(void)
{
    int tw = 0, th = 0;
    desired_target_dims(&tw, &th);
    return g_pixels && g_pixels_gen == g_session.gen &&
           g_pixels_w == tw && g_pixels_h == th &&
           fabs(g_pixels_sec - g_desired_sec) < 0.02;
}

static void process_demand_result(void)
{
    DemandResult res;
    memset(&res, 0, sizeof(res));
    int have = 0;
    EnterCriticalSection(&g_demand_cs);
    if (g_demand_result_ready) {
        res = g_demand_result;
        memset(&g_demand_result, 0, sizeof(g_demand_result));
        g_demand_result_ready = 0;
        have = 1;
    }
    LeaveCriticalSection(&g_demand_cs);
    if (!have || !res.pixels)
        return;
    if (res.gen != g_session.gen) {
        free(res.pixels);
        return;
    }
    free(g_pixels);
    g_pixels = res.pixels;
    g_pixels_w = res.w;
    g_pixels_h = res.h;
    g_pixels_gen = res.gen;
    g_pixels_sec = res.sec;
    log_line("demand: ready sec=%.3f %dx%d in %.1f ms (%s)",
             res.sec, res.w, res.h, res.decode_ms, res.diag);
    if (g_enabled && g_desired_valid &&
        fabs(res.sec - g_desired_sec) < 0.02)
        display_pixels();
}

/* ------------------------------------------------------------------------- */
/* Session / hover                                                           */
/* ------------------------------------------------------------------------- */

static void demand_cancel(void)
{
    EnterCriticalSection(&g_demand_cs);
    InterlockedExchange(&g_demand_req_id, 0);
    LeaveCriticalSection(&g_demand_cs);
    WakeConditionVariable(&g_demand_cv);
}

static void demand_reset_ex(int release_helper)
{
    EnterCriticalSection(&g_demand_cs);
    InterlockedExchange(&g_demand_req_id, 0);
    InterlockedExchange(&g_demand_req_tick, 0);
    InterlockedExchange(&g_demand_req_rapid, 0);
    g_demand_last_done_id = 0;
    memset(&g_demand_req, 0, sizeof(g_demand_req));
    if (release_helper)
        g_demand_release_helper = 1;
    InterlockedIncrement(&g_demand_reset_seq);
    if (g_demand_result_ready) {
        free(g_demand_result.pixels);
        memset(&g_demand_result, 0, sizeof(g_demand_result));
        g_demand_result_ready = 0;
    }
    LeaveCriticalSection(&g_demand_cs);
    WakeConditionVariable(&g_demand_cv);
}

static void demand_reset(void)
{
    demand_reset_ex(0);
}

static void demand_request(double sec)
{
    if (!g_session.active || !g_session.path[0] || !g_worker_ok)
        return;
    int tw = 0, th = 0;
    desired_target_dims(&tw, &th);
    EnterCriticalSection(&g_demand_cs);
    if (g_demand_req_id != 0 && g_demand_req.gen == g_session.gen &&
        g_demand_req.tw == tw && g_demand_req.th == th &&
        fabs(g_demand_req.sec - sec) < 0.001) {
        LeaveCriticalSection(&g_demand_cs);
        return;
    }
    LONG id = InterlockedIncrement(&g_demand_next_id);
    DWORD now = (DWORD)GetTickCount64();
    DWORD prev = (DWORD)InterlockedCompareExchange(&g_demand_req_tick, 0, 0);
    LONG rapid = 0;
    if (prev != 0 && (DWORD)(now - prev) < RAPID_WINDOW_MS)
        rapid = 1;
    g_demand_req.gen = g_session.gen;
    g_demand_req.sec = sec;
    g_demand_req.tw = tw;
    g_demand_req.th = th;
    snprintf(g_demand_req.path, sizeof(g_demand_req.path), "%s",
             g_session.path);
    InterlockedExchange(&g_demand_req_tick, (LONG)now);
    InterlockedExchange(&g_demand_req_rapid, rapid);
    InterlockedExchange(&g_demand_req_id, id);
    LeaveCriticalSection(&g_demand_cs);
    WakeConditionVariable(&g_demand_cv);
    log_line("demand: request sec=%.3f id=%ld", sec, id);
}

static void clear_preview_memory(void)
{
    demand_reset();
    g_desired_valid = 0;
    free(g_pixels);
    g_pixels = NULL;
    g_pixels_w = 0;
    g_pixels_h = 0;
    g_pixels_gen = 0;
    g_pixels_sec = -1.0;
}

static void reset_preview_state(void)
{
    remove_overlay();
    clear_preview_memory();
}

static void load_session(void)
{
    reset_preview_state();
    g_session.active = 0;
    g_session.gen = (int)(g_session_next_gen++);
    g_session.path[0] = '\0';
    g_session.duration = 0;

    char *path = mpv_get_property_string(g_mpv, "path");
    if (!path || path[0] == '\0') {
        mpv_free(path);
        log_line("session: no path");
        return;
    }
    if (strstr(path, "://")) {
        log_line("session: skip non-local %s", path);
        mpv_free(path);
        return;
    }

    char *vid = mpv_get_property_string(g_mpv, "vid");
    if (!vid || strcmp(vid, "no") == 0) {
        log_line("session: no video track for %s", path);
        mpv_free(vid);
        mpv_free(path);
        return;
    }
    mpv_free(vid);

    size_t plen = strlen(path);
    if (plen >= sizeof(g_session.path)) {
        log_line("session: path too long (%zu)", plen);
        mpv_free(path);
        return;
    }

    double duration = 0;
    if (mpv_get_property(g_mpv, "duration", MPV_FORMAT_DOUBLE, &duration) < 0)
        duration = 0;

    snprintf(g_session.path, sizeof(g_session.path), "%s", path);
    g_session.duration = duration;
    g_session.active = 1;
    log_line("session: path=%s duration=%.3f", path, duration);
    mpv_free(path);
}

static void show_current_desired(void)
{
    if (!g_enabled || !g_desired_valid)
        return;
    if (!g_session.active)
        return;
    if (pixels_match_desired()) {
        demand_cancel();
        display_pixels();
        return;
    }
    remove_overlay();
    demand_request(g_desired_sec);
}

static void handle_draw_preview(mpv_event_property *prop)
{
    if (prop->format != MPV_FORMAT_NODE || !prop->data) {
        g_desired_valid = 0;
        log_line("draw-preview: nil/unavailable");
        demand_cancel();
        remove_overlay();
        return;
    }

    mpv_node *node = (mpv_node *)prop->data;
    if (node->format == MPV_FORMAT_NONE) {
        g_desired_valid = 0;
        log_line("draw-preview: cleared");
        demand_cancel();
        remove_overlay();
        return;
    }
    if (node->format != MPV_FORMAT_NODE_MAP) {
        g_desired_valid = 0;
        log_line("draw-preview: unexpected node format=%d", (int)node->format);
        demand_cancel();
        remove_overlay();
        return;
    }

    int x = 100, y = 100, w = g_cfg.tw, h = g_cfg.th;
    double sec = 0.0;
    mpv_node_list *list = node->u.list;
    for (int i = 0; list && i < list->num; i++) {
        if (!list->keys[i])
            continue;
        mpv_node *v = &list->values[i];
        if (strcmp(list->keys[i], "x") == 0 && v->format == MPV_FORMAT_INT64)
            x = (int)v->u.int64;
        else if (strcmp(list->keys[i], "y") == 0 &&
                 v->format == MPV_FORMAT_INT64)
            y = (int)v->u.int64;
        else if (strcmp(list->keys[i], "w") == 0 &&
                 v->format == MPV_FORMAT_INT64)
            w = (int)v->u.int64;
        else if (strcmp(list->keys[i], "h") == 0 &&
                 v->format == MPV_FORMAT_INT64)
            h = (int)v->u.int64;
        else if (strcmp(list->keys[i], "hover-sec") == 0) {
            if (v->format == MPV_FORMAT_DOUBLE)
                sec = v->u.double_;
            else if (v->format == MPV_FORMAT_INT64)
                sec = (double)v->u.int64;
        }
    }
    if (w <= 0)
        w = g_cfg.tw;
    if (h <= 0)
        h = g_cfg.th;

    /* Built-in OSC sizes its preview box to the video aspect ratio. Convert
     * that box to a fixed 16:9 frame (long edge preserved) anchored to the
     * same bottom center; the video itself is letterboxed by the video filter. */
    int maxdim = w > h ? w : h;
    if (maxdim < 1)
        maxdim = g_cfg.tw;
    int fw = maxdim;
    int fh = (int)((double)fw * 9.0 / 16.0 + 0.5);
    if (fh < 1)
        fh = 1;
    int ocx = x + w / 2;
    int obottom = y + h;
    x = ocx - fw / 2;
    y = obottom - fh;
    if (x < 0)
        x = 0;
    if (y < 0)
        y = 0;
    w = fw;
    h = fh;

    if (g_session.active && g_session.duration > 0) {
        if (sec < 0)
            sec = 0;
        double max_sec = g_session.duration - 0.05;
        if (max_sec < 0)
            max_sec = 0;
        if (sec > max_sec)
            sec = max_sec;
    }

    g_desired_x = x;
    g_desired_y = y;
    g_desired_w = w;
    g_desired_h = h;
    g_desired_sec = sec;
    g_desired_valid = 1;

    if (!g_enabled) {
        demand_cancel();
        remove_overlay();
        return;
    }

    if (!g_session.active) {
        log_line("hover: no active video session (sec=%.3f)", sec);
        remove_overlay();
        return;
    }

    log_line("hover: sec=%.3f box=%d,%d %dx%d", sec, x, y, w, h);
    show_current_desired();
}

/* ------------------------------------------------------------------------- */
/* MPV events                                                                */
/* ------------------------------------------------------------------------- */

static void handle_message(mpv_event_client_message *msg)
{
    if (!msg || msg->num_args <= 0 || !msg->args || !msg->args[0])
        return;
    const char *cmd = msg->args[0];
    const char *arg = msg->num_args > 1 ? msg->args[1] : NULL;
    log_line("client-message: %s %s", cmd, arg ? arg : "");

    if (strcmp(cmd, "thumbpreview-toggle") == 0) {
        g_enabled = parse_toggle_arg(arg, g_enabled);
        if (!g_enabled) {
            remove_overlay();
            demand_reset_ex(1);
        } else {
            show_current_desired();
        }
        char text[64];
        snprintf(text, sizeof(text), "thumbpreview-c: %s",
                 g_enabled ? "enabled" : "disabled");
        const char *args[] = {"show-text", text, "1500", NULL};
        mpv_command(g_mpv, (const char **)args);
    } else if (strcmp(cmd, "thumbpreview-version") == 0) {
        char text[96];
        snprintf(text, sizeof(text), "thumbpreview-c %s (mpv helper)",
                 PLUGIN_VERSION);
        const char *args[] = {"show-text", text, "2000", NULL};
        mpv_command(g_mpv, (const char **)args);
    }
}

static void handle_event(mpv_event *event)
{
    switch (event->event_id) {
    case MPV_EVENT_FILE_LOADED: {
        char *cur = mpv_get_property_string(g_mpv, "path");
        int same = cur && g_session.active && strcmp(cur, g_session.path) == 0;
        mpv_free(cur);
        if (same) {
            log_line("event: file-loaded (same media, keep session)");
            break;
        }
        log_line("event: file-loaded");
        load_session();
        break;
    }
    case MPV_EVENT_END_FILE:
        log_line("event: end-file");
        reset_preview_state();
        g_session.active = 0;
        break;
    case MPV_EVENT_PROPERTY_CHANGE:
        if (event->reply_userdata == 1 && event->data)
            handle_draw_preview((mpv_event_property *)event->data);
        break;
    case MPV_EVENT_CLIENT_MESSAGE:
        handle_message((mpv_event_client_message *)event->data);
        break;
    case MPV_EVENT_SHUTDOWN:
        log_line("event: shutdown");
        break;
    default:
        break;
    }
}

__declspec(dllexport) int mpv_open_cplugin(mpv_handle *handle)
{
    g_mpv = handle;
    QueryPerformanceFrequency(&g_qpc_freq);

    if (!symbols_ok()) {
        fprintf(stderr,
                "[thumbpreview-c] missing mpv client symbols, plugin disabled\n");
        return 0;
    }

    char log_path[1024];
    if (expand_path(handle, "~~/logs/thumbpreview-c.log", log_path,
                    sizeof(log_path))) {
        wchar_t wpath[2048];
        if (utf8_to_wide(log_path, wpath, 2048)) {
            int truncate = 0;
            WIN32_FILE_ATTRIBUTE_DATA fa;
            if (GetFileAttributesExW(wpath, GetFileExInfoStandard, &fa)) {
                uint64_t size = ((uint64_t)fa.nFileSizeHigh << 32) |
                                (uint64_t)fa.nFileSizeLow;
                if (size > (uint64_t)LOG_TRUNCATE_BYTES)
                    truncate = 1;
            }
            g_log = _wfopen(wpath, truncate ? L"w" : L"a");
        }
    }
    load_config(handle);
    g_enabled = g_cfg.enabled;
    g_desired_w = g_cfg.tw;
    g_desired_h = g_cfg.th;
    log_line("config: enabled=%d thumb_size=%g (%dx%d)",
             g_cfg.enabled, g_cfg.thumb_size, g_cfg.tw, g_cfg.th);

    InitializeCriticalSection(&g_demand_cs);
    InitializeConditionVariable(&g_demand_cv);
    g_demand_thread = CreateThread(NULL, 0, demand_worker, NULL, 0, NULL);
    if (!g_demand_thread) {
        g_worker_ok = 0;
        log_line("worker: CreateThread failed %lu; hover preview disabled",
                 GetLastError());
    }

    log_line("loaded %s client=%s api=%lu (mpv hidden instance, no cache)",
             PLUGIN_VERSION, mpv_client_name(handle), mpv_client_api_version());

    int r = mpv_observe_property(handle, 1, "user-data/osc/draw-preview",
                                 MPV_FORMAT_NODE);
    log_line("observe draw-preview -> %d", r);
    if (r < 0)
        log_line("observe failed (%s); hover preview unavailable",
                 mpv_error_string(r));

    while (1) {
        mpv_event *event = mpv_wait_event(handle, -1);
        if (event->event_id == MPV_EVENT_NONE) {
            process_demand_result();
            continue;
        }
        handle_event(event);
        process_demand_result();
        if (event->event_id == MPV_EVENT_SHUTDOWN)
            break;
    }

    g_overlay_active = 0;
    clear_preview_memory();

    EnterCriticalSection(&g_demand_cs);
    InterlockedExchange(&g_demand_stop, 1);
    InterlockedExchange(&g_demand_req_id, 0);
    LeaveCriticalSection(&g_demand_cs);
    WakeConditionVariable(&g_demand_cv);
    int worker_stopped = 1;
    if (g_demand_thread) {
        DWORD w = WaitForSingleObject(g_demand_thread, 10000);
        if (w == WAIT_OBJECT_0) {
            CloseHandle(g_demand_thread);
            g_demand_thread = NULL;
        } else {
            log_line("shutdown: worker not stopped (wait=%lu); leaking sync",
                     w);
            CloseHandle(g_demand_thread);
            g_demand_thread = NULL;
            worker_stopped = 0;
        }
    }
    if (worker_stopped) {
        demand_reset();
        DeleteCriticalSection(&g_demand_cs);
        if (g_log) {
            fclose(g_log);
            g_log = NULL;
        }
    } else if (g_log) {
        fflush(g_log);
    }
    return 0;
}
