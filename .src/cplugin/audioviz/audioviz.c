/*
 * audioviz cplugin (stage 0 prototype)
 *
 * Vertical bar audio visualizer for pure audio files:
 *   - main mpv forwards session metadata only; visualizer data comes from a
 *     hidden libmpv instance in the same process
 *   - hidden instance decodes audio (vid=no input not required) and writes
 *     s16/48k/stereo PCM to a named pipe via ao=pcm; a tiny lavfi video sink
 *     keeps the untimed pcm AO paced at real time
 *   - a C FFT (no FFmpeg linkage) turns recent PCM into vertical bars
 *   - main thread displays BGRA (premultiplied alpha) via overlay-add
 */
#define _CRT_SECURE_NO_WARNINGS
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0601
#endif

#include <windows.h>

#include <math.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <mpv/client.h>

#define PLUGIN_VERSION "1.0.2"
#define OVERLAY_ID "62"
#define SAMPLE_RATE 48000
#define CHANNELS 2
#define BYTES_PER_FRAME 4
#define RING_FRAMES 96000
#define FFT_SIZE 1024
#define MAX_BARS 96
#define CANVAS_W 960
#define CANVAS_H 160
#define PI 3.14159265358979323846
#define LOG_TRUNCATE_BYTES (2 * 1024 * 1024)

static mpv_handle *g_mpv;
static FILE *g_log;
static SRWLOCK g_log_lock = SRWLOCK_INIT;
static int g_log_lines;
static LARGE_INTEGER g_qpc_freq;

/* Config / session state (main thread writes, worker reads under g_ctrl_cs). */
static CRITICAL_SECTION g_ctrl_cs;
static char g_session_path[2048];
static int g_session_gen;
static int g_session_active;
static int g_enabled = 1;
static int g_cfg_bars = 32;
static int g_cfg_height_pct = 20;
static int g_cfg_fps = 30;
#define MAX_COLOR_STOPS 16
static int g_palette[MAX_COLOR_STOPS];
static int g_palette_count;
static char g_cfg_colors[1024];
static int g_cfg_color_start = 0x4F6CFF;
static int g_cfg_color_end = 0xB8FF4D;
static int g_cfg_color_start_set;
static int g_cfg_color_end_set;
static double g_frame_interval_ms = 33.3333;

static const int g_default_palette[] = {
    0x4F6CFF, 0x5F54FF, 0x7D47FF, 0x9B3BFF, 0xC72FFF, 0xEE33E6, 0xFF3F99,
    0xFF4F66, 0xFF6B4A, 0xFF993D, 0xFFCB42, 0xFFE94A, 0xB8FF4D,
};
static HANDLE g_ctrl_event;
static HANDLE g_worker_thread;
static volatile LONG g_worker_stop;

/* PCM ring (reader thread writes, worker snapshots) */
static CRITICAL_SECTION g_pcm_cs;
static int16_t *g_ring;
static int64_t g_stream_frames;
static double g_stream_base_time;
static int g_stream_base_valid;
static uint64_t g_pcm_frames_seen;
static volatile LONG g_pcm_drop;

/* Frame handoff (worker renders, main displays). */
static CRITICAL_SECTION g_frame_cs;
static unsigned char *g_canvas_worker;
static unsigned char *g_canvas_front;
static int g_frame_ready;
static int g_overlay_active;
static int g_overlay_last_x = -1, g_overlay_last_y = -1;
static int g_overlay_last_dw = -1, g_overlay_last_dh = -1;
static uint64_t g_overlay_cmds;
static double g_overlay_ms_total;
static double g_overlay_ms_max;
static char g_force_win_orig[32] = "no";
static int g_force_win_saved;
static int g_force_win_applied;

static volatile LONG g_pipe_counter;

/* ------------------------------------------------------------------------- */
/* Basic helpers                                                             */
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
        fprintf(stderr, "[audioviz] %s\n", msg);
    }
    ReleaseSRWLockExclusive(&g_log_lock);
}

static double now_ms(void)
{
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    return (double)t.QuadPart * 1000.0 / (double)g_qpc_freq.QuadPart;
}

static int symbols_ok(void)
{
    return mpv_create && mpv_initialize && mpv_terminate_destroy &&
           mpv_set_option_string && mpv_set_property_string &&
           mpv_get_property_string && mpv_get_property && mpv_command &&
           mpv_command_node && mpv_free && mpv_free_node_contents &&
           mpv_error_string && mpv_wait_event && mpv_wakeup &&
           mpv_client_name && mpv_client_api_version;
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

static int parse_int(const char *v, int def, int lo, int hi)
{
    if (!v || !v[0])
        return def;
    char *end = NULL;
    long n = strtol(v, &end, 10);
    if (end == v)
        return def;
    if (n < lo)
        n = lo;
    if (n > hi)
        n = hi;
    return (int)n;
}

static int parse_color(const char *v, int def)
{
    if (!v)
        return def;
    if (*v == '#')
        v++;
    if (strlen(v) != 6)
        return def;
    char *end = NULL;
    long n = strtol(v, &end, 16);
    if (end == v || *end != '\0')
        return def;
    return (int)(n & 0xFFFFFF);
}

static void build_palette(void)
{
    g_palette_count = 0;
    if (g_cfg_colors[0]) {
        char buf[1024];
        snprintf(buf, sizeof(buf), "%s", g_cfg_colors);
        char *p = buf;
        while (*p && g_palette_count < MAX_COLOR_STOPS) {
            char *comma = strchr(p, ',');
            if (comma)
                *comma = '\0';
            char *tok = trim_ws(p);
            if (*tok) {
                int c = parse_color(tok, -1);
                if (c >= 0)
                    g_palette[g_palette_count++] = c;
            }
            if (!comma)
                break;
            p = comma + 1;
        }
    }
    if (g_palette_count < 2) {
        if (g_cfg_color_start_set || g_cfg_color_end_set) {
            g_palette[0] = g_cfg_color_start;
            g_palette[1] = g_cfg_color_end;
            g_palette_count = 2;
        } else {
            g_palette_count =
                (int)(sizeof(g_default_palette) / sizeof(g_default_palette[0]));
            if (g_palette_count > MAX_COLOR_STOPS)
                g_palette_count = MAX_COLOR_STOPS;
            for (int i = 0; i < g_palette_count; i++)
                g_palette[i] = g_default_palette[i];
        }
    }
}

static void load_config(mpv_handle *h)
{
    g_enabled = 1;
    g_cfg_bars = 32;
    g_cfg_height_pct = 20;
    g_cfg_fps = 30;
    g_cfg_colors[0] = '\0';
    g_cfg_color_start = 0x4F6CFF;
    g_cfg_color_end = 0xB8FF4D;
    g_cfg_color_start_set = 0;
    g_cfg_color_end_set = 0;
    char path[1024];
    wchar_t wpath[2048];
    FILE *f = NULL;
    if (expand_path(h, "~~/script-opts/audioviz.conf", path, sizeof(path)) &&
        utf8_to_wide(path, wpath, 2048))
        f = _wfopen(wpath, L"rb");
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
                g_enabled = parse_bool(val, g_enabled);
            } else if (strcmp(key, "bars") == 0) {
                g_cfg_bars = parse_int(val, g_cfg_bars, 8, MAX_BARS);
            } else if (strcmp(key, "height") == 0) {
                g_cfg_height_pct = parse_int(val, g_cfg_height_pct, 5, 60);
            } else if (strcmp(key, "fps") == 0) {
                g_cfg_fps = parse_int(val, g_cfg_fps, 15, 60);
            } else if (strcmp(key, "colors") == 0) {
                snprintf(g_cfg_colors, sizeof(g_cfg_colors), "%s", val);
            } else if (strcmp(key, "color_start") == 0) {
                g_cfg_color_start = parse_color(val, g_cfg_color_start);
                g_cfg_color_start_set = 1;
            } else if (strcmp(key, "color_end") == 0) {
                g_cfg_color_end = parse_color(val, g_cfg_color_end);
                g_cfg_color_end_set = 1;
            }
        }
        fclose(f);
    }
    if (g_cfg_bars < 8)
        g_cfg_bars = 8;
    if (g_cfg_bars > MAX_BARS)
        g_cfg_bars = MAX_BARS;
    if (g_cfg_fps < 15)
        g_cfg_fps = 15;
    if (g_cfg_fps > 60)
        g_cfg_fps = 60;
    g_frame_interval_ms = 1000.0 / (double)g_cfg_fps;
    build_palette();
}

