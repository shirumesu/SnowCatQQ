#requires -Version 5.1
<#
    SnowCat QQ 9.9.37 启动器（V8 源码改写通道）

    原理：
      1) QQ.exe 静态导入 WINMM.dll，且它不在 KnownDLLs 里 → 在 QQ 目录放同名代理即可侧加载
      2) 代理里 MinHook 掉 QQNT.dll 导出的 v8::ScriptCompiler::Compile*，
         在"解密后的 JS 正要被编译"这一刻拿到明文源码
      3) 命中 app_launcher/index.js 时，把 Source::source_string_ 换成"引导脚本 + 原文"
      4) 引导脚本动态 import napcat.mjs，napcat 在 QQ 主进程内正常启动

    另修一个环境问题：
      resources\app 里的 dbghelp.dll / dbgeng.dll 是坏的，
      导致 LightQuic.dll、broadcast_ipc.dll 加载失败(193)，
      进而 wrapper.node 无法 dlopen。把它们禁用后改走系统版本。

    前置：先在仓库根目录构建 napcat 运行时（产物在 packages\snowcat-shell\dist），
          或用 -Dist 指向 CI 产出的 SnowCat.Shell 目录。

    用法：
      .\snowcat-run.ps1 -Shell <便携QQ目录> [-QqUin <QQ号>]   # 启动（不给 QQ 号则扫码登录）
      .\snowcat-run.ps1 -Shell <便携QQ目录> -Stop             # 停止（只停这个目录下的 QQ）
      .\snowcat-run.ps1 -Status                               # 只看状态
#>
param(
    [string]$Shell = '',
    [string]$QqUin = '',
    [string]$Dist = (Join-Path $PSScriptRoot '..\..\packages\snowcat-shell\dist'),
    [switch]$Stop,
    [switch]$Status
)

$ErrorActionPreference = 'Stop'
$Build = $PSScriptRoot

function Write-Step($m) { Write-Host "[*] $m" -ForegroundColor Cyan }
function Write-Ok($m)   { Write-Host "[+] $m" -ForegroundColor Green }
function Write-Warn2($m){ Write-Host "[!] $m" -ForegroundColor Yellow }
function Write-Err2($m) { Write-Host "[x] $m" -ForegroundColor Red }

function Get-AppDir([string]$shell) {
    $vers = Join-Path $shell 'versions'
    if (-not (Test-Path $vers)) { throw "找不到 versions 目录: $vers" }
    $cands = Get-ChildItem $vers -Directory | Where-Object {
        Test-Path (Join-Path $_.FullName 'resources\app\package.json')
    } | Sort-Object Name -Descending
    if (-not $cands) { throw "versions 下没有可用的 resources\app" }
    return (Join-Path $cands[0].FullName 'resources\app')
}

function Get-ServiceState {
    $code = $null
    try {
        $code = (Invoke-WebRequest -Uri 'http://127.0.0.1:6099/webui/' -TimeoutSec 3 -UseBasicParsing -Proxy $null).StatusCode
    } catch {}
    $qq = @(Get-Process QQ -ErrorAction SilentlyContinue)
    [pscustomobject]@{
        QQ      = $qq.Count
        Webui   = if ($code) { $code } else { 'closed' }
        Online  = ($code -eq 200)
    }
}

# 只停 $Shell 目录里跑起来的 QQ，不碰本机日常使用的 QQ
function Stop-Qq {
    $prefix = $Shell.TrimEnd('\') + '\'
    $procs = @(Get-CimInstance Win32_Process -Filter "Name LIKE 'QQ%'" |
        Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) })
    if (-not $procs) { return }
    $procs | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 2
    Write-Ok ("已停止 {0} 个 SnowCat QQ 进程" -f $procs.Count)
}

if ($Status) {
    $s = Get-ServiceState
    Write-Host ("QQ 进程: {0}    6099: {1}" -f $s.QQ, $s.Webui)
    if ($s.Online) { Write-Ok 'SnowCat WebUI 在线' } else { Write-Warn2 'WebUI 未监听' }
    return
}

if (-not $Shell) { throw '请用 -Shell 指定便携 QQ 目录（snowcat-qq-unpack.ps1 产出的 SnowCat.<版本>.Shell）' }
$Shell = (Resolve-Path $Shell).Path

if ($Stop) {
    Write-Step "停止 $Shell 下的 QQ"
    Stop-Qq
    return
}

if ($QqUin -and $QqUin -notmatch '^\d{5,11}$') { throw "-QqUin 不是合法 QQ 号（5-11 位数字）: $QqUin" }

# ── 1. 环境自检 ──────────────────────────────────────────────
if (-not (Test-Path (Join-Path $Shell 'QQ.exe'))) { throw "找不到 QQ.exe: $Shell" }
if (-not (Test-Path (Join-Path $Dist 'napcat.mjs'))) { throw "找不到 napcat 运行时: $Dist（先在仓库根目录执行 pnpm build:webui; pnpm build:shell，或用 -Dist 指定）" }
$Dist = (Resolve-Path $Dist).Path
$app = Get-AppDir $Shell
Write-Step "app 目录: $app"

