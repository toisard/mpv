/*
 * openfile dialog core: IFileOpenDialog on a plain (ACP=936) process.
 *
 * 说明：mpv.exe 的清单启用了 activeCodePage=UTF-8，进程 ANSI 代码页为 65001。
 * Explorer 的 desktop.ini 里 LocalizedResourceName 使用 GBK 编码，在 UTF-8 代码页
 * 的进程里会被错误解码。因此对话框放在不带该清单的 helper 进程里弹出（ACP=936），
 * 由 openfile.c 通过进程间调用取得结果。
 */
#include "dialog.h"

#include <knownfolders.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <shlwapi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#define MAX_FILES OPENFILE_MAX_FILES
#define PATH_CAP OPENFILE_PATH_CAP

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

static void collect_items(IFileOpenDialog *dlg, ActionKind kind,
                          DialogResult *res)
{
    IFileOpenDialog *multi = NULL;
    if (kind == ACTION_OPEN)
        dlg->lpVtbl->QueryInterface(dlg, &IID_IFileOpenDialog,
                                    (void **)&multi);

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
    if (!items) {
        if (multi)
            multi->lpVtbl->Release(multi);
        return;
    }

    DWORD count = 0;
    items->lpVtbl->GetCount(items, &count);
    if (count > MAX_FILES)
        count = MAX_FILES;
    res->paths = calloc(count ? count : 1, sizeof(wchar_t *));
    if (res->paths) {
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
                    res->paths[res->count++] = copy;
                }
                CoTaskMemFree(pws);
            }
            item->lpVtbl->Release(item);
        }
    }
    items->lpVtbl->Release(items);
    if (multi)
        multi->lpVtbl->Release(multi);
}

DialogResult dialog_run(HWND owner, ActionKind kind)
{
    DialogResult res = {0};
    res.kind = kind;

    IFileOpenDialog *dlg = NULL;
    HRESULT hr = CoCreateInstance(&CLSID_FileOpenDialog, NULL,
                                  CLSCTX_INPROC_SERVER, &IID_IFileOpenDialog,
                                  (void **)&dlg);
    if (FAILED(hr) || !dlg)
        return res;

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

    COMDLG_FILTERSPEC filters[4] = {0};
    wchar_t *spec_buf[4] = {0};
    int nf = 0;
    if (kind == ACTION_SUB) {
        add_filter(filters, &nf, L"字幕文件", spec_buf, SUBTITLE_EXTS);
        add_filter(filters, &nf, L"所有文件", spec_buf,
                   (const wchar_t *const[]){L"*.*", NULL});
    } else if (kind == ACTION_AUDIO) {
        add_filter(filters, &nf, L"音频文件", spec_buf, AUDIO_EXTS);
        add_filter(filters, &nf, L"所有文件", spec_buf,
                   (const wchar_t *const[]){L"*.*", NULL});
    } else {
        add_filter(filters, &nf, L"媒体文件", spec_buf, MEDIA_EXTS);
        add_filter(filters, &nf, L"所有文件", spec_buf,
                   (const wchar_t *const[]){L"*.*", NULL});
    }
    dlg->lpVtbl->SetFileTypes(dlg, (UINT)nf, filters);
    dlg->lpVtbl->SetFileTypeIndex(dlg, 1);

    /* 初始目录固定为当前用户的 Videos 目录（不记忆上次位置） */
    wchar_t videos[PATH_CAP];
    build_videos_dir(videos, PATH_CAP);
    if (videos[0]) {
        IShellItem *folder = NULL;
        if (SUCCEEDED(SHCreateItemFromParsingName(videos, NULL,
                                                  &IID_IShellItem,
                                                  (void **)&folder)) &&
            folder) {
            dlg->lpVtbl->SetFolder(dlg, folder);
            folder->lpVtbl->Release(folder);
        }
    }

    hr = dlg->lpVtbl->Show(dlg, owner);
    if (SUCCEEDED(hr))
        collect_items(dlg, kind, &res);

    for (int i = 0; i < nf; i++)
        free(spec_buf[i]);
    dlg->lpVtbl->Release(dlg);
    return res;
}

void dialog_result_free(DialogResult *res)
{
    if (!res)
        return;
    for (int i = 0; i < res->count; i++)
        free(res->paths[i]);
    free(res->paths);
    res->paths = NULL;
    res->count = 0;
}
