/*
 * openfile cplugin
 *
 * Windows file dialog helper for mpv:
 *   - native IFileOpenDialog (Windows Vista+/Windows 10/11 style)
 *   - three actions: open media file(s), add subtitle(s), add audio track(s)
 *   - commands received via script-message-to openfile <action>
 *   - dialog runs on its own STA UI thread; results are executed on the
 *     script thread via mpv_command
 *   - pure C, no FFmpeg/Lua dependency, no disk cache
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
#include <knownfolders.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <shlwapi.h>
#include <wchar.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <mpv/client.h>

#define PLUGIN_VERSION "1.0.0"
#define LOG_TRUNCATE_BYTES (2 * 1024 * 1024)
#define MAX_FILES 256
#define PATH_CAP 4096

typedef enum {
    ACTION_OPEN = 0,
    ACTION_SUB,
    ACTION_AUDIO,
} ActionKind;

typedef struct {
    ActionKind kind;
    int count;
    wchar_t **paths;
} DialogResult;

typedef struct {
    HWND hwnd;
    HANDLE thread;
    HANDLE ready_event;
    HANDLE request_event;
    volatile LONG exit_flag;
    CRITICAL_SECTION cs;
    ActionKind req_kind;
    int req_present;
    DialogResult result;
    int result_ready;
} UiContext;

static mpv_handle *g_mpv;
static FILE *g_log;
static SRWLOCK g_log_lock = SRWLOCK_INIT;
static int g_log_lines;
static UiContext g_ui;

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

/* ------------------------------------------------------------------------- */
/* Dialog result queue                                                       */
/* ------------------------------------------------------------------------- */

static void free_result(DialogResult *res)
{
    if (!res)
        return;
    for (int i = 0; i < res->count; i++)
        free(res->paths[i]);
    free(res->paths);
    res->paths = NULL;
    res->count = 0;
}

/* ------------------------------------------------------------------------- */
/* UI thread: STA + IFileOpenDialog                                          */
/* ------------------------------------------------------------------------- */

static const wchar_t *SUBTITLE_EXTS[] = {
    L"*.srt", L"*.ass", L"*.ssa", L"*.vtt", L"*.sub", L"*.idx", L"*.sup",
    L"*.lrc", L"*.pgs", NULL,
};

static const wchar_t *AUDIO_EXTS[] = {
    L"*.mp3", L"*.flac", L"*.aac", L"*.m4a", L"*.opus", L"*.ogg", L"*.wav",
    L"*.wma", L"*.ape", L"*.alac", L"*.ac3", L"*.eac3", L"*.dts", L"*.thd",
    NULL,
};

static const wchar_t *MEDIA_EXTS[] = {
    L"*.mkv", L"*.mp4", L"*.avi", L"*.mov", L"*.wmv", L"*.flv", L"*.ts",
    L"*.m2ts", L"*.webm", L"*.mpg", L"*.mpeg", L"*.m4v", L"*.rmvb", L"*.3gp",
    L"*.mp3", L"*.flac", L"*.wav", L"*.aac", L"*.m4a", L"*.opus", L"*.ogg",
    L"*.wma", L"*.jpg", L"*.png", L"*.bmp", L"*.gif",
    NULL,
};

static wchar_t *join_wildcards(const wchar_t *const *exts)
{
    size_t total = 1;
    for (int i = 0; exts[i]; i++)
        total += wcslen(exts[i]) + 1;
    wchar_t *out = malloc(total * sizeof(wchar_t));
    if (!out)
        return NULL;
    out[0] = L'\0';
    for (int i = 0; exts[i]; i++) {
        if (i)
            wcscat(out, L";");
        wcscat(out, exts[i]);
    }
    return out;
}

static void build_videos_dir(wchar_t *out, int out_count)
{
    out[0] = L'\0';
    wchar_t *home = NULL;
    if (FAILED(SHGetKnownFolderPath(&FOLDERID_Videos, 0, NULL, &home)) ||
        !home) {
        if (home)
            CoTaskMemFree(home);
        SHGetKnownFolderPath(&FOLDERID_Profile, 0, NULL, &home);
    }
    if (home) {
        wcsncpy(out, home, (size_t)out_count - 1);
        out[out_count - 1] = L'\0';
        CoTaskMemFree(home);
    }
}

