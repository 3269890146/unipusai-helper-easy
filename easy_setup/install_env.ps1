<#
.SYNOPSIS
    UnipusAI-Helper 小白一键环境安装引擎（Windows 10/11 专用）
.DESCRIPTION
    本脚本由「1_点我一键安装环境.bat」自动调用，负责全自动完成以下 4 步：
    1. 自动从国内高速镜像下载一份独立的 Python 3.12 到本文件夹 runtime\python（免手动装 Python，以后挪动文件夹也不失效）；
    2. 通过国内高速镜像（清华/阿里云/中科大自动切换）安装全部软件依赖；
    3. 从已安装的国内组件中直接提取 FFmpeg 到本文件夹 tools\ffmpeg.exe（免去翻墙下载）；
    4. 运行离线验收，确认界面、语音组件与浏览器全部就绪。
#>

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$ProjectRoot = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $ProjectRoot

$LogDir = Join-Path $ProjectRoot "logs"
if (-not (Test-Path -LiteralPath $LogDir)) {
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
}

function Write-Step($Title) {
    Write-Host ""
    Write-Host "================================================================" -ForegroundColor Cyan
    Write-Host "  $Title" -ForegroundColor Cyan
    Write-Host "================================================================" -ForegroundColor Cyan
}

function Write-Ok($Msg) {
    Write-Host "  [成功] $Msg" -ForegroundColor Green
}

function Write-WarnMsg($Msg) {
    Write-Host "  [提示] $Msg" -ForegroundColor Yellow
}

function Write-ErrMsg($Msg) {
    Write-Host "  [出错] $Msg" -ForegroundColor Red
}

function Test-NotInTempZip {
    $lower = $ProjectRoot.ToLowerInvariant()
    if ($lower -match "\\appdata\\local\\temp\\" -or $lower -match "\\rar\$" -or $lower -match "\\7zo" -or $lower -match "\\temp1_") {
        Write-ErrMsg "你现在还在压缩包里面，还没有解压缩！"
        Write-Host ""
        Write-Host "  正确做法：" -ForegroundColor Yellow
        Write-Host "  1. 关掉当前这个黑框窗口；"
        Write-Host "  2. 回到你刚才下载的 .zip 压缩包文件；"
        Write-Host "  3. 鼠标右键点击压缩包 -> 点【全部解压缩】-> 解压到桌面或 D 盘；"
        Write-Host "  4. 打开解压出来的新文件夹，再双击【1_点我一键安装环境.bat】！"
        exit 1
    }
}

function Resolve-PythonDownloadUrl {
    $fallbackUrl = "https://registry.npmmirror.com/-/binary/python-build-standalone/20261210/cpython-3.12.16+20261210-x86_64-pc-windows-msvc-install_only.tar.gz"
    try {
        $dirs = Invoke-RestMethod -Uri "https://registry.npmmirror.com/-/binary/python-build-standalone/" -TimeoutSec 12
        $latestDirs = $dirs | Sort-Object name -Descending | Select-Object -First 3
        foreach ($d in $latestDirs) {
            try {
                $files = Invoke-RestMethod -Uri $d.url -TimeoutSec 12
                $match = $files | Where-Object {
                    $_.name -match "^cpython-3\.12\.\d+\+\d+-x86_64-pc-windows-msvc-install_only\.tar\.gz$"
                } | Select-Object -First 1
                if ($match -and $match.url) {
                    return $match.url
                }
            } catch {
                continue
            }
        }
    } catch {
        # 接口偶发波动时直接使用已验证的国内镜像固定链接
    }
    return $fallbackUrl
}

function Find-SystemPython {
    $candidates = @()
    $pyCmd = Get-Command python -ErrorAction SilentlyContinue
    if ($pyCmd -and $pyCmd.Source -notmatch "WindowsApps") {
        $candidates += $pyCmd.Source
    }
    $pyLauncher = Get-Command py -ErrorAction SilentlyContinue
    if ($pyLauncher) {
        foreach ($ver in @("-3.12", "-3.13", "-3.11", "-3.10")) {
            try {
                $out = & py $ver -c "import sys; print(sys.executable)" 2>$null
                if ($LASTEXITCODE -eq 0 -and $out) {
                    $p = ($out | Select-Object -First 1).Trim()
                    if ($p -and (Test-Path -LiteralPath $p)) { $candidates += $p }
                }
            } catch {}
        }
    }
    foreach ($exe in ($candidates | Select-Object -Unique)) {
        try {
            $verStr = & $exe -c "import sys, struct; print(f'{sys.version_info[0]}.{sys.version_info[1]}.{struct.calcsize(\"P\")*8}')" 2>$null
            if ($LASTEXITCODE -eq 0 -and $verStr -match "^3\.(10|11|12|13)\.64$") {
                return $exe
            }
        } catch {}
    }
    return $null
}