/* ------------------------------------------------------------------------- */
/* PCM ring buffer                                                           */
/* ------------------------------------------------------------------------- */

static void clear_ring(void)
{
    EnterCriticalSection(&g_pcm_cs);
    g_stream_frames = 0;
    g_stream_base_valid = 0;
    LeaveCriticalSection(&g_pcm_cs);
}

static void set_stream_base(double base_time)
{
    EnterCriticalSection(&g_pcm_cs);
    g_stream_base_time = base_time;
    g_stream_base_valid = 1;
    LeaveCriticalSection(&g_pcm_cs);
}

static void append_pcm(const unsigned char *data, int len, unsigned char *tail,
                       int *tail_len)
{
    for (int i = 0; i < len; i++) {
        if (g_pcm_drop) {
            *tail_len = 0;
            continue;
        }
        tail[(*tail_len)++] = data[i];
        if (*tail_len < BYTES_PER_FRAME)
            continue;
        int16_t l = (int16_t)(tail[0] | ((uint16_t)tail[1] << 8));
        int16_t r = (int16_t)(tail[2] | ((uint16_t)tail[3] << 8));
        *tail_len = 0;
        EnterCriticalSection(&g_pcm_cs);
        size_t idx = (size_t)(g_stream_frames % RING_FRAMES);
        g_ring[idx * 2] = l;
        g_ring[idx * 2 + 1] = r;
        g_stream_frames++;
        g_pcm_frames_seen++;
        LeaveCriticalSection(&g_pcm_cs);
    }
}

/* Snapshot FFT_SIZE frames ending at the given PCM frame index (output
 * timeline at 48 kHz), not at the newest burst written by ao=pcm. */
static int ring_snapshot_frame(double frame_pos, int16_t *out, int nframes)
{
    memset(out, 0, sizeof(int16_t) * 2 * (size_t)nframes);
    int count = 0;
    EnterCriticalSection(&g_pcm_cs);
    if (g_stream_base_valid && frame_pos >= 0.0) {
        int64_t received = g_stream_frames;
        int64_t end_idx = (int64_t)frame_pos;
        if (end_idx >= received)
            end_idx = received - 1;
        if (end_idx >= 0 && received > 0) {
            int64_t copy_start = end_idx - nframes + 1;
            if (copy_start < 0)
                copy_start = 0;
            int64_t oldest = received - RING_FRAMES;
            if (oldest < 0)
                oldest = 0;
            if (copy_start < oldest)
                copy_start = oldest;
            int64_t copy_count = end_idx - copy_start + 1;
            if (copy_count > nframes)
                copy_count = nframes;
            if (copy_count > 0) {
                int pad = nframes - (int)copy_count;
                for (int64_t i = 0; i < copy_count; i++) {
                    size_t idx = (size_t)((copy_start + i) % RING_FRAMES);
                    out[(pad + (int)i) * 2] = g_ring[idx * 2];
                    out[(pad + (int)i) * 2 + 1] = g_ring[idx * 2 + 1];
                }
                count = (int)copy_count;
            }
        }
    }
    LeaveCriticalSection(&g_pcm_cs);
    return count;
}

/* ------------------------------------------------------------------------- */
/* Named pipe PCM capture                                                    */
/* ------------------------------------------------------------------------- */

typedef struct {
    HANDLE pipe;
    HANDLE thread;
    HANDLE stop_event;
    HANDLE ov_event;
    char name[160];
    wchar_t wname[160];
    volatile LONG stop;
} PipeCtx;

static int wait_overlapped(PipeCtx *pc, OVERLAPPED *ov, DWORD *out)
{
    HANDLE hs[2] = {pc->stop_event, pc->ov_event};
    DWORD w = WaitForMultipleObjects(2, hs, FALSE, INFINITE);
    if (w == WAIT_OBJECT_0) {
        CancelIoEx(pc->pipe, ov);
        DWORD dummy = 0;
        GetOverlappedResult(pc->pipe, ov, &dummy, TRUE);
        return -1;
    }
    if (w == WAIT_OBJECT_0 + 1) {
        if (!GetOverlappedResult(pc->pipe, ov, out, TRUE)) {
            DWORD e = GetLastError();
            if (e == ERROR_BROKEN_PIPE || e == ERROR_PIPE_NOT_CONNECTED ||
                e == ERROR_OPERATION_ABORTED)
                return 0;
            return -2;
        }
        return 1;
    }
    return 0;
}

static int pipe_connect(PipeCtx *pc)
{
    OVERLAPPED ov;
    memset(&ov, 0, sizeof(ov));
    ov.hEvent = pc->ov_event;
    ResetEvent(pc->ov_event);
    BOOL ok = ConnectNamedPipe(pc->pipe, &ov);
    if (ok)
        return 1;
    DWORD e = GetLastError();
    if (e == ERROR_PIPE_CONNECTED)
        return 1;
    if (e == ERROR_IO_PENDING) {
        DWORD n = 0;
        int r = wait_overlapped(pc, &ov, &n);
        return r == 1 ? 1 : (r < 0 ? -1 : 0);
    }
    return InterlockedCompareExchange(&pc->stop, 0, 0) ? -1 : 0;
}

