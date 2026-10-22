#Requires -Version 5.1
<#
.SYNOPSIS
    为当前 mpv 安装独立的 VapourSynth 运行时、MVTools 和可选的 SVPFlow。

.DESCRIPTION
    - 运行时安装在 mpv\vapoursynth，不污染 mpv 根目录
    - 默认安装 VapourSynth R81（当前已验证的版本）
    - 通过 VSSCRIPT_PATH 让 mpv 找到 vsscript.dll
    - 插件安装到 vapoursynth\Lib\site-packages\vapoursynth\plugins
    - 默认安装 MVTools；SVPFlow 可用 -SkipSvpflow 跳过

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File installer\install-vapoursynth.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File installer\install-vapoursynth.ps1 -Proxy http://127.0.0.1:8080

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File installer\install-vapoursynth.ps1 -Force
#>
[CmdletBinding()]
param(
    [string]$VsVersion = "81",
    [string]$PythonVersion = "3.14.0",
    [string]$Proxy = "",
    [switch]$Force,
    [switch]$SkipSvpflow,
    [switch]$SkipInputConf
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$MpvDir = Split-Path -Parent $PSScriptRoot
$VsRoot = Join-Path $MpvDir "vapoursynth"
$PluginsDir = Join-Path $VsRoot "Lib\site-packages\vapoursynth\plugins"
$PythonExe = Join-Path $VsRoot "python.exe"
$VsScriptDll = Join-Path $VsRoot "Lib\site-packages\vapoursynth\vsscript.dll"

function Info($m) { Write-Host "`n=== $m ===" -ForegroundColor Cyan }
function Ok($m) { Write-Host "  [OK] $m" -ForegroundColor Green }
function Warn($m) { Write-Host "  [!!] $m" -ForegroundColor Yellow }
function Die($m) { throw $m }

function Get-File($Url, $OutFile) {
    $req = @{
        Uri = $Url
        OutFile = $OutFile
        UseBasicParsing = $true
    }
    if ($Proxy) { $req.Proxy = $Proxy }
    Invoke-WebRequest @req
}

function Invoke-Pip($PipArgs) {
    $pipCmd = @("-m", "pip") + $PipArgs
    if ($Proxy) { $pipCmd += @("--proxy", $Proxy) }
    & $PythonExe @pipCmd
    if ($LASTEXITCODE -ne 0) {
        Die "pip 执行失败，退出码 $LASTEXITCODE"
    }
}

if (-not [Environment]::Is64BitOperatingSystem) {
    Die "仅支持 64 位 Windows"
}
if (-not (Test-Path (Join-Path $MpvDir "mpv.exe"))) {
    Warn "未在 $MpvDir 找到 mpv.exe，仍按当前目录继续"
}

$TempDir = Join-Path $env:TEMP ("mpv-vs-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $TempDir -Force | Out-Null

if ($Proxy) {
    $env:HTTP_PROXY = $Proxy
    $env:HTTPS_PROXY = $Proxy
}

try {
    $NeedCore = $Force -or -not ((Test-Path $PythonExe) -and (Test-Path $VsScriptDll))
    if ($NeedCore) {
        Info "步骤 1/5 安装 VapourSynth 便携运行时"

        if (Test-Path $VsRoot) {
            if ($Force) {
                Remove-Item $VsRoot -Recurse -Force
            } else {
                Warn "vapoursynth 目录不完整，将覆盖安装"
            }
        }
        New-Item -ItemType Directory -Path $VsRoot -Force | Out-Null

        $pyZip = Join-Path $TempDir "python-embed.zip"
        $pyUrl = "https://www.python.org/ftp/python/$PythonVersion/python-$PythonVersion-embed-amd64.zip"
        Write-Host "  下载 Python $PythonVersion ..."
        Get-File $pyUrl $pyZip
        Expand-Archive -LiteralPath $pyZip -DestinationPath $VsRoot -Force
        Ok "Python 已解压"

        $pth = Get-ChildItem -Path $VsRoot -Filter "python*._pth" | Select-Object -First 1
        if (-not $pth) { Die "未找到 python*._pth" }
        $pthText = [IO.File]::ReadAllText($pth.FullName)
        if ($pthText -notmatch "(?m)^Lib\\site-packages\s*$") {
            [IO.File]::AppendAllText(
                $pth.FullName,
                "`r`nLib\site-packages`r`n",
                (New-Object System.Text.UTF8Encoding($false))
            )
        }
        Ok "已启用 Lib\site-packages"

        $getPip = Join-Path $TempDir "get-pip.py"
        Write-Host "  下载 get-pip.py ..."
        Get-File "https://bootstrap.pypa.io/get-pip.py" $getPip
        & $PythonExe $getPip "--no-warn-script-location"
        if ($LASTEXITCODE -ne 0) { Die "get-pip.py 执行失败" }
        Ok "pip 已安装"

        $vsZip = Join-Path $TempDir "vs-portable.zip"
        $vsUrl = "https://github.com/vapoursynth/vapoursynth/releases/download/R$VsVersion/VapourSynth64-Portable-R$VsVersion.zip"
        Write-Host "  下载 VapourSynth R$VsVersion ..."
        Get-File $vsUrl $vsZip
        Expand-Archive -LiteralPath $vsZip -DestinationPath $VsRoot -Force
        Ok "VapourSynth 已解压"

        $wheel = Get-ChildItem -Path (Join-Path $VsRoot "wheel") -Filter "vapoursynth-*.whl" | Select-Object -First 1
        if (-not $wheel) { Die "未找到 VapourSynth wheel" }
        Write-Host "  安装 VapourSynth wheel ..."
        Invoke-Pip -PipArgs @("install", "--no-warn-script-location", $wheel.FullName)
        Ok "VapourSynth 核心已安装"
    } else {
        Ok "已检测到 VapourSynth 运行时，跳过核心安装"
        $installedVer = (& $PythonExe -c "import vapoursynth; print(vapoursynth.__version__)") -join ""
        if ($installedVer -ne "R$VsVersion") {
            Warn "当前 VapourSynth 版本为 $installedVer，目标为 R$VsVersion"
            Warn "如需切换版本，请使用 -Force -VsVersion 81"
        }
    }

    New-Item -ItemType Directory -Path $PluginsDir -Force | Out-Null
    Remove-Item (Join-Path $PluginsDir "libmvtools.dll") -Force -ErrorAction SilentlyContinue

    Info "步骤 2/5 安装 MVTools"
    $mvtoolsArgs = @("install", "--no-warn-script-location")
    if ($Force) { $mvtoolsArgs += "--upgrade" }
    $mvtoolsArgs += "vapoursynth-mvtools"
    Invoke-Pip -PipArgs $mvtoolsArgs
    Ok "MVTools 已安装"

    if (-not $SkipSvpflow) {
        Info "步骤 3/5 安装 open-svpflow"
        try {
            $headers = @{ "User-Agent" = "mpv-vs-installer" }
            $apiArgs = @{
                Uri = "https://api.github.com/repos/Z1xus/open-svpflow/releases/latest"
                Headers = $headers
            }
            if ($Proxy) { $apiArgs.Proxy = $Proxy }
            $release = Invoke-RestMethod @apiArgs
            $asset = $release.assets | Where-Object {
                $_.name -eq "x86_64-pc-windows-msvc.zip"
            } | Select-Object -First 1
            if (-not $asset) {
                throw "最新 Release 中没有 x86_64-pc-windows-msvc.zip"
            }

            $svpZip = Join-Path $TempDir "open-svpflow.zip"
            Get-File $asset.browser_download_url $svpZip
            $svpDir = Join-Path $TempDir "open-svpflow"
            Expand-Archive -LiteralPath $svpZip -DestinationPath $svpDir -Force

            $dlls = Get-ChildItem -Path $svpDir -Recurse -File -Filter "*.dll" | Where-Object {
                $_.Name -in @("svpflow1_vs.dll", "svpflow2_vs.dll", "open_svpflow.dll")
            }
            if (-not $dlls) {
                throw "压缩包中没有找到 SVPFlow DLL"
            }

            foreach ($dll in $dlls) {
                $dest = Join-Path $PluginsDir $dll.Name
                Copy-Item $dll.FullName $dest -Force
                Unblock-File $dest -ErrorAction SilentlyContinue
            }
            Ok "SVPFlow 已安装"
        } catch {
            Warn "SVPFlow 安装失败：$($_.Exception.Message)"
            Warn "可稍后重试，或从 https://github.com/Z1xus/open-svpflow/releases 手动放入：$PluginsDir"
        }
    } else {
        Info "步骤 3/5 跳过 open-svpflow（-SkipSvpflow）"
    }

    Info "步骤 4/5 注册 VSSCRIPT_PATH"
    & $PythonExe -m vapoursynth register-install
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $VsScriptDll)) {
        Warn "register-install 失败，改为直接写入用户环境变量"
        [Environment]::SetEnvironmentVariable("VSSCRIPT_PATH", $VsScriptDll, "User")
    }
    $env:VSSCRIPT_PATH = $VsScriptDll
    Ok "VSSCRIPT_PATH = $VsScriptDll"

    Info "步骤 5/5 验证"
    & $PythonExe -m vapoursynth check-env
    & $PythonExe -c "import vapoursynth as vs; print('VapourSynth:', vs.__version__); print('MVTools:', hasattr(vs.core, 'mv')); print('SVPFlow:', hasattr(vs.core, 'svp1') and hasattr(vs.core, 'svp2'))"
    if ($LASTEXITCODE -ne 0) {
        Warn "Python 侧验证失败，请查看上面的错误"
    }

    $mpvCom = Join-Path $MpvDir "mpv.com"
    $ffmpeg = Join-Path $MpvDir "ffmpeg.exe"
    $testVpy = Join-Path $MpvDir "portable_config\vs\60fps-mvtools-mq.vpy"
    if ((Test-Path $mpvCom) -and (Test-Path $ffmpeg) -and (Test-Path $testVpy)) {
        $testVideo = Join-Path $TempDir "vs-test.mp4"
        & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc2=size=320x240:rate=24" -t 1 -pix_fmt yuv420p $testVideo
        if (Test-Path $testVideo) {
            $log = Join-Path $TempDir "mpv-test.log"
            Push-Location $MpvDir
            try {
                & $mpvCom --no-config --vo=null --ao=null --frames=10 --msg-level=all=warn --vf="vapoursynth=portable_config/vs/60fps-mvtools-mq.vpy" $testVideo 2>&1 | Out-File -FilePath $log -Encoding utf8
            } finally {
                Pop-Location
            }

            $bad = Select-String -Path $log -Pattern "Failed to load VapourSynth|Filter error|Script evaluation failed" -Quiet
            if ($bad) {
                Warn "mpv 端到端测试未通过，日志：$log"
                Get-Content $log | Select-Object -Last 20 | ForEach-Object { Write-Host "    $_" }
            } else {
                Ok "mpv 端到端测试通过"
            }
        }
    } else {
        Warn "缺少 mpv.com / ffmpeg.exe / 插帧脚本，跳过端到端测试"
    }

    if (-not $SkipInputConf) {
        $inputConf = Join-Path $MpvDir "portable_config\input.conf"
        if (Test-Path $inputConf) {
            $existing = [IO.File]::ReadAllText($inputConf)
            if ($existing -notmatch "vs_interp") {
                $block = @"

# ============ VapourSynth 插帧 ============
Alt+1 script-message-to vs_interp lq #menu: 视频增强 > 插帧 > MVTools LQ
Alt+2 script-message-to vs_interp mq #menu: 视频增强 > 插帧 > MVTools MQ
Alt+3 script-message-to vs_interp hq #menu: 视频增强 > 插帧 > MVTools HQ
Alt+4 script-message-to vs_interp svp #menu: 视频增强 > 插帧 > SVPFlow MQ
Alt+0 script-message-to vs_interp off #menu: 视频增强 > 插帧 > 关闭
Alt+i script-message-to vs_interp status #menu: 视频增强 > 插帧 > 状态
"@
                Copy-Item $inputConf "$inputConf.bak_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
                [IO.File]::AppendAllText(
                    $inputConf,
                    $block,
                    (New-Object System.Text.UTF8Encoding($false))
                )
                Ok "已向 input.conf 追加插帧快捷键"
            } else {
                Ok "input.conf 已包含插帧快捷键"
            }
        } else {
            Warn "未找到 input.conf，跳过快捷键写入"
        }
    }

    Remove-Item (Join-Path $VsRoot "Scripts\*.exe") -Force -ErrorAction SilentlyContinue

    Write-Host ""
    Write-Host "安装完成。请重新启动 mpv。" -ForegroundColor Green
    Write-Host "快捷键：Alt+1 LQ / Alt+2 MQ / Alt+3 HQ / Alt+4 SVPFlow / Alt+0 关闭 / Alt+i 状态" -ForegroundColor Green
} catch {
    Write-Host "`n[失败] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    Remove-Item $TempDir -Recurse -Force -ErrorAction SilentlyContinue
}
