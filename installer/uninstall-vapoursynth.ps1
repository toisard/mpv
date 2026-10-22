#Requires -Version 5.1
<#
.SYNOPSIS
    卸载当前 mpv 的 VapourSynth 运行时和 VSSCRIPT_PATH。

.DESCRIPTION
    默认只删除 vapoursynth 运行时和指向它的 VSSCRIPT_PATH 用户环境变量。
    加 -RemoveConfig 时同时删除 portable_config\vs、vs-interp.lua 和 input.conf 中的插帧快捷键。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File installer\uninstall-vapoursynth.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File installer\uninstall-vapoursynth.ps1 -RemoveConfig
#>
[CmdletBinding()]
param(
    [switch]$RemoveConfig
)

$ErrorActionPreference = "Stop"

$MpvDir = Split-Path -Parent $PSScriptRoot
$VsRoot = Join-Path $MpvDir "vapoursynth"

$current = [Environment]::GetEnvironmentVariable("VSSCRIPT_PATH", "User")
if ($current -and $current.StartsWith($VsRoot, [StringComparison]::OrdinalIgnoreCase)) {
    [Environment]::SetEnvironmentVariable("VSSCRIPT_PATH", $null, "User")
    Write-Host "已删除用户环境变量 VSSCRIPT_PATH" -ForegroundColor Green
} elseif ($current) {
    Write-Host "VSSCRIPT_PATH 指向其他位置，未修改：$current" -ForegroundColor Yellow
} else {
    Write-Host "VSSCRIPT_PATH 未设置" -ForegroundColor DarkGray
}

if (Test-Path $VsRoot) {
    Remove-Item $VsRoot -Recurse -Force
    Write-Host "已删除：$VsRoot" -ForegroundColor Green
} else {
    Write-Host "未找到运行时目录：$VsRoot" -ForegroundColor DarkGray
}

if ($RemoveConfig) {
    $vsConfig = Join-Path $MpvDir "portable_config\vs"
    if (Test-Path $vsConfig) {
        Remove-Item $vsConfig -Recurse -Force
        Write-Host "已删除：$vsConfig" -ForegroundColor Green
    }

    $lua = Join-Path $MpvDir "portable_config\scripts\vs-interp.lua"
    if (Test-Path $lua) {
        Remove-Item $lua -Force
        Write-Host "已删除：$lua" -ForegroundColor Green
    }

    $inputConf = Join-Path $MpvDir "portable_config\input.conf"
    if (Test-Path $inputConf) {
        $text = [IO.File]::ReadAllText($inputConf)
        $marker = "# ============ VapourSynth 插帧 ============"
        $idx = $text.IndexOf($marker, [StringComparison]::Ordinal)
        if ($idx -ge 0) {
            $text = $text.Substring(0, $idx).TrimEnd() + "`r`n"
            [IO.File]::WriteAllText(
                $inputConf,
                $text,
                (New-Object System.Text.UTF8Encoding($false))
            )
            Write-Host "已从 input.conf 移除插帧快捷键" -ForegroundColor Green
        }
    }
}

Write-Host ""
Write-Host "卸载完成。请重新启动 mpv。" -ForegroundColor Green