function Download-FileWithProgress($Url, $DestPath) {
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        & curl.exe -L --retry 3 --retry-delay 2 --connect-timeout 20 --progress-bar -o $DestPath $Url
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $DestPath) -and (Get-Item -LiteralPath $DestPath).Length -gt 10MB) {
            return $true
        }
    }
    try {
        Invoke-WebRequest -Uri $Url -OutFile $DestPath -UseBasicParsing -TimeoutSec 300
        if ((Test-Path -LiteralPath $DestPath) -and (Get-Item -LiteralPath $DestPath).Length -gt 10MB) {
            return $true
        }
    } catch {}
    return $false
}

# ======================= 正式开始安装流程 =======================
Test-NotInTempZip

if (-not [Environment]::Is64BitOperatingSystem) {
    Write-ErrMsg "检测到你的电脑是 32 位系统，本软件需要 64 位 Windows 10 或 Windows 11。"
    exit 1
}

Write-Host ""
Write-Host "  欢迎使用 UnipusAI-Helper 傻瓜一键安装工具！" -ForegroundColor White
Write-Host "  全程自动下载到当前文件夹，不会弄乱你的 C 盘，请保持联网并耐心等待（约 3~8 分钟）。" -ForegroundColor Gray

# ------------------ 第 1/4 步：准备独立的 Python 运行环境 ------------------
Write-Step "第 1/4 步：准备独立的 Python 运行环境"

$RuntimeDir = Join-Path $ProjectRoot "runtime"
$PortablePy = Join-Path $RuntimeDir "python\python.exe"
$TargetPy = $null

if (Test-Path -LiteralPath $PortablePy) {
    $TargetPy = $PortablePy
    Write-Ok "已检测到本文件夹自带的独立 Python 环境，直接复用。"
} else {
    if (-not (Test-Path -LiteralPath $RuntimeDir)) {
        New-Item -ItemType Directory -Path $RuntimeDir -Force | Out-Null
    }
    $ArchivePath = Join-Path $RuntimeDir "python-standalone.tar.gz"
    $DownloadUrl = Resolve-PythonDownloadUrl
    Write-Host "  正在从国内高速镜像下载独立 Python 3.12（约 45 MB，免手动安装）..."
    Write-Host "  下载地址：$DownloadUrl" -ForegroundColor DarkGray

    $downloaded = Download-FileWithProgress -Url $DownloadUrl -DestPath $ArchivePath
    if ($downloaded) {
        Write-Host "  下载完成，正在自动解压..."
        $tarExe = Get-Command tar.exe -ErrorAction SilentlyContinue
        if ($tarExe) {
            & tar.exe -xzf $ArchivePath -C $RuntimeDir
            Remove-Item -LiteralPath $ArchivePath -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $PortablePy) {
                $TargetPy = $PortablePy
                Write-Ok "独立 Python 3.12 解压就绪！（自带隔离，挪动文件夹也不受影响）"
            }
        } else {
            Write-WarnMsg "未找到系统自带 tar.exe，尝试检测系统已有 Python..."
        }
    } else {
        Write-WarnMsg "独立 Python 下载失败，正在尝试检测你电脑里是否已经装过 Python..."
    }

    # 仅当独立 Python 下载失败时，才回退到系统已有 Python 并创建 .venv 隔离
    if (-not $TargetPy) {
        $sysPy = Find-SystemPython
        if ($sysPy) {
            Write-Ok "已找到电脑中原有的可用 Python：$sysPy"
            $VenvDir = Join-Path $ProjectRoot ".venv"
            $VenvPy = Join-Path $VenvDir "Scripts\python.exe"
            if (-not (Test-Path -LiteralPath $VenvPy)) {
                Write-Host "  正在为系统 Python 创建专属隔离环境（.venv）..."
                & $sysPy -m venv $VenvDir
                if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $VenvPy)) {
                    Write-ErrMsg "创建隔离环境失败！请检查是否被杀毒软件拦截。"
                    exit 1
                }
            }
            $TargetPy = $VenvPy
        } else {
            Write-ErrMsg "既无法从国内镜像下载独立 Python，也没在电脑里找到 Python 3.10~3.13。"
            Write-Host "  解决办法：" -ForegroundColor Yellow
            Write-Host "  1. 检查网络连接是否正常（校园网先完成网页认证），再重新双击本脚本；"
            Write-Host "  2. 如果开了代理/加速器且连不上国内镜像，可以先关闭代理再重试。"
            exit 1
        }
    }
}

# ------------------ 第 2/4 步：通过国内镜像安装软件核心依赖 ------------------
Write-Step "第 2/4 步：安装软件核心零件（界面库、语音识别、答案模块）"

Write-Host "  接下来会自动下载界面库与语音识别组件（合计约 300~500 MB）。"
Write-WarnMsg "下载或安装时进度条偶尔停住 1~2 分钟属于正常现象，千万别关窗口，耐心等一下～"

$env:PIP_DISABLE_PIP_VERSION_CHECK = "1"
$env:PIP_DEFAULT_TIMEOUT = "120"