static int pipe_read(PipeCtx *pc, unsigned char *buf, DWORD size, DWORD *out)
{
    OVERLAPPED ov;
    memset(&ov, 0, sizeof(ov));
    ov.hEvent = pc->ov_event;
    ResetEvent(pc->ov_event);
    BOOL ok = ReadFile(pc->pipe, buf, size, out, &ov);
    if (ok)
        return 1;
    DWORD e = GetLastError();
    if (e == ERROR_IO_PENDING) {
        int r = wait_overlapped(pc, &ov, out);
        return r == 1 ? 1 : (r < 0 ? -1 : 0);
    }
    if (e == ERROR_BROKEN_PIPE || e == ERROR_PIPE_NOT_CONNECTED)
        return 0;
    return 0;
}

static DWORD WINAPI pipe_reader(void *arg)
{
    PipeCtx *pc = (PipeCtx *)arg;
    unsigned char buf[32768];
    unsigned char tail[BYTES_PER_FRAME];
    int tail_len = 0;

    while (!InterlockedCompareExchange(&pc->stop, 0, 0)) {
        int cr = pipe_connect(pc);
        if (cr < 0)
            break;
        if (cr == 0) {
            Sleep(10);
            continue;
        }
        log_line("pipe: client connected (%s)", pc->name);
        tail_len = 0;
        while (!InterlockedCompareExchange(&pc->stop, 0, 0)) {
            DWORD n = 0;
            int rr = pipe_read(pc, buf, sizeof(buf), &n);
            if (rr <= 0 || n == 0)
                break;
            append_pcm(buf, (int)n, tail, &tail_len);
        }
        if (InterlockedCompareExchange(&pc->stop, 0, 0))
            break;
        DisconnectNamedPipe(pc->pipe);
        log_line("pipe: client disconnected");
    }
    log_line("pipe: reader exit");
    return 0;
}

static int pipe_start(PipeCtx *pc)
{
    memset(pc, 0, sizeof(*pc));
    LONG id = InterlockedIncrement(&g_pipe_counter);
    DWORD pid = GetCurrentProcessId();
    snprintf(pc->name, sizeof(pc->name), "\\\\.\\pipe\\audioviz_%lu_%ld",
             (unsigned long)pid, (long)id);
    swprintf(pc->wname, 160, L"\\\\.\\pipe\\audioviz_%lu_%ld",
             (unsigned long)pid, (long)id);

    pc->pipe = CreateNamedPipeW(
        pc->wname, PIPE_ACCESS_INBOUND | FILE_FLAG_OVERLAPPED,
        PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT, 1, 65536, 65536, 0,
        NULL);
    if (pc->pipe == INVALID_HANDLE_VALUE) {
        pc->pipe = NULL;
        log_line("pipe: CreateNamedPipe failed %lu", GetLastError());
        return 0;
    }
    pc->stop_event = CreateEventW(NULL, TRUE, FALSE, NULL);
    pc->ov_event = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!pc->stop_event || !pc->ov_event) {
        log_line("pipe: CreateEvent failed %lu", GetLastError());
        if (pc->pipe)
            CloseHandle(pc->pipe);
        if (pc->stop_event)
            CloseHandle(pc->stop_event);
        if (pc->ov_event)
            CloseHandle(pc->ov_event);
        memset(pc, 0, sizeof(*pc));
        return 0;
    }
    InterlockedExchange(&pc->stop, 0);
    pc->thread = CreateThread(NULL, 0, pipe_reader, pc, 0, NULL);
    if (!pc->thread) {
        log_line("pipe: CreateThread failed %lu", GetLastError());
        CloseHandle(pc->pipe);
        CloseHandle(pc->stop_event);
        CloseHandle(pc->ov_event);
        memset(pc, 0, sizeof(*pc));
        return 0;
    }
    log_line("pipe: listening %s", pc->name);
    return 1;
}

static void pipe_stop(PipeCtx *pc)
{
    InterlockedExchange(&pc->stop, 1);
    if (pc->stop_event)
        SetEvent(pc->stop_event);
    if (pc->pipe)
        CancelIoEx(pc->pipe, NULL);
    if (pc->thread) {
        WaitForSingleObject(pc->thread, 3000);
        CloseHandle(pc->thread);
        pc->thread = NULL;
    }
    if (pc->pipe) {
        CloseHandle(pc->pipe);
        pc->pipe = NULL;
    }
    if (pc->stop_event) {
        CloseHandle(pc->stop_event);
        pc->stop_event = NULL;
    }
    if (pc->ov_event) {
        CloseHandle(pc->ov_event);
        pc->ov_event = NULL;
    }
}

/* ------------------------------------------------------------------------- */
/* Hidden libmpv helper                                                      */
/* ------------------------------------------------------------------------- */

static int control_still_wanted(int gen)
{
    EnterCriticalSection(&g_ctrl_cs);
    int ok = !InterlockedCompareExchange(&g_worker_stop, 0, 0) && g_enabled &&
             g_session_active && g_session_gen == gen;
    LeaveCriticalSection(&g_ctrl_cs);
    return ok;
}

static int control_snapshot(int *gen, char *path, size_t path_size)
{
    EnterCriticalSection(&g_ctrl_cs);
    int ok = !InterlockedCompareExchange(&g_worker_stop, 0, 0) && g_enabled &&
             g_session_active && g_session_path[0] != '\0';
    if (gen)
        *gen = g_session_gen;
    if (path && path_size)
        snprintf(path, path_size, "%s", g_session_path);
    LeaveCriticalSection(&g_ctrl_cs);
    return ok;
}

static mpv_handle *helper_create(const char *pipe_name)
{
    double t0 = now_ms();
    mpv_handle *h = mpv_create();
    if (!h) {
        log_line("helper: mpv_create failed");
        return NULL;
    }

    struct {
        const char *key;
        const char *val;
    } opts[] = {
        {"config", "no"},
        {"load-scripts", "no"},
        {"idle", "yes"},
        {"vo", "null"},
        {"vid", "no"},
        {"ao", "pcm"},
        {"ao-pcm-file", pipe_name},
        {"ao-pcm-waveheader", "no"},
        {"ao-pcm-append", "no"},
        {"audio", "auto"},
        {"audio-format", "s16"},
        {"audio-samplerate", "48000"},
        {"audio-channels", "stereo"},
        {"audio-display", "no"},
        {"lavfi-complex",
         "[aid1]asplit[a1][ao];[a1]showwaves=s=16x16:mode=cline:rate=60[vo]"},
        {"osc", "no"},
        {"ytdl", "no"},
        {"input-default-bindings", "no"},
        {"pause", "yes"},
        {"cache", "no"},
        {"osd-level", "0"},
        {"sub-auto", "no"},
        {"audio-file-auto", "no"},
        {"terminal", "no"},
        {"msg-level", "all=error"},
    };
    for (size_t i = 0; i < sizeof(opts) / sizeof(opts[0]); i++) {
        int r = mpv_set_option_string(h, opts[i].key, opts[i].val);
        if (r < 0) {
            log_line("helper: option %s=%s -> %d (%s)", opts[i].key,
                     opts[i].val, r, mpv_error_string(r));
        }
    }
    int r = mpv_initialize(h);
    if (r < 0) {
        log_line("helper: mpv_initialize -> %d (%s)", r, mpv_error_string(r));
        mpv_terminate_destroy(h);
        return NULL;
    }
    log_line("helper: created in %.1f ms (pipe=%s)", now_ms() - t0, pipe_name);
    return h;
}