static void add_filter(COMDLG_FILTERSPEC *items, int *n, const wchar_t *name,
                       wchar_t **spec_buf, const wchar_t *const *exts)
{
    wchar_t *joined = join_wildcards(exts);
    if (!joined)
        return;
    items[*n].pszName = name;
    items[*n].pszSpec = joined;
    spec_buf[*n] = joined;
    (*n)++;
}

static DialogResult show_dialog(HWND owner, ActionKind kind)
{
    DialogResult res = {0};
    res.kind = kind;

    HRESULT hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (FAILED(hr)) {
        log_line("dialog: CoInitializeEx failed 0x%08lx", (unsigned long)hr);
        return res;
    }

    IFileOpenDialog *dlg = NULL;
    hr = CoCreateInstance(&CLSID_FileOpenDialog, NULL, CLSCTX_INPROC_SERVER,
                          &IID_IFileOpenDialog, (void **)&dlg);
    if (FAILED(hr) || !dlg) {
        log_line("dialog: CoCreateInstance failed 0x%08lx", (unsigned long)hr);
        CoUninitialize();
        return res;
    }

    DWORD opts = 0;
    if (SUCCEEDED(dlg->lpVtbl->GetOptions(dlg, &opts))) {
        opts |= FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST | FOS_PATHMUSTEXIST;
        if (kind == ACTION_OPEN)
            opts |= FOS_ALLOWMULTISELECT;
        dlg->lpVtbl->SetOptions(dlg, opts);
    }

    switch (kind) {
    case ACTION_SUB:
        dlg->lpVtbl->SetTitle(dlg, L"添加字幕");
        break;
    case ACTION_AUDIO:
        dlg->lpVtbl->SetTitle(dlg, L"添加音轨");
        break;
    default:
        dlg->lpVtbl->SetTitle(dlg, L"打开文件");
        break;
    }

    /* Filters */
    COMDLG_FILTERSPEC filters[4] = {0};
    wchar_t *spec_buf[4] = {0};
    int nf = 0;
    if (kind == ACTION_SUB) {
        add_filter(filters, &nf, L"字幕文件", spec_buf, SUBTITLE_EXTS);
        add_filter(filters, &nf, L"所有文件", spec_buf, (const wchar_t *const[]){L"*.*", NULL});
    } else if (kind == ACTION_AUDIO) {
        add_filter(filters, &nf, L"音频文件", spec_buf, AUDIO_EXTS);
        add_filter(filters, &nf, L"所有文件", spec_buf, (const wchar_t *const[]){L"*.*", NULL});
    } else {
        add_filter(filters, &nf, L"媒体文件", spec_buf, MEDIA_EXTS);
        add_filter(filters, &nf, L"所有文件", spec_buf, (const wchar_t *const[]){L"*.*", NULL});
    }
    dlg->lpVtbl->SetFileTypes(dlg, (UINT)nf, filters);
    dlg->lpVtbl->SetFileTypeIndex(dlg, 1);

    /* Initial folder: user's Videos directory */
    wchar_t videos[PATH_CAP];
    build_videos_dir(videos, PATH_CAP);
    if (videos[0]) {
        IShellItem *folder = NULL;
        if (SUCCEEDED(SHCreateItemFromParsingName(videos, NULL, &IID_IShellItem,
                                                  (void **)&folder)) &&
            folder) {
            dlg->lpVtbl->SetDefaultFolder(dlg, folder);
            folder->lpVtbl->Release(folder);
        }
    }

    hr = dlg->lpVtbl->Show(dlg, owner);
    if (FAILED(hr)) {
        log_line("dialog: Show failed 0x%08lx", (unsigned long)hr);
        for (int i = 0; i < nf; i++)
            free(spec_buf[i]);
        dlg->lpVtbl->Release(dlg);
        CoUninitialize();
        return res;
    }

    IFileOpenDialog *multi = NULL;
    if (kind == ACTION_OPEN) {
        dlg->lpVtbl->QueryInterface(dlg, &IID_IFileOpenDialog,
                                   (void **)&multi);
    }
    IShellItemArray *items = NULL;
    if (kind == ACTION_OPEN && multi) {
        if (FAILED(multi->lpVtbl->GetResults(multi, &items)) || !items)
            items = NULL;
    } else {
        IShellItem *item = NULL;
        if (SUCCEEDED(dlg->lpVtbl->GetResult(dlg, &item)) && item) {
            SHCreateShellItemArrayFromShellItem(item, &IID_IShellItemArray,
                                                (void **)&items);
            item->lpVtbl->Release(item);
        }
    }

    if (items) {
        DWORD count = 0;
        items->lpVtbl->GetCount(items, &count);
        if (count > MAX_FILES)
            count = MAX_FILES;
        res.paths = calloc(count ? count : 1, sizeof(wchar_t *));
        if (res.paths) {
            for (DWORD i = 0; i < count; i++) {
                IShellItem *item = NULL;
                if (FAILED(items->lpVtbl->GetItemAt(items, i, &item)) || !item)
                    continue;
                PWSTR pws = NULL;
                if (SUCCEEDED(item->lpVtbl->GetDisplayName(item,
                                                           SIGDN_FILESYSPATH,
                                                           &pws)) &&
                    pws) {
                    size_t len = wcslen(pws) + 1;
                    wchar_t *copy = malloc(len * sizeof(wchar_t));
                    if (copy) {
                        wmemcpy(copy, pws, len);
                        res.paths[res.count++] = copy;
                    }
                    CoTaskMemFree(pws);
                }
                item->lpVtbl->Release(item);
            }
        }
        items->lpVtbl->Release(items);
    }

    if (multi)
        multi->lpVtbl->Release(multi);
    for (int i = 0; i < nf; i++)
        free(spec_buf[i]);
    dlg->lpVtbl->Release(dlg);
    CoUninitialize();
    return res;
}