$Mirrors = @(
    @{ Name = "清华大学开源镜像站"; Url = "https://pypi.tuna.tsinghua.edu.cn/simple"; Host = "pypi.tuna.tsinghua.edu.cn" },
    @{ Name = "阿里云镜像站";       Url = "https://mirrors.aliyun.com/pypi/simple";    Host = "mirrors.aliyun.com" },
    @{ Name = "中科大镜像站";       Url = "https://pypi.mirrors.ustc.edu.cn/simple";   Host = "pypi.mirrors.ustc.edu.cn" }
)

$ReqFile = Join-Path $ProjectRoot "requirements.txt"
$pipOk = $false

foreach ($m in $Mirrors) {
    Write-Host ""
    Write-Host "  正在连接【$($m.Name)】安装依赖包..." -ForegroundColor Cyan
    & $TargetPy -m pip install -r $ReqFile imageio-ffmpeg -i $m.Url --trusted-host $m.Host
    if ($LASTEXITCODE -eq 0) {
        $pipOk = $true
        Write-Ok "全部核心依赖已通过【$($m.Name)】安装完成！"
        break
    }
    Write-WarnMsg "【$($m.Name)】安装遇到波动，自动切换到下一个国内镜像重试..."
}

if (-not $pipOk) {
    Write-ErrMsg "所有国内镜像均安装失败。"
    Write-Host "  常见原因与解决办法：" -ForegroundColor Yellow
    Write-Host "  1. 断网或校园网未认证 -> 先用浏览器确认能正常上网，再重新双击本脚本（已下好的会自动跳过）；"
    Write-Host "  2. 硬盘剩余空间不足 -> 确保当前磁盘至少留出 2 GB 空余空间；"
    Write-Host "  3. 杀毒软件误拦截 -> 把当前文件夹加入白名单后重试。"
    exit 1
}

# ------------------ 第 3/4 步：内置语音工具 FFmpeg ------------------
Write-Step "第 3/4 步：自动配齐语音转写工具 FFmpeg（免翻墙）"

$ToolsDir = Join-Path $ProjectRoot "tools"
$FfmpegDst = Join-Path $ToolsDir "ffmpeg.exe"
if (-not (Test-Path -LiteralPath $ToolsDir)) {
    New-Item -ItemType Directory -Path $ToolsDir -Force | Out-Null
}

if (Test-Path -LiteralPath $FfmpegDst) {
    Write-Ok "本地 tools\ffmpeg.exe 已存在，直接复用。"
} else {
    $extractCode = @"
import shutil
from pathlib import Path
import imageio_ffmpeg

src = Path(imageio_ffmpeg.get_ffmpeg_exe())
dst = Path(r"$FfmpegDst")
dst.parent.mkdir(parents=True, exist_ok=True)
shutil.copy2(src, dst)
print("FFMPEG_EXTRACTED:", dst)
"@
    & $TargetPy -c $extractCode
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $FfmpegDst)) {
        Write-Ok "FFmpeg 已自动配齐到 tools\ffmpeg.exe！"
    } else {
        Write-WarnMsg "自动提取 FFmpeg 未成功（不影响打开软件，首次运行时软件仍可尝试自行下载）。"
    }
}

# ------------------ 第 4/4 步：自动验收体检 ------------------
Write-Step "第 4/4 步：最后自动体检（确认软件可以正常启动）"

$Launcher = Join-Path $ProjectRoot "easy_setup\launcher.py"
& $TargetPy $Launcher self-check
$checkCode = $LASTEXITCODE

Write-Host ""
if ($checkCode -eq 0) {
    Write-Host "================================================================" -ForegroundColor Green
    Write-Host "  恭喜！全部运行环境已经安装成功，可以开始使用啦！" -ForegroundColor Green
    Write-Host "" -ForegroundColor Green
    Write-Host "  下一步怎么做：" -ForegroundColor White
    Write-Host "  1. 关掉这个黑框窗口；" -ForegroundColor White
    Write-Host "  2. 双击文件夹里的【2_点我打开软件.bat】；" -ForegroundColor White
    Write-Host "  3. 第一次打开会让你填 U校园 账号和密码，填完点保存即可！" -ForegroundColor White
    Write-Host "================================================================" -ForegroundColor Green
    exit 0
} elseif ($checkCode -eq 2) {
    Write-Host "================================================================" -ForegroundColor Yellow
    Write-Host "  软件环境已安装完成，但体检发现电脑缺少 Edge 浏览器（看上方提示）。" -ForegroundColor Yellow
    Write-Host "  请先安装 Microsoft Edge 浏览器，然后双击【2_点我打开软件.bat】即可。" -ForegroundColor Yellow
    Write-Host "================================================================" -ForegroundColor Yellow
    exit 0
} else {
    Write-ErrMsg "安装完成但自检未通过，请双击【3_遇到问题点我体检.bat】查看详细原因。"
    exit 1
}