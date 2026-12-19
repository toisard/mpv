/*
 * openfile-dialog helper
 *
 * 独立进程弹出系统文件对话框（进程 ACP=936，能正确显示 desktop.ini 中的
 * GBK LocalizedResourceName）。参数：
 *   openfile-dialog.exe <open|sub|audio> <result-file> [parent-pid]
 * 结果写入 result-file（UTF-16LE 无 BOM，首行数量，其后每行一个路径；取消时为 0）。
 * 退出码 0 表示正常结束，非 0 表示出错。
 * 若给出 parent-pid，父进程退出时结束自身并清理结果文件，避免残留进程/临时文件。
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
#include <objbase.h>
#include <stdio.h>
#include <wchar.h>

#include "dialog.h"

/*
 * 父进程监视：在独立线程中等待父进程退出；父进程退出时本进程也退出，
 * 避免对话框与临时结果文件残留。对话框在另一个线程显示，因此这里直接
 * TerminateProcess 结束整个 helper（线程拥有 parent 句柄，进程结束时释放）。
 */
static DWORD WINAPI parent_watch_thread(void *param)
{
    HANDLE parent = (HANDLE)param;
    WaitForSingleObject(parent, INFINITE);
    TerminateProcess(GetCurrentProcess(), 5);
    return 0;
}

static int watch_parent(DWORD parent_pid)
{
    if (!parent_pid)
        return 0;
    HANDLE parent = OpenProcess(SYNCHRONIZE, FALSE, parent_pid);
    if (!parent)
        return 0;
    HANDLE t = CreateThread(NULL, 0, parent_watch_thread, parent, 0, NULL);
    if (t) {
        /* 线程使用 parent 句柄，交给它保持到进程结束 */
        CloseHandle(t);
        return 1;
    }
    CloseHandle(parent);
    return 0;
}

int wmain(int argc, wchar_t **argv)
{
    if (argc < 3)
        return 2;

    ActionKind kind = openfile_parse_action(argv[1]);
    const wchar_t *out_path = argv[2];
    DWORD parent_pid = argc > 3 ? (DWORD)_wtoi(argv[3]) : 0;

    watch_parent(parent_pid);

    if (FAILED(CoInitializeEx(NULL, COINIT_APARTMENTTHREADED)))
        return 3;

    DialogResult res = dialog_run(NULL, kind);

    /* 写结果文件：首行数量，其后每行一个路径（UTF-16LE 无 BOM，CRLF）。
     * 全部用宽字符函数输出，不能与 fprintf 混用（流方向会变）。 */
    FILE *f = NULL;
    if (FAILED(_wfopen_s(&f, out_path, L"wb")) || !f) {
        dialog_result_free(&res);
        CoUninitialize();
        return 4;
    }
    fwprintf(f, L"%d\r\n", res.count);
    for (int i = 0; i < res.count; i++) {
        fputws(res.paths[i], f);
        fputws(L"\r\n", f);
    }
    if (ferror(f)) {
        fclose(f);
        DeleteFileW(out_path);
        dialog_result_free(&res);
        CoUninitialize();
        return 5;
    }
    fclose(f);
    dialog_result_free(&res);
    CoUninitialize();
    return 0;
}
