/*
 * openfile cplugin
 *
 * Windows file dialog helper for mpv:
 *   - 三个动作：打开媒体文件（可多选）、添加字幕、添加音轨
 *   - 收到 script-message-to openfile <action> 后，后台线程启动 DLL 所在目录上一级的
 *     openfile-helper\openfile-dialog.exe 弹出系统文件对话框（独立进程 ACP=936，避免 mpv 的
 *     activeCodePage=UTF-8 导致 desktop.ini 中 GBK 名称乱码）
 *   - 后台线程读取结果后经队列交给脚本线程，由脚本线程执行 mpv 命令（不阻塞事件循环）
 *   - 纯 C，不依赖 FFmpeg/Lua，不写磁盘缓存
 */
#define _CRT_SECURE_NO_WARNINGS
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif

#include <windows.h>
#include <wchar.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <mpv/client.h>

#include "dialog.h"

#define PLUGIN_VERSION "1.1.1"
#define LOG_TRUNCATE_BYTES (2 * 1024 * 1024)

static mpv_handle *g_mpv;
static FILE *g_log;
static SRWLOCK g_log_lock = SRWLOCK_INIT;
static int g_log_lines;
static wchar_t g_helper_path[OPENFILE_PATH_CAP];

/* 后台对话框线程与结果队列 */
typedef struct {
    ActionKind kind;
    int count;
    wchar_t **paths;
} PendingResult;

typedef struct {
    CRITICAL_SECTION cs;
    HANDLE thread;
    HANDLE request_event;
    volatile LONG exit_flag;
    volatile LONG running;
    ActionKind req_kind;
    int req_present;
    PendingResult result;
    int result_ready;
} DialogContext;

static DialogContext g_dlg;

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
        fprintf(stderr, "[openfile] %s\n", msg);
    }
    ReleaseSRWLockExclusive(&g_log_lock);
}

static int symbols_ok(void)
{
    return mpv_create && mpv_initialize && mpv_terminate_destroy &&
           mpv_set_option_string && mpv_set_property_string &&
           mpv_get_property_string && mpv_command && mpv_command_node &&
           mpv_free && mpv_free_node_contents && mpv_error_string &&
           mpv_wait_event && mpv_wakeup && mpv_client_name &&
           mpv_client_api_version;
}

static int utf8_to_wide(const char *src, wchar_t *dst, int dst_count)
{
    if (!src || !dst || dst_count <= 0)
        return 0;
    return MultiByteToWideChar(CP_UTF8, 0, src, -1, dst, dst_count) > 0;
}

static char *wide_to_utf8_alloc(const wchar_t *src)
{
    if (!src)
        return NULL;
    int need = WideCharToMultiByte(CP_UTF8, 0, src, -1, NULL, 0, NULL, NULL);
    if (need <= 0)
        return NULL;
    char *out = malloc((size_t)need);
    if (!out)
        return NULL;
    WideCharToMultiByte(CP_UTF8, 0, src, -1, out, need, NULL, NULL);
    return out;
}

static int expand_path(const char *input, char *out, size_t out_size)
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
    int r = mpv_command_node(g_mpv, &args, &result);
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

static void show_text(const char *text)
{
    const char *args[] = {"show-text", text, "2000", NULL};
    mpv_command(g_mpv, args);
}

static void locate_helper(void)
{
    g_helper_path[0] = L'\0';
    HMODULE self = NULL;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                                GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            (LPCWSTR)(const void *)&locate_helper, &self))
        return;
    wchar_t path[OPENFILE_PATH_CAP];
    DWORD n = GetModuleFileNameW(self, path, OPENFILE_PATH_CAP);
    if (n == 0 || n >= OPENFILE_PATH_CAP)
        return;
    wchar_t *slash = wcsrchr(path, L'\\');
    if (!slash)
        return;
    *slash = L'\0';
    wchar_t *parent = wcsrchr(path, L'\\');
    if (parent)
        *parent = L'\0';
    swprintf(g_helper_path, OPENFILE_PATH_CAP,
             L"%ls\\openfile-helper\\openfile-dialog.exe", path);
}

/* ------------------------------------------------------------------------- */
/* Result handling (script thread)                                           */
/* ------------------------------------------------------------------------- */

static void free_paths(wchar_t **paths, int count)
{
    if (!paths)
        return;
    for (int i = 0; i < count; i++)
        free(paths[i]);
    free(paths);
}