static int helper_load_file(mpv_handle *h, const char *path, int gen, char *err,
                            size_t err_len)
{
    double t0 = now_ms();
    const char *args[] = {"loadfile", path, "replace", NULL};
    int r = mpv_command(h, args);
    if (r < 0) {
        snprintf(err, err_len, "loadfile %d (%s)", r, mpv_error_string(r));
        return 0;
    }
    mpv_set_property_string(h, "pause", "yes");
    while (now_ms() - t0 < 5000) {
        if (!control_still_wanted(gen)) {
            snprintf(err, err_len, "cancelled");
            return 0;
        }
        mpv_event *ev = mpv_wait_event(h, 0.01);
        if (ev->event_id == MPV_EVENT_FILE_LOADED) {
            return 1;
        }
        if (ev->event_id == MPV_EVENT_END_FILE) {
            mpv_event_end_file *ef = ev->data;
            if (ef && ef->reason == MPV_END_FILE_REASON_ERROR) {
                snprintf(err, err_len, "end-file error %d (%s)", ef->error,
                         mpv_error_string(ef->error));
            } else {
                snprintf(err, err_len, "end-file reason=%d",
                         ef ? (int)ef->reason : -1);
            }
            return 0;
        }
    }
    snprintf(err, err_len, "load timeout");
    return 0;
}

/* Seek hidden instance while paused and wait until position is close. */
static int hidden_seek_sync(mpv_handle *h, double target, int gen)
{
    mpv_set_property_string(h, "pause", "yes");
    InterlockedExchange(&g_pcm_drop, 1);
    clear_ring();
    double tpos_before = -1.0;
    mpv_get_property(h, "time-pos", MPV_FORMAT_DOUBLE, &tpos_before);
    char secs[32];
    snprintf(secs, sizeof(secs), "%.6f", target);
    const char *args[] = {"seek", secs, "absolute+exact", NULL};
    int r = mpv_command(h, args);
    if (r < 0) {
        log_line("sync: seek cmd failed %d (%s)", r, mpv_error_string(r));
        return 0;
    }
    /* lavfi showwaves may consume a small audio preroll while paused, so the
     * reported time-pos can sit a fraction behind/ahead of the target. Accept
     * a wider window but require evidence that the seek actually happened. */
    double t0 = now_ms();
    int saw_seeking = 0;
    int moved = 0;
    while (now_ms() - t0 < 800) {
        if (!control_still_wanted(gen))
            return 0;
        mpv_event *ev = mpv_wait_event(h, 0.005);
        if (ev->event_id == MPV_EVENT_END_FILE) {
            log_line("sync: seek ended/cancelled by END_FILE");
            return 0;
        }
        int seeking = 0;
        double tpos = -1;
        mpv_get_property(h, "seeking", MPV_FORMAT_FLAG, &seeking);
        mpv_get_property(h, "time-pos", MPV_FORMAT_DOUBLE, &tpos);
        if (seeking)
            saw_seeking = 1;
        if (tpos_before >= 0 && tpos >= 0 && fabs(tpos - tpos_before) > 0.001)
            moved = 1;
        if (!seeking && tpos >= 0 && fabs(tpos - target) <= 0.5 &&
            (saw_seeking || moved || fabs(tpos_before - target) <= 0.05))
            return 1;
    }
    return 0;
}

static void worker_teardown(mpv_handle **ph, PipeCtx *pc)
{
    if (*ph) {
        double t0 = now_ms();
        mpv_terminate_destroy(*ph);
        *ph = NULL;
        log_line("helper: destroyed in %.1f ms", now_ms() - t0);
    }
    pipe_stop(pc);
}

/* ------------------------------------------------------------------------- */
/* FFT + bar renderer                                                        */
/* ------------------------------------------------------------------------- */

typedef struct {
    double re[FFT_SIZE];
    double im[FFT_SIZE];
    float win[FFT_SIZE];
    float bars[MAX_BARS];
    int16_t pcm[FFT_SIZE * 2];
    unsigned char bar_b[MAX_BARS];
    unsigned char bar_g[MAX_BARS];
    unsigned char bar_r[MAX_BARS];
} RenderCtx;

static void fft_radix2(double *re, double *im, int n)
{
    for (int i = 1, j = 0; i < n; i++) {
        int bit = n >> 1;
        for (; j & bit; bit >>= 1)
            j ^= bit;
        j ^= bit;
        if (i < j) {
            double tr = re[i];
            re[i] = re[j];
            re[j] = tr;
            double ti = im[i];
            im[i] = im[j];
            im[j] = ti;
        }
    }
    for (int len = 2; len <= n; len <<= 1) {
        double ang = -2.0 * PI / (double)len;
        double wlen_c = cos(ang);
        double wlen_s = sin(ang);
        for (int i = 0; i < n; i += len) {
            double wc = 1.0, ws = 0.0;
            for (int j = 0; j < len / 2; j++) {
                double ur = re[i + j], ui = im[i + j];
                double vr = re[i + j + len / 2] * wc -
                            im[i + j + len / 2] * ws;
                double vi = re[i + j + len / 2] * ws +
                            im[i + j + len / 2] * wc;
                re[i + j] = ur + vr;
                im[i + j] = ui + vi;
                re[i + j + len / 2] = ur - vr;
                im[i + j + len / 2] = ui - vi;
                double nwc = wc * wlen_c - ws * wlen_s;
                double nws = wc * wlen_s + ws * wlen_c;
                wc = nwc;
                ws = nws;
            }
        }
    }
}

static void render_init(RenderCtx *rc)
{
    memset(rc, 0, sizeof(*rc));
    for (int i = 0; i < FFT_SIZE; i++)
        rc->win[i] = (float)(0.5 * (1.0 - cos(2.0 * PI * i / (FFT_SIZE - 1))));
    int n = g_cfg_bars;
    if (n < 8)
        n = 8;
    if (n > MAX_BARS)
        n = MAX_BARS;
    int stops = g_palette_count;
    if (stops < 2)
        stops = 2;
    const int a = 230;
    for (int i = 0; i < n; i++) {
        float t = n > 1 ? (float)i / (float)(n - 1) : 0.0f;
        float pos = t * (float)(stops - 1);
        int idx = (int)pos;
        if (idx < 0)
            idx = 0;
        if (idx > stops - 2)
            idx = stops - 2;
        float frac = pos - (float)idx;
        if (frac < 0.0f)
            frac = 0.0f;
        if (frac > 1.0f)
            frac = 1.0f;
        int c0 = g_palette[idx];
        int c1 = g_palette[idx + 1];
        int r0 = (c0 >> 16) & 0xFF, g0 = (c0 >> 8) & 0xFF, b0 = c0 & 0xFF;
        int r1 = (c1 >> 16) & 0xFF, g1 = (c1 >> 8) & 0xFF, b1 = c1 & 0xFF;
        int r_c = (int)(r0 + (r1 - r0) * frac + 0.5f);
        int g_c = (int)(g0 + (g1 - g0) * frac + 0.5f);
        int b_c = (int)(b0 + (b1 - b0) * frac + 0.5f);
        rc->bar_b[i] = (unsigned char)(b_c * a / 255);
        rc->bar_g[i] = (unsigned char)(g_c * a / 255);
        rc->bar_r[i] = (unsigned char)(r_c * a / 255);
    }
}