static DWORD WINAPI ui_thread(void *unused)
{
    (void)unused;
    /* Register a message-only window so PostMessage can wake this thread */
    WNDCLASSW wc = {0};
    wc.lpfnWndProc = DefWindowProcW;
    wc.hInstance = GetModuleHandleW(NULL);
    wc.lpszClassName = L"openfile_ui_msg";
    RegisterClassW(&wc);
    HWND msgwin = CreateWindowExW(0, wc.lpszClassName, L"", 0, 0, 0, 0, 0,
                                  HWND_MESSAGE, NULL, wc.hInstance, NULL);
    g_ui.hwnd = msgwin;
    SetEvent(g_ui.ready_event);

    while (1) {
        MSG msg;
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        WaitForSingleObject(g_ui.request_event, 50);
        if (InterlockedCompareExchange(&g_ui.exit_flag, 0, 0))
            break;

        ActionKind kind = ACTION_OPEN;
        int has_req = 0;
        EnterCriticalSection(&g_ui.cs);
        if (g_ui.req_present) {
            kind = g_ui.req_kind;
            g_ui.req_present = 0;
            has_req = 1;
        }
        LeaveCriticalSection(&g_ui.cs);
        if (!has_req)
            continue;

        DialogResult res = show_dialog(NULL, kind);
        EnterCriticalSection(&g_ui.cs);
        if (g_ui.result_ready)
            free_result(&g_ui.result);
        g_ui.result = res;
        g_ui.result_ready = 1;
        LeaveCriticalSection(&g_ui.cs);
        mpv_wakeup(g_mpv);
    }
    if (msgwin)
        DestroyWindow(msgwin);
    UnregisterClassW(wc.lpszClassName, wc.hInstance);
    return 0;
}

/* ------------------------------------------------------------------------- */
/* mpv side                                                                  */
/* ------------------------------------------------------------------------- */

static void request_dialog(ActionKind kind)
{
    EnterCriticalSection(&g_ui.cs);
    g_ui.req_kind = kind;
    g_ui.req_present = 1;
    LeaveCriticalSection(&g_ui.cs);
    SetEvent(g_ui.request_event);
}