# ── 2. 修坏掉的调试 DLL（否则 wrapper.node 无法加载）─────────
foreach ($bad in 'dbghelp.dll', 'dbgeng.dll') {
    $p = Join-Path $app $bad
    if (Test-Path $p) {
        $size = (Get-Item $p).Length
        Move-Item $p "$p.disabled" -Force
        Write-Ok ("禁用 {0}（{1} 字节，无法加载）" -f $bad, $size)
    }
}

# ── 3. 部署侧加载代理 ────────────────────────────────────────
Stop-Qq   # 正在运行的 QQ 会占住 winmm.dll
$srcDll = Join-Path $Build 'winmm-v8.dll'
if (-not (Test-Path $srcDll)) { throw "缺少构建产物: $srcDll" }
Copy-Item $srcDll (Join-Path $Shell 'winmm.dll') -Force
Write-Ok ("winmm.dll 已部署（{0} KB）" -f [math]::Round((Get-Item $srcDll).Length/1KB))

# ── 4. 部署引导脚本 ──────────────────────────────────────────
$srcBoot = Join-Path $Build 'snowcat-boot.js'
$dstBoot = Join-Path $Shell 'snowcat-boot.js'
if (Test-Path $srcBoot) {
    Copy-Item $srcBoot $dstBoot -Force
} elseif (-not (Test-Path $dstBoot)) {
    throw "缺少引导脚本: $dstBoot"
}
Write-Ok 'snowcat-boot.js 就位'

# ── 5. 部署 napcat 运行时（napcat.mjs + native + WebUI 静态资源）─
# snowcat-boot.js 从 app_launcher 逐级上溯找 napcat.mjs，所以运行时放在 Shell 根目录
foreach ($item in 'napcat.mjs', 'package.json', 'native', 'static') {
    Copy-Item (Join-Path $Dist $item) $Shell -Recurse -Force
}
if (-not (Test-Path (Join-Path $Shell 'config'))) {
    Copy-Item (Join-Path $Dist 'config') $Shell -Recurse
}
Write-Ok "napcat 运行时已部署（来自 $Dist）"

# napcat.mjs 把 express / ws 打成了 external，需要在 Shell 目录装上
if (-not ((Test-Path (Join-Path $Shell 'node_modules\express')) -and (Test-Path (Join-Path $Shell 'node_modules\ws')))) {
    $npm = Get-Command npm -ErrorAction SilentlyContinue
    if (-not $npm) { throw '未找到 npm：napcat.mjs 依赖 express / ws，请先安装 Node.js 18+' }
    Write-Step '安装运行时依赖（express / ws）'
    Push-Location $Shell
    try {
        & $npm.Source install --omit=dev --no-audit --no-fund
        if ($LASTEXITCODE -ne 0) { throw "npm install 失败，退出码 $LASTEXITCODE" }
    } finally { Pop-Location }
}
Write-Ok '运行时依赖就位（express / ws）'

# ── 6. 启动 ──────────────────────────────────────────────────
foreach ($n in 'https_proxy','HTTPS_PROXY','http_proxy','HTTP_PROXY') {
    Remove-Item "Env:$n" -ErrorAction SilentlyContinue
}
Remove-Item (Join-Path $Shell 'nc-boot.log') -ErrorAction SilentlyContinue

Write-Step $(if ($QqUin) { "启动 QQ（快速登录 $QqUin）" } else { '启动 QQ（扫码登录）' })
# --disable-gpu：机器人宿主常是无独显的 VM / 远程桌面，GPU 进程反复崩溃时 Chromium 会直接退出整个 QQ
$qqArgs = @('--enable-logging', '--disable-gpu')
if ($QqUin) { $qqArgs += @("-q", $QqUin) }
Start-Process -FilePath (Join-Path $Shell 'QQ.exe') -ArgumentList $qqArgs -WorkingDirectory $Shell

# ── 7. 等待并报告 ────────────────────────────────────────────
$deadline = (Get-Date).AddSeconds(45)
$ok = $false
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 800
    try {
        $c = (Invoke-WebRequest -Uri 'http://127.0.0.1:6099/webui/' -TimeoutSec 2 -UseBasicParsing -Proxy $null).StatusCode
        if ($c -eq 200) { $ok = $true; break }
    } catch {}
}

$bootLog = Join-Path $Shell 'nc-boot.log'
if (Test-Path $bootLog) {
    Write-Host ''
    Write-Step '注入日志：'
    Get-Content $bootLog -Encoding UTF8 | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
}

Write-Host ''
if ($ok) {
    Write-Ok 'SnowCat WebUI 已就绪 → http://127.0.0.1:6099/webui/'
    Write-Host ("    WebUI Token 见 {0}" -f (Join-Path $Shell 'config\webui.json'))
} else {
    Write-Err2 'WebUI 未在 45 秒内就绪'
    Write-Warn2 '排查顺序：1) 看上面注入日志  2) QQ 是否被安全软件拦截  3) 是否 dbghelp.dll 又出现了'
}