static void render_frame(RenderCtx *rc, unsigned char *canvas, int avail_frames)
{
    (void)avail_frames;
    for (int i = 0; i < FFT_SIZE; i++) {
        double mono =
            (double)((int)rc->pcm[i * 2] + (int)rc->pcm[i * 2 + 1]) * 0.5 /
            32768.0;
        rc->re[i] = mono * rc->win[i];
        rc->im[i] = 0.0;
    }
    fft_radix2(rc->re, rc->im, FFT_SIZE);

    int nbars = g_cfg_bars;
    if (nbars < 8)
        nbars = 8;
    if (nbars > MAX_BARS)
        nbars = MAX_BARS;
    const double f_min = 40.0;
    const double f_max = 16000.0;
    for (int i = 0; i < nbars; i++) {
        double f0 = f_min * pow(f_max / f_min, (double)i / (double)nbars);
        double f1 =
            f_min * pow(f_max / f_min, (double)(i + 1) / (double)nbars);
        int k0 = (int)ceil(f0 * FFT_SIZE / SAMPLE_RATE);
        int k1 = (int)floor(f1 * FFT_SIZE / SAMPLE_RATE);
        if (k0 < 1)
            k0 = 1;
        if (k1 < k0)
            k1 = k0;
        if (k1 > FFT_SIZE / 2 - 1)
            k1 = FFT_SIZE / 2 - 1;
        double mag2 = 0.0;
        for (int k = k0; k <= k1; k++) {
            double m2 = rc->re[k] * rc->re[k] + rc->im[k] * rc->im[k];
            if (m2 > mag2)
                mag2 = m2;
        }
        double mag = sqrt(mag2) / (FFT_SIZE * 0.5);
        double db = 20.0 * log10(mag + 1e-9);
        double target = (db + 60.0) / 60.0;
        if (target < 0.0)
            target = 0.0;
        if (target > 1.0)
            target = 1.0;
        float cur = rc->bars[i];
        float tgt = (float)target;
        if (tgt > cur)
            rc->bars[i] = cur * 0.35f + tgt * 0.65f;
        else
            rc->bars[i] = cur * 0.86f + tgt * 0.14f;
    }

    memset(canvas, 0, (size_t)CANVAS_W * CANVAS_H * 4);
    const int margin_x = 10;
    const int margin_y = 6;
    const int gap = 2;
    int usable = CANVAS_W - margin_x * 2;
    int maxh = CANVAS_H - margin_y * 2;
    for (int i = 0; i < nbars; i++) {
        int x0 = margin_x + (int)((long long)i * usable / nbars);
        int x1 = margin_x + (int)((long long)(i + 1) * usable / nbars) - gap;
        if (x1 <= x0)
            x1 = x0 + 1;
        int h = (int)(rc->bars[i] * maxh + 0.5f);
        if (h < 0)
            h = 0;
        if (h > maxh)
            h = maxh;
        if (h == 0)
            continue;
        const int a = 230;
        unsigned char bp = rc->bar_b[i];
        unsigned char gp = rc->bar_g[i];
        unsigned char rp = rc->bar_r[i];
        int y0 = CANVAS_H - margin_y - h;
        int yend = CANVAS_H - margin_y;
        for (int y = y0; y < yend; y++) {
            unsigned char *p = canvas + ((size_t)y * CANVAS_W + x0) * 4;
            for (int x = x0; x < x1; x++) {
                p[0] = bp;
                p[1] = gp;
                p[2] = rp;
                p[3] = (unsigned char)a;
                p += 4;
            }
        }
    }
}

/* ------------------------------------------------------------------------- */
/* Worker thread                                                             */
/* ------------------------------------------------------------------------- */