static void execute_result(DialogResult *res)
{
    const char *verb = "open";
    if (res->kind == ACTION_SUB)
        verb = "sub";
    else if (res->kind == ACTION_AUDIO)
        verb = "audio";
    log_line("action %s: %d file(s)", verb, res->count);

    if (res->count == 0) {
        show_text("已取消");
        return;
    }

    int ok_count = 0;
    for (int i = 0; i < res->count; i++) {
        char *utf8 = wide_to_utf8_alloc(res->paths[i]);
        if (!utf8)
            continue;
        int r = -1;
        if (res->kind == ACTION_OPEN) {
            const char *args[] = {"loadfile", utf8, "replace", NULL};
            r = mpv_command(g_mpv, args);
        } else if (res->kind == ACTION_SUB) {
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
    if (ok_count == res->count) {
        snprintf(text, sizeof(text), "已处理 %d 个文件", ok_count);
    } else {
        snprintf(text, sizeof(text), "已处理 %d/%d 个文件", ok_count,
                 res->count);
    }
    show_text(text);
}

static ActionKind parse_action(const char *s)
{
    if (!s)
        return ACTION_OPEN;
    if (_stricmp(s, "sub") == 0 || _stricmp(s, "subtitle") == 0)
        return ACTION_SUB;
    if (_stricmp(s, "audio") == 0)
        return ACTION_AUDIO;
    return ACTION_OPEN;
}

static void handle_client_message(mpv_event_client_message *msg)
{
    if (!msg || msg->num_args <= 0 || !msg->args || !msg->args[0])
        return;
    const char *cmd = msg->args[0];
    const char *arg = msg->num_args > 1 ? msg->args[1] : NULL;
    log_line("client-message: %s %s", cmd, arg ? arg : "");

    if (strcmp(cmd, "openfile") == 0 || strcmp(cmd, "open") == 0) {
        request_dialog(parse_action(arg));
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

static int process_result(void)
{
    int handled = 0;
    EnterCriticalSection(&g_ui.cs);
    if (g_ui.result_ready) {
        DialogResult res = g_ui.result;
        memset(&g_ui.result, 0, sizeof(g_ui.result));
        g_ui.result_ready = 0;
        LeaveCriticalSection(&g_ui.cs);
        execute_result(&res);
        free_result(&res);
        handled = 1;
    } else {
        LeaveCriticalSection(&g_ui.cs);
    }
    return handled;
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
    log_line("loaded %s client=%s api=%lu", PLUGIN_VERSION,
             mpv_client_name(handle), mpv_client_api_version());

    InitializeCriticalSection(&g_ui.cs);
    g_ui.ready_event = CreateEventW(NULL, TRUE, FALSE, NULL);
    g_ui.request_event = CreateEventW(NULL, FALSE, FALSE, NULL);
    g_ui.thread = CreateThread(NULL, 0, ui_thread, NULL, 0, NULL);
    if (g_ui.thread && g_ui.ready_event)
        WaitForSingleObject(g_ui.ready_event, 2000);
    if (!g_ui.thread)
        log_line("ui: CreateThread failed %lu", GetLastError());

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
    InterlockedExchange(&g_ui.exit_flag, 1);
    if (g_ui.request_event)
        SetEvent(g_ui.request_event);
    if (g_ui.thread) {
        WaitForSingleObject(g_ui.thread, 5000);
        CloseHandle(g_ui.thread);
    }
    EnterCriticalSection(&g_ui.cs);
    if (g_ui.result_ready)
        free_result(&g_ui.result);
    LeaveCriticalSection(&g_ui.cs);
    if (g_ui.ready_event)
        CloseHandle(g_ui.ready_event);
    if (g_ui.request_event)
        CloseHandle(g_ui.request_event);
    DeleteCriticalSection(&g_ui.cs);

    if (g_log) {
        fflush(g_log);
        fclose(g_log);
        g_log = NULL;
    }
    return 0;
}
