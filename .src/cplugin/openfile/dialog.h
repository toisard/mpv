/*
 * openfile 共享定义（插件 openfile.c 与 helper openfile-dialog.c 共用）
 */
#ifndef OPENFILE_DIALOG_H
#define OPENFILE_DIALOG_H

#include <windows.h>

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

#define OPENFILE_MAX_FILES 256
#define OPENFILE_PATH_CAP 4096

/* 解析 "open" / "sub" / "audio"（未知值按 open 处理） */
static inline ActionKind openfile_parse_action(const wchar_t *s)
{
    if (!s)
        return ACTION_OPEN;
    if (_wcsicmp(s, L"sub") == 0)
        return ACTION_SUB;
    if (_wcsicmp(s, L"audio") == 0)
        return ACTION_AUDIO;
    return ACTION_OPEN;
}

/* 动作对应的命令行/日志名 */
static inline const char *openfile_action_name(ActionKind kind)
{
    return kind == ACTION_SUB ? "sub" : kind == ACTION_AUDIO ? "audio" : "open";
}

/*
 * 弹出系统文件对话框并收集所选路径。
 * 调用前需在当前线程初始化 COM（helper 进程 ACP=936，desktop.ini 的 GBK
 * 名称可正常显示）。
 */
DialogResult dialog_run(HWND owner, ActionKind kind);
void dialog_result_free(DialogResult *res);

#endif