static DWORD WINAPI viz_worker(void *unused)
{
    (void)unused;
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);

    RenderCtx *rc = calloc(1, sizeof(*rc));
    if (!rc)
        return 1;
    render_init(rc);

    mpv_handle *h = NULL;
    PipeCtx pipe;
    memset(&pipe, 0, sizeof(pipe));
    int loaded_gen = -1;
    int failed_gen = -1;
    char loaded_path[2048] = "";
    int hidden_paused = 1;
    int resync_pending = 1;
    double last_speed = -1.0;
    double last_seek_ms = -10000.0;
    double last_render_ms = 0.0;
    double last_status_ms = now_ms();
    uint64_t frames_rendered = 0;
    double map_media = 0.0;   /* media time at map_frame */
    double map_frame = 0.0;   /* PCM output frame index at map_media */
    double map_speed = 1.0;   /* media seconds per output second */
    double last_main_pos = -1.0;

    unsigned char *canvas = g_canvas_worker;

    while (!InterlockedCompareExchange(&g_worker_stop, 0, 0)) {
        WaitForSingleObject(g_ctrl_event, 5);

        int gen = 0;
        char want_path[2048] = "";
        int want = control_snapshot(&gen, want_path, sizeof(want_path));

        if (!want) {
            if (h || pipe.pipe) {
                log_line("worker: stop session");
                worker_teardown(&h, &pipe);
            }
            loaded_gen = -1;
            loaded_path[0] = '\0';
            hidden_paused = 1;
            resync_pending = 1;
            last_render_ms = 0.0;
            last_main_pos = -1.0;
            continue;
        }

        if (gen == failed_gen) {
            /* Hidden instance failed/ended; still watch main position so a
             * loop-file restart (or backward seek) can revive it. */
            int mpaused = 1, mseeking = 0;
            double mpos = -1.0;
            mpv_get_property(g_mpv, "pause", MPV_FORMAT_FLAG, &mpaused);
            mpv_get_property(g_mpv, "seeking", MPV_FORMAT_FLAG, &mseeking);
            if (mpv_get_property(g_mpv, "audio-pts", MPV_FORMAT_DOUBLE,
                                 &mpos) < 0 ||
                mpos < 0)
                mpv_get_property(g_mpv, "time-pos", MPV_FORMAT_DOUBLE,
                                 &mpos);
            if (!mseeking && mpos >= 0 && last_main_pos >= 0 &&
                mpos + 0.5 < last_main_pos) {
                log_line("sync: main jumped back %.3f -> %.3f (revive)",
                         last_main_pos, mpos);
                failed_gen = -1;
                last_main_pos = mpos;
                resync_pending = 1;
                continue;
            }
            if (mpos >= 0)
                last_main_pos = mpos;
            Sleep(20);
            continue;
        }

        if (!h || loaded_gen != gen || strcmp(loaded_path, want_path) != 0) {
            if (h || pipe.pipe)
                worker_teardown(&h, &pipe);
            loaded_gen = -1;
            loaded_path[0] = '\0';
            hidden_paused = 1;
            resync_pending = 1;
            last_speed = -1.0;
            last_main_pos = -1.0;
            InterlockedExchange(&g_pcm_drop, 1);
            clear_ring();
            if (!pipe_start(&pipe)) {
                failed_gen = gen;
                Sleep(100);
                continue;
            }
            h = helper_create(pipe.name);
            if (!h) {
                pipe_stop(&pipe);
                failed_gen = gen;
                Sleep(100);
                continue;
            }
            mpv_set_property_string(h, "pause", "yes");
            double t0 = now_ms();
            char lerr[192] = "";
            if (!helper_load_file(h, want_path, gen, lerr, sizeof(lerr))) {
                log_line("worker: load failed (%s): %s", want_path, lerr);
                worker_teardown(&h, &pipe);
                failed_gen = gen;
                Sleep(100);
                continue;
            }
            log_line("worker: loaded in %.0f ms gen=%d path=%s",
                     now_ms() - t0, gen, want_path);
            snprintf(loaded_path, sizeof(loaded_path), "%s", want_path);
            loaded_gen = gen;
            hidden_paused = 1;
            resync_pending = 1;
            last_speed = -1.0;
            last_render_ms = 0.0;
            continue;
        }

        /* Drain hidden events; detect END_FILE. */
        int hidden_ended = 0;
        while (h) {
            mpv_event *ev = mpv_wait_event(h, 0);
            if (ev->event_id == MPV_EVENT_NONE)
                break;
            if (ev->event_id == MPV_EVENT_END_FILE) {
                mpv_event_end_file *ef = ev->data;
                log_line("hidden: end-file reason=%d error=%d",
                         ef ? (int)ef->reason : -1, ef ? ef->error : 0);
                hidden_ended = 1;
            }
        }
        if (hidden_ended) {
            worker_teardown(&h, &pipe);
            loaded_gen = -1;
            loaded_path[0] = '\0';
            hidden_paused = 1;
            resync_pending = 1;
            failed_gen = gen;
            continue;
        }

        int main_paused = 1;
        int main_seeking = 0;
        double speed = 1.0;
        double main_pos = -1.0;
        mpv_get_property(g_mpv, "pause", MPV_FORMAT_FLAG, &main_paused);
        mpv_get_property(g_mpv, "seeking", MPV_FORMAT_FLAG, &main_seeking);
        if (mpv_get_property(g_mpv, "speed", MPV_FORMAT_DOUBLE, &speed) < 0)
            speed = 1.0;
        if (mpv_get_property(g_mpv, "audio-pts", MPV_FORMAT_DOUBLE,
                             &main_pos) < 0 ||
            main_pos < 0)
            mpv_get_property(g_mpv, "time-pos", MPV_FORMAT_DOUBLE, &main_pos);

        int jumped_back = 0;
        if (!main_seeking && main_pos >= 0 && last_main_pos >= 0 &&
            main_pos + 0.5 < last_main_pos) {
            log_line("sync: main position jumped back %.3f -> %.3f",
                     last_main_pos, main_pos);
            if (h || pipe.pipe)
                worker_teardown(&h, &pipe);
            loaded_gen = -1;
            loaded_path[0] = '\0';
            failed_gen = -1;
            hidden_paused = 1;
            resync_pending = 1;
            InterlockedExchange(&g_pcm_drop, 1);
            clear_ring();
            jumped_back = 1;
        }
        if (main_pos >= 0)
            last_main_pos = main_pos;
        if (jumped_back)
            continue;

        if (!hidden_paused && (main_paused || main_seeking)) {
            mpv_set_property_string(h, "pause", "yes");
            hidden_paused = 1;
            InterlockedExchange(&g_pcm_drop, 1);
            clear_ring();
            log_line("sync: pause (paused=%d seeking=%d pos=%.3f)", main_paused,
                     main_seeking, main_pos);
        }
        if (main_paused || main_seeking) {
            resync_pending = 1;
            continue; /* freeze last displayed frame */
        }

        if (fabs(speed - last_speed) > 0.001) {
            double hpos_now = -1.0;
            mpv_get_property(h, "time-pos", MPV_FORMAT_DOUBLE, &hpos_now);
            if (hpos_now >= 0) {
                /* Keep the playback-frame mapping continuous; the received
                 * stream may include the ao=pcm preroll burst ahead of time. */
                double new_frame =
                    map_frame +
                    (hpos_now - map_media) *
                        ((double)SAMPLE_RATE / (map_speed > 0.05 ? map_speed : 1.0));
                map_media = hpos_now;
                map_frame = new_frame;
            }
            map_speed = speed > 0.05 ? speed : 1.0;
            char sp[32];
            snprintf(sp, sizeof(sp), "%.3f", speed);
            mpv_set_property_string(h, "speed", sp);
            last_speed = speed;
            log_line("sync: speed=%.3f (map frame=%.0f media=%.3f)", speed,
                     map_frame, map_media);
        }

        int need_resync = resync_pending;
        if (!need_resync && main_pos >= 0) {
            double hpos = -1.0;
            if (mpv_get_property(h, "time-pos", MPV_FORMAT_DOUBLE, &hpos) >= 0 &&
                hpos >= 0 && fabs(hpos - main_pos) > 0.45 &&
                now_ms() - last_seek_ms > 600.0)
                need_resync = 1;
        }
        if (need_resync) {
            double target = main_pos >= 0 ? main_pos : 0.0;
            int ok = hidden_seek_sync(h, target, gen);
            if (!control_still_wanted(gen))
                continue;
            if (ok) {
                double hpos = -1.0;
                mpv_get_property(h, "time-pos", MPV_FORMAT_DOUBLE, &hpos);
                clear_ring();
                set_stream_base(hpos >= 0 ? hpos : target);
                map_media = hpos >= 0 ? hpos : target;
                map_frame = 0.0;
                map_speed = speed > 0.05 ? speed : 1.0;
                InterlockedExchange(&g_pcm_drop, 0);
                mpv_set_property_string(h, "pause", "no");
                hidden_paused = 0;
                resync_pending = 0;
                last_seek_ms = now_ms();
                log_line("sync: play/seek target=%.3f -> tpos=%.3f speed=%.2f",
                         target, hpos, map_speed);
            } else {
                log_line("sync: seek failed/timeout target=%.3f", target);
                Sleep(20);
                continue;
            }
        }

        double now = now_ms();
        if (now - last_render_ms >= g_frame_interval_ms) {
            double hpos = -1.0;
            mpv_get_property(h, "time-pos", MPV_FORMAT_DOUBLE, &hpos);
            double target_frame =
                map_frame + (hpos - map_media) * ((double)SAMPLE_RATE / map_speed);
            int avail = ring_snapshot_frame(target_frame, rc->pcm, FFT_SIZE);
            render_frame(rc, canvas, avail);
            unsigned char *old_front = NULL;
            EnterCriticalSection(&g_frame_cs);
            old_front = g_canvas_front;
            g_canvas_front = canvas;
            g_canvas_worker = old_front;
            g_frame_ready = 1;
            LeaveCriticalSection(&g_frame_cs);
            canvas = old_front;
            mpv_wakeup(g_mpv);
            frames_rendered++;
            last_render_ms = now;
        }
        if (now - last_status_ms >= 1000.0) {
            uint64_t pcm_frames = 0;
            int64_t stream_frames = 0;
            EnterCriticalSection(&g_pcm_cs);
            pcm_frames = g_pcm_frames_seen;
            stream_frames = g_stream_frames;
            LeaveCriticalSection(&g_pcm_cs);
            double hpos = -1.0;
            mpv_get_property(h, "time-pos", MPV_FORMAT_DOUBLE, &hpos);
            double target_frame =
                map_frame + (hpos - map_media) * ((double)SAMPLE_RATE / map_speed);
            log_line("status: frames=%llu pcm_frames=%llu stream=%lld "
                     "target=%.0f hpos=%.3f main=%.3f paused=%d",
                     (unsigned long long)frames_rendered,
                     (unsigned long long)pcm_frames,
                     (long long)stream_frames, target_frame, hpos, main_pos,
                     hidden_paused);
            last_status_ms = now;
        }
    }

    if (h || pipe.pipe)
        worker_teardown(&h, &pipe);
    free(rc);
    return 0;
}