/* 读取 helper 写入的结果文件（UTF-16LE 无 BOM：首行数量，其后每行一个路径）。
 * 返回读到的路径数；格式异常时 *out_error 置 1（与“取消/0 个文件”区分）。 */
static int read_result_file(const wchar_t *path, wchar_t ***out_paths,
                            int *out_error)
{
    *out_paths = NULL;
    *out_error = 0;
    FILE *f = NULL;
    if (FAILED(_wfopen_s(&f, path, L"rb")) || !f) {
        *out_error = 1;
        return 0;
    }

    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (size <= 0 || (size & 1)) {
        fclose(f);
        *out_error = 1;
        return 0;
    }
    wchar_t *buf = malloc((size_t)size + sizeof(wchar_t));
    if (!buf) {
        fclose(f);
        *out_error = 1;
        return 0;
    }
    size_t got = fread(buf, 1, (size_t)size, f);
    fclose(f);
    if (got != (size_t)size) {
        free(buf);
        *out_error = 1;
        return 0;
    }
    buf[size / 2] = L'\0';

    /* 去掉可能的 BOM */
    wchar_t *p = buf;
    if (*p == 0xFEFF)
        p++;

    /* 首行必须是纯数字（允许空格），否则视为损坏 */
    wchar_t *nl = wcschr(p, L'\n');
    if (!nl) {
        free(buf);
        *out_error = 1;
        return 0;
    }
    int count = 0;
    int digits = 0;
    for (wchar_t *q = p; q < nl; q++) {
        if (*q == L'\r' || *q == L' ' || *q == L'\t')
            continue;
        if (*q < L'0' || *q > L'9') {
            free(buf);
            *out_error = 1;
            return 0;
        }
        if (count < 100000)
            count = count * 10 + (int)(*q - L'0');
        digits++;
    }
    if (!digits) {
        free(buf);
        *out_error = 1;
        return 0;
    }
    if (count > OPENFILE_MAX_FILES)
        count = OPENFILE_MAX_FILES;

    p = nl + 1;
    wchar_t **paths = calloc(count ? (size_t)count : 1, sizeof(wchar_t *));
    if (!paths) {
        free(buf);
        *out_error = 1;
        return 0;
    }
    int n = 0;
    while (*p && n < count) {
        wchar_t *e = wcschr(p, L'\n');
        size_t len = e ? (size_t)(e - p) : wcslen(p);
        while (len > 0 && (p[len - 1] == L'\r' || p[len - 1] == L'\n'))
            len--;
        if (len > 0) {
            wchar_t *copy = malloc((len + 1) * sizeof(wchar_t));
            if (!copy)
                break;
            wmemcpy(copy, p, len);
            copy[len] = L'\0';
            paths[n++] = copy;
        }
        if (!e)
            break;
        p = e + 1;
    }
    free(buf);
    *out_paths = paths;
    return n;
}

static void execute_result(ActionKind kind, wchar_t **paths, int count)
{
    const char *verb = openfile_action_name(kind);
    log_line("action %s: %d file(s)", verb, count);

    if (count == 0) {
        show_text("已取消");
        return;
    }

    int ok_count = 0;
    for (int i = 0; i < count; i++) {
        char *utf8 = wide_to_utf8_alloc(paths[i]);
        if (!utf8)
            continue;
        int r = -1;
        if (kind == ACTION_OPEN) {
            /* 多选：全部加入播放列表，第一个立即播放，其余排在后面 */
            const char *args[] = {"loadfile", utf8, i == 0 ? "replace" : "append",
                                  NULL};
            r = mpv_command(g_mpv, args);
        } else if (kind == ACTION_SUB) {
            const char *args[] = {"sub-add", utf8, "auto", NULL};
            r = mpv_command(g_mpv, args);
        } else {
            const char *args[] = {"audio-add", utf8, "auto", NULL};
            r = mpv_command(g_mpv, args);
        }
        log_line("  %s -> %d (%s)", utf8, r,
                 r < 0 ? mpv_error_string(r) : "ok");
        if (r >= 0)
            ok_count++;
        free(utf8);
    }

    char text[128];
    if (ok_count == count) {
        snprintf(text, sizeof(text), "已处理 %d 个文件", ok_count);
    } else {
        snprintf(text, sizeof(text), "已处理 %d/%d 个文件", ok_count, count);
    }
    show_text(text);
}