/* ------------------------------------------------------------------------- */
/* Main-thread overlay                                                       */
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

static int overlay_add_frame(unsigned char *pixels)
{
    int64_t ow = 0, oh = 0;
    if (mpv_get_property(g_mpv, "osd-width", MPV_FORMAT_INT64, &ow) < 0)
        ow = 0;
    if (mpv_get_property(g_mpv, "osd-height", MPV_FORMAT_INT64, &oh) < 0)
        oh = 0;
    if (ow <= 0 || oh <= 0) {
        ow = 960;
        oh = 540;
    }
    int dw = 0, dh = 0;
    {
        int h = (int)(oh * g_cfg_height_pct / 100);
        if (h < 16)
            h = 16;
        int w = h * CANVAS_W / CANVAS_H;
        int maxw = (int)(ow * 92 / 100);
        if (w > maxw) {
            w = maxw;
            h = w * CANVAS_H / CANVAS_W;
        }
        if (h < 2)
            h = 2;
        dw = w;
        dh = h;
    }
    int margin_bottom = (int)(oh * 6 / 100);
    int x = (int)((ow - dw) / 2);
    int y = (int)(oh - dh - margin_bottom);
    if (y < 0)
        y = 0;

    if (x != g_overlay_last_x || y != g_overlay_last_y ||
        dw != g_overlay_last_dw || dh != g_overlay_last_dh) {
        log_line("overlay geometry: osd=%lldx%lld box=%d,%d %dx%d (src %dx%d)",
                 (long long)ow, (long long)oh, x, y, dw, dh, CANVAS_W,
                 CANVAS_H);
        g_overlay_last_x = x;
        g_overlay_last_y = y;
        g_overlay_last_dw = dw;
        g_overlay_last_dh = dh;
    }

    char file_arg[32], x_s[24], y_s[24], w_s[24], h_s[24];
    char stride_s[24], cw_s[24], ch_s[24], dw_s[24], dh_s[24];
    snprintf(file_arg, sizeof(file_arg), "&%llu",
             (unsigned long long)(uintptr_t)pixels);
    snprintf(x_s, sizeof(x_s), "%d", x);
    snprintf(y_s, sizeof(y_s), "%d", y);
    snprintf(w_s, sizeof(w_s), "%d", dw);
    snprintf(h_s, sizeof(h_s), "%d", dh);
    snprintf(stride_s, sizeof(stride_s), "%d", CANVAS_W * 4);
    snprintf(cw_s, sizeof(cw_s), "%d", CANVAS_W);
    snprintf(ch_s, sizeof(ch_s), "%d", CANVAS_H);
    snprintf(dw_s, sizeof(dw_s), "%d", dw);
    snprintf(dh_s, sizeof(dh_s), "%d", dh);

    const char *args[] = {
        "overlay-add", OVERLAY_ID, x_s, y_s, file_arg, "0",
        "bgra", cw_s, ch_s, stride_s, dw_s, dh_s, NULL,
    };
    return mpv_command(g_mpv, (const char **)args);
}

static int should_display(void)
{
    EnterCriticalSection(&g_ctrl_cs);
    int ok = g_enabled && g_session_active;
    LeaveCriticalSection(&g_ctrl_cs);
    return ok;
}

static void process_frame(void)
{
    if (!should_display()) {
        EnterCriticalSection(&g_frame_cs);
        g_frame_ready = 0;
        LeaveCriticalSection(&g_frame_cs);
        remove_overlay();
        return;
    }

    EnterCriticalSection(&g_frame_cs);
    if (g_frame_ready && g_canvas_front) {
        double t0 = now_ms();
        int r = overlay_add_frame(g_canvas_front);
        double ms = now_ms() - t0;
        g_overlay_cmds++;
        g_overlay_ms_total += ms;
        if (ms > g_overlay_ms_max)
            g_overlay_ms_max = ms;
        g_overlay_active = (r >= 0);
        if (g_overlay_cmds <= 2 || (g_overlay_cmds % 120) == 0) {
            log_line("overlay: #%llu -> %d %.2f ms (avg %.2f max %.2f)",
                     (unsigned long long)g_overlay_cmds, r, ms,
                     g_overlay_ms_total / (double)g_overlay_cmds,
                     g_overlay_ms_max);
        }
        g_frame_ready = 0;
    }
    LeaveCriticalSection(&g_frame_cs);
}

static void restore_force_window(void)
{
    if (!g_force_win_applied)
        return;
    mpv_set_property_string(g_mpv, "force-window",
                            g_force_win_saved ? g_force_win_orig : "no");
    g_force_win_applied = 0;
}

static void handle_file_loaded(void)
{
    char *path = mpv_get_property_string(g_mpv, "path");
    char *vid = mpv_get_property_string(g_mpv, "vid");
    char *aid = mpv_get_property_string(g_mpv, "aid");
    int has_video = vid && vid[0] && strcmp(vid, "no") != 0;
    int has_audio = aid && aid[0] && strcmp(aid, "no") != 0;
    int local = path && path[0] && !strstr(path, "://");
    int coverart = 0;
    if (has_video) {
        if (mpv_get_property(g_mpv, "current-tracks/video/albumart",
                             MPV_FORMAT_FLAG, &coverart) < 0 || !coverart)
            mpv_get_property(g_mpv, "current-tracks/video/image",
                             MPV_FORMAT_FLAG, &coverart);
    }
    int pure_audio = local && (!has_video || coverart) && has_audio;
    log_line("file-loaded: path=%s vid=%s aid=%s coverart=%d pure_audio=%d",
             path ? path : "(null)", vid ? vid : "(null)",
             aid ? aid : "(null)", coverart, pure_audio);

    if (pure_audio) {
        if (!g_force_win_applied) {
            mpv_set_property_string(g_mpv, "force-window", "yes");
            g_force_win_applied = 1;
        }
    } else {
        restore_force_window();
    }

    EnterCriticalSection(&g_frame_cs);
    g_frame_ready = 0;
    LeaveCriticalSection(&g_frame_cs);
    remove_overlay();

    EnterCriticalSection(&g_ctrl_cs);
    g_session_gen++;
    g_session_active = pure_audio ? 1 : 0;
    g_session_path[0] = '\0';
    if (pure_audio)
        snprintf(g_session_path, sizeof(g_session_path), "%s", path);
    LeaveCriticalSection(&g_ctrl_cs);
    if (g_ctrl_event)
        SetEvent(g_ctrl_event);

    mpv_free(vid);
    mpv_free(aid);
    mpv_free(path);
}

static void handle_end_file(void)
{
    log_line("end-file");
    restore_force_window();
    EnterCriticalSection(&g_frame_cs);
    g_frame_ready = 0;
    LeaveCriticalSection(&g_frame_cs);
    remove_overlay();
    EnterCriticalSection(&g_ctrl_cs);
    g_session_active = 0;
    g_session_gen++;
    g_session_path[0] = '\0';
    LeaveCriticalSection(&g_ctrl_cs);
    if (g_ctrl_event)
        SetEvent(g_ctrl_event);
}

static void handle_message(mpv_event_client_message *msg)
{
    if (!msg || msg->num_args <= 0 || !msg->args || !msg->args[0])
        return;
    const char *cmd = msg->args[0];
    const char *arg = msg->num_args > 1 ? msg->args[1] : NULL;
    log_line("client-message: %s %s", cmd, arg ? arg : "");
    if (strcmp(cmd, "audioviz-toggle") == 0) {
        int next = g_enabled;
        if (!arg || _stricmp(arg, "toggle") == 0)
            next = !g_enabled;
        else
            next = parse_bool(arg, g_enabled);
        EnterCriticalSection(&g_ctrl_cs);
        g_enabled = next;
        LeaveCriticalSection(&g_ctrl_cs);
        if (!g_enabled) {
            EnterCriticalSection(&g_frame_cs);
            g_frame_ready = 0;
            LeaveCriticalSection(&g_frame_cs);
            remove_overlay();
        }
        if (g_ctrl_event)
            SetEvent(g_ctrl_event);
        char text[64];
        snprintf(text, sizeof(text), "audioviz: %s",
                 g_enabled ? "enabled" : "disabled");
        const char *args[] = {"show-text", text, "1500", NULL};
        mpv_command(g_mpv, (const char **)args);
    } else if (strcmp(cmd, "audioviz-version") == 0) {
        char text[96];
        snprintf(text, sizeof(text), "audioviz %s", PLUGIN_VERSION);
        const char *args[] = {"show-text", text, "2000", NULL};
        mpv_command(g_mpv, (const char **)args);
    }
}

__declspec(dllexport) int mpv_open_cplugin(mpv_handle *handle)
{
    g_mpv = handle;
    QueryPerformanceFrequency(&g_qpc_freq);

    if (!symbols_ok()) {
        fprintf(stderr, "[audioviz] missing mpv client symbols\n");
        return 0;
    }

    char log_path[1024];
    if (expand_path(handle, "~~/logs/audioviz.log", log_path,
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

    InitializeCriticalSection(&g_ctrl_cs);
    InitializeCriticalSection(&g_pcm_cs);
    InitializeCriticalSection(&g_frame_cs);
    g_ring = calloc((size_t)RING_FRAMES * CHANNELS, sizeof(int16_t));
    g_canvas_worker = calloc((size_t)CANVAS_W * CANVAS_H * 4, 1);
    g_canvas_front = calloc((size_t)CANVAS_W * CANVAS_H * 4, 1);
    g_ctrl_event = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (!g_ring || !g_canvas_worker || !g_canvas_front || !g_ctrl_event) {
        log_line("init: allocation failed");
        return 0;
    }

    log_line("loaded %s client=%s api=%lu enabled=%d bars=%d height=%d%% "
             "fps=%d palette=%d (%06x..%06x)",
             PLUGIN_VERSION, mpv_client_name(handle),
             mpv_client_api_version(), g_enabled, g_cfg_bars, g_cfg_height_pct,
             g_cfg_fps, g_palette_count, g_palette[0],
             g_palette[g_palette_count > 0 ? g_palette_count - 1 : 0]);

    {
        char *fw = mpv_get_property_string(handle, "force-window");
        if (fw) {
            snprintf(g_force_win_orig, sizeof(g_force_win_orig), "%s", fw);
            g_force_win_saved = 1;
            mpv_free(fw);
        }
    }

    g_worker_thread = CreateThread(NULL, 0, viz_worker, NULL, 0, NULL);
    if (!g_worker_thread) {
        log_line("worker: CreateThread failed %lu", GetLastError());
    }

    while (1) {
        mpv_event *event = mpv_wait_event(handle, -1);
        if (event->event_id == MPV_EVENT_NONE) {
            process_frame();
            continue;
        }
        switch (event->event_id) {
        case MPV_EVENT_FILE_LOADED:
            handle_file_loaded();
            break;
        case MPV_EVENT_END_FILE:
            handle_end_file();
            break;
        case MPV_EVENT_CLIENT_MESSAGE:
            handle_message((mpv_event_client_message *)event->data);
            break;
        case MPV_EVENT_SHUTDOWN:
            log_line("event: shutdown");
            goto shutdown;
        default:
            break;
        }
        process_frame();
    }

shutdown:
    remove_overlay();
    restore_force_window();
    EnterCriticalSection(&g_ctrl_cs);
    InterlockedExchange(&g_worker_stop, 1);
    LeaveCriticalSection(&g_ctrl_cs);
    if (g_ctrl_event)
        SetEvent(g_ctrl_event);
    if (g_worker_thread) {
        DWORD w = WaitForSingleObject(g_worker_thread, 5000);
        if (w != WAIT_OBJECT_0)
            log_line("shutdown: worker wait=%lu", w);
        CloseHandle(g_worker_thread);
        g_worker_thread = NULL;
    }
    log_line("stats: overlay_cmds=%llu avg=%.2fms max=%.2fms",
             (unsigned long long)g_overlay_cmds,
             g_overlay_cmds ? g_overlay_ms_total / (double)g_overlay_cmds : 0.0,
             g_overlay_ms_max);
    if (g_ctrl_event) {
        CloseHandle(g_ctrl_event);
        g_ctrl_event = NULL;
    }
    free(g_ring);
    free(g_canvas_worker);
    free(g_canvas_front);
    g_ring = NULL;
    g_canvas_worker = NULL;
    g_canvas_front = NULL;
    DeleteCriticalSection(&g_frame_cs);
    DeleteCriticalSection(&g_pcm_cs);
    DeleteCriticalSection(&g_ctrl_cs);
    if (g_log) {
        fclose(g_log);
        g_log = NULL;
    }
    return 0;
}