/* 取回后台线程的结果并执行（脚本线程调用） */
static void process_result(void)
{
    PendingResult res = {0};
    int has = 0;
    EnterCriticalSection(&g_dlg.cs);
    if (g_dlg.result_ready) {
        res.kind = g_dlg.result.kind;
        res.count = g_dlg.result.count;
        res.paths = g_dlg.result.paths;
        g_dlg.result.paths = NULL;
        g_dlg.result.count = 0;
        g_dlg.result_ready = 0;
        has = 1;
    }
    LeaveCriticalSection(&g_dlg.cs);
    if (!has)
        return;
    execute_result(res.kind, res.paths, res.count);
    free_paths(res.paths, res.count);
}

/* ------------------------------------------------------------------------- */
/* Dialog thread                                                             */
/* ------------------------------------------------------------------------- */

/* 启动 helper 并等待其结束，返回 helper 退出码（失败返回 -1） */
static DWORD run_helper(ActionKind kind, const wchar_t *result_path)
{
    wchar_t cmdline[OPENFILE_PATH_CAP * 2];
    if (g_helper_path[0] == L'\0')
        return (DWORD)-1;
    int len = swprintf(cmdline, OPENFILE_PATH_CAP * 2,
                       L"\"%ls\" %hs \"%ls\" %lu", g_helper_path,
                       openfile_action_name(kind), result_path,
                       (unsigned long)GetCurrentProcessId());
    if (len < 0 || len >= OPENFILE_PATH_CAP * 2)
        return (DWORD)-1;

    log_line("helper: %ls", cmdline);
    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    memset(&si, 0, sizeof(si));
    si.cb = sizeof(si);
    memset(&pi, 0, sizeof(pi));
    if (!CreateProcessW(g_helper_path, cmdline, NULL, NULL, FALSE,
                        CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
        log_line("helper: CreateProcess failed %lu", GetLastError());
        return (DWORD)-1;
    }
    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD code = 0;
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return code;
}

static void handle_request(ActionKind kind)
{
    wchar_t result_path[MAX_PATH];
    result_path[0] = L'\0';
    DWORD n = GetTempPathW(MAX_PATH, result_path);
    if (n == 0 || n >= MAX_PATH) {
        log_line("helper: GetTempPathW failed %lu", GetLastError());
        EnterCriticalSection(&g_dlg.cs);
        g_dlg.result.kind = kind;
        g_dlg.result.count = 0;
        g_dlg.result.paths = NULL;
        g_dlg.result_ready = 1;
        LeaveCriticalSection(&g_dlg.cs);
        return;
    }
    swprintf(result_path + n, MAX_PATH - n, L"openfile-%lu-%lu.tmp",
             (unsigned long)GetCurrentProcessId(),
             (unsigned long)GetTickCount64());
    DeleteFileW(result_path);

    DWORD code = run_helper(kind, result_path);
    log_line("helper: exit %lu", (unsigned long)code);

    wchar_t **paths = NULL;
    int count = 0;
    int format_error = 0;
    if (code == 0) {
        count = read_result_file(result_path, &paths, &format_error);
        if (format_error)
            log_line("helper: result file invalid");
    }
    DeleteFileW(result_path);

    EnterCriticalSection(&g_dlg.cs);
    if (g_dlg.result_ready) {
        free_paths(g_dlg.result.paths, g_dlg.result.count);
        g_dlg.result.paths = NULL;
        g_dlg.result.count = 0;
    }
    if (format_error) {
        log_line("helper: result parse error");
        g_dlg.result.kind = kind;
        g_dlg.result.count = 0;
        g_dlg.result.paths = NULL;
    } else {
        g_dlg.result.kind = kind;
        g_dlg.result.count = count;
        g_dlg.result.paths = paths;
        paths = NULL;
    }
    g_dlg.result_ready = 1;
    LeaveCriticalSection(&g_dlg.cs);
    free_paths(paths, count);

    mpv_wakeup(g_mpv);
}

static DWORD WINAPI dialog_thread(void *unused)
{
    (void)unused;
    while (!InterlockedCompareExchange(&g_dlg.exit_flag, 0, 0)) {
        WaitForSingleObject(g_dlg.request_event, 50);
        if (InterlockedCompareExchange(&g_dlg.exit_flag, 0, 0))
            break;

        ActionKind kind = ACTION_OPEN;
        int has_req = 0;
        EnterCriticalSection(&g_dlg.cs);
        if (g_dlg.req_present) {
            kind = g_dlg.req_kind;
            g_dlg.req_present = 0;
            has_req = 1;
        }
        LeaveCriticalSection(&g_dlg.cs);
        if (!has_req)
            continue;

        handle_request(kind);
        InterlockedExchange(&g_dlg.running, 0);
    }
    return 0;
}

static void request_dialog(ActionKind kind)
{
    if (!g_dlg.thread || !g_dlg.request_event) {
        log_line("dialog: thread unavailable");
        show_text("无法启动文件对话框");
        return;
    }
    if (InterlockedCompareExchange(&g_dlg.running, 1, 0) != 0) {
        log_line("dialog: already running");
        show_text("对话框已打开");
        return;
    }
    EnterCriticalSection(&g_dlg.cs);
    g_dlg.req_kind = kind;
    g_dlg.req_present = 1;
    LeaveCriticalSection(&g_dlg.cs);
    SetEvent(g_dlg.request_event);
}

static void handle_client_message(mpv_event_client_message *msg)
{
    if (!msg || msg->num_args <= 0 || !msg->args || !msg->args[0])
        return;
    const char *cmd = msg->args[0];
    const char *arg = msg->num_args > 1 ? msg->args[1] : NULL;
    log_line("client-message: %s %s", cmd, arg ? arg : "");

    if (strcmp(cmd, "openfile") == 0 || strcmp(cmd, "open") == 0) {
        ActionKind kind = ACTION_OPEN;
        if (arg) {
            if (_stricmp(arg, "sub") == 0 || _stricmp(arg, "subtitle") == 0)
                kind = ACTION_SUB;
            else if (_stricmp(arg, "audio") == 0)
                kind = ACTION_AUDIO;
        }
        request_dialog(kind);
    } else if (strcmp(cmd, "openfile-sub") == 0) {
        request_dialog(ACTION_SUB);
    } else if (strcmp(cmd, "openfile-audio") == 0) {
        request_dialog(ACTION_AUDIO);
    } else if (strcmp(cmd, "openfile-version") == 0) {
        char text[96];
        snprintf(text, sizeof(text), "openfile %s", PLUGIN_VERSION);
        show_text(text);
    }
}

__declspec(dllexport) int mpv_open_cplugin(mpv_handle *handle)
{
    g_mpv = handle;
    if (!symbols_ok()) {
        fprintf(stderr, "[openfile] missing mpv client symbols\n");
        return 0;
    }

    char log_path[1024];
    if (expand_path("~~/logs/openfile.log", log_path, sizeof(log_path))) {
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
    locate_helper();
    log_line("loaded %s client=%s api=%lu helper=%ls", PLUGIN_VERSION,
             mpv_client_name(handle), mpv_client_api_version(), g_helper_path);

    InitializeCriticalSection(&g_dlg.cs);
    g_dlg.request_event = CreateEventW(NULL, FALSE, FALSE, NULL);
    g_dlg.thread = CreateThread(NULL, 0, dialog_thread, NULL, 0, NULL);
    if (!g_dlg.thread)
        log_line("dialog: CreateThread failed %lu", GetLastError());

    while (1) {
        mpv_event *event = mpv_wait_event(handle, -1);
        if (event->event_id == MPV_EVENT_NONE) {
            process_result();
            continue;
        }
        switch (event->event_id) {
        case MPV_EVENT_CLIENT_MESSAGE:
            handle_client_message((mpv_event_client_message *)event->data);
            break;
        case MPV_EVENT_SHUTDOWN:
            log_line("event: shutdown");
            goto shutdown;
        default:
            break;
        }
        process_result();
    }

shutdown:
    InterlockedExchange(&g_dlg.exit_flag, 1);
    if (g_dlg.request_event)
        SetEvent(g_dlg.request_event);
    if (g_dlg.thread) {
        WaitForSingleObject(g_dlg.thread, 5000);
        CloseHandle(g_dlg.thread);
    }
    EnterCriticalSection(&g_dlg.cs);
    free_paths(g_dlg.result.paths, g_dlg.result.count);
    g_dlg.result.paths = NULL;
    g_dlg.result.count = 0;
    g_dlg.result_ready = 0;
    LeaveCriticalSection(&g_dlg.cs);
    if (g_dlg.request_event) {
        CloseHandle(g_dlg.request_event);
        g_dlg.request_event = NULL;
    }
    DeleteCriticalSection(&g_dlg.cs);

    if (g_log) {
        fflush(g_log);
        fclose(g_log);
        g_log = NULL;
    }
    return 0;
}
