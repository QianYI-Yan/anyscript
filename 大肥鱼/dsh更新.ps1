#Requires -Version 7.0
<#
.SYNOPSIS
  交互式更新 dsh profile 下的插件（详细日志 + explorer 打开 + 缓冲区检测 + 循环确认）
.NOTES
  - 默认用 explorer.exe 打开清单，VS Code 不继承当前控制台，日志从源头消除
  - 静默检测读控制台缓冲区最后一行（正确索引二维数组 [y,x]）
  - 命令显示按整包名换行，绝不切断包名
  - 确认逻辑（方案 C）：u2d 继续；q/exit/quit 取消；其他无效重新输入；Ctrl+C 中断
.EXAMPLE
  pwsh -NoProfile -File .\Update-DshPlugins.ps1
  pwsh -NoProfile -File .\Update-DshPlugins.ps1 -Editor code
  pwsh -NoProfile -File .\Update-DshPlugins.ps1 -NoOpen
#>
[CmdletBinding()]
param(
    [string]$Profile = 'desktop',
    [ValidateSet('explorer','code','default')]
    [string]$Editor = 'explorer',
    [switch]$ShowRaw,
    [switch]$NoRepoQuery,
    [switch]$NoOpen,
    [double]$IdleStableSeconds  = 3.0,
    [int]$ConfirmRounds         = 2,
    [int]$IdleMaxSeconds        = 15,
    [double]$FallbackWaitSeconds = 4.0
)

$ErrorActionPreference = 'Stop'
$script:TotalSw = [System.Diagnostics.Stopwatch]::StartNew()

# ── 工具函数 ────────────────────────────────────────────────────────────
function Write-Step {
    param([int]$No, [string]$Text)
    Write-Host ""
    Write-Host ("═" * 68) -ForegroundColor DarkCyan
    Write-Host (" [{0}] {1}" -f $No, $Text) -ForegroundColor Cyan
    Write-Host ("═" * 68) -ForegroundColor DarkCyan
}
function Write-Info  { param([string]$m) Write-Host "  · $m" -ForegroundColor Gray }
function Write-Ok    { param([string]$m) Write-Host "  ✓ $m" -ForegroundColor Green }
function Write-Warn2 { param([string]$m) Write-Host "  ⚠ $m" -ForegroundColor Yellow }
function Write-Err   { param([string]$m) Write-Host "  ✗ $m" -ForegroundColor Red }

function Format-Duration([TimeSpan]$ts) {
    if ($ts.TotalSeconds -lt 1) { return ("{0} ms" -f [int]$ts.TotalMilliseconds) }
    if ($ts.TotalMinutes -lt 1) { return ("{0:N2} s" -f $ts.TotalSeconds) }
    return ("{0:N1} min" -f $ts.TotalMinutes)
}

# ── 打开文件（三种方式）─────────────────────────────────────────────────
function Open-FileClean {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Method
    )

    switch ($Method) {
        'explorer' {
            Write-Info "使用 explorer.exe 打开（VS Code 不继承当前控制台，零日志）"
            try {
                Start-Process -FilePath "explorer.exe" -ArgumentList "`"$Path`""
                return $true
            } catch {
                Write-Warn2 ("explorer 失败: {0}，回退到 code CLI" -f $_.Exception.Message)
            }
        }
        'code' {
            $code = Get-Command code -ErrorAction SilentlyContinue
            if (-not $code) {
                Write-Warn2 "未找到 code 命令，回退到 explorer"
                Start-Process -FilePath "explorer.exe" -ArgumentList "`"$Path`"" | Out-Null
                return $true
            }
            Write-Info "使用 code CLI 打开（stdout/stderr 重定向到 null）"
            & $code.Source $Path 2>$null 1>$null | Out-Null
            return $true
        }
        'default' {
            Write-Warn2 "使用 Start-Process 默认方式（会继承控制台，有日志风险）"
            try {
                Start-Process -FilePath $Path | Out-Null
                return $true
            } catch {
                Write-Warn2 ("失败: {0}，回退到 explorer" -f $_.Exception.Message)
                Start-Process -FilePath "explorer.exe" -ArgumentList "`"$Path`"" | Out-Null
                return $true
            }
        }
    }
    return $false
}

# ── 读控制台缓冲区最后一行非空内容（修正二维数组索引）──────────────────
function Get-ConsoleTailLine {
    try {
        $raw    = $Host.UI.RawUI
        $cursor = $raw.CursorPosition
        $bufW   = $raw.BufferSize.Width

        # 只读光标上方最多 50 行，不读当前输入行（cursor.Y）
        $bottomY = [Math]::Max(0, $cursor.Y - 1)
        $topY    = [Math]::Max(0, $bottomY - 49)
        if ($bottomY -lt 0) { return $null }

        $rect = New-Object System.Management.Automation.Host.Rectangle
        $rect.Left   = 0
        $rect.Top    = $topY
        $rect.Right  = $bufW - 1
        $rect.Bottom = $bottomY

        $contents = $raw.GetBufferContents($rect)
        if ($null -eq $contents) { return $null }

        $rows = $contents.GetLength(0)
        $cols = $contents.GetLength(1)

        # 从底往上找第一个非空行
        for ($y = $rows - 1; $y -ge 0; $y--) {
            $sb = [System.Text.StringBuilder]::new()
            for ($x = 0; $x -lt $cols; $x++) {
                $c = $contents[$y, $x].Character   # ← 关键修正：二维索引
                if ($c -ne [char]0) { [void]$sb.Append($c) }
            }
            $t = $sb.ToString().TrimEnd()
            if ($t) { return $t }
        }
    } catch { }
    return $null
}

# ── 单轮静默检测 ────────────────────────────────────────────────────────
function Wait-ConsoleIdle {
    param(
        [double]$StableSeconds = 3.0,
        [int]$MaxSeconds = 15,
        [double]$FallbackSeconds = 4.0
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $lastTail = Get-ConsoleTailLine
    if ($null -eq $lastTail) {
        Start-Sleep -Seconds ([int][Math]::Ceiling($FallbackSeconds))
        return [PSCustomObject]@{ Result='fallback'; Elapsed=$sw.Elapsed.TotalSeconds; Moved=$false }
    }

    $stableStart = $null
    $moved = $false
    while ($sw.Elapsed.TotalSeconds -lt $MaxSeconds) {
        Start-Sleep -Milliseconds 250
        $curTail = Get-ConsoleTailLine
        if ($curTail -ne $lastTail) {
            $moved = $true
            $stableStart = $null
            $lastTail = $curTail
        } else {
            if ($null -eq $stableStart) { $stableStart = $sw.Elapsed.TotalSeconds }
            elseif (($sw.Elapsed.TotalSeconds - $stableStart) -ge $StableSeconds) {
                return [PSCustomObject]@{ Result='stabilized'; Elapsed=$sw.Elapsed.TotalSeconds; Moved=$moved }
            }
        }
    }
    return [PSCustomObject]@{ Result='timeout'; Elapsed=$sw.Elapsed.TotalSeconds; Moved=$moved }
}

# ── 多轮静默检测 ────────────────────────────────────────────────────────
function Wait-ConsoleQuiet {
    param(
        [double]$RoundStableSeconds = 3.0,
        [int]$Rounds = 2,
        [int]$MaxSecondsPerRound = 15,
        [double]$FallbackSeconds = 4.0
    )
    $results = [System.Collections.Generic.List[object]]::new()
    for ($r = 1; $r -le $Rounds; $r++) {
        $res = Wait-ConsoleIdle -StableSeconds $RoundStableSeconds `
                                -MaxSeconds $MaxSecondsPerRound `
                                -FallbackSeconds $FallbackSeconds
        $res | Add-Member -NotePropertyName Round -NotePropertyValue $r -Force
        $results.Add($res)
        Write-Info ("  第 {0}/{1} 轮：{2}（{3:N1}s，期间{4}）" -f `
            $r, $Rounds, $res.Result, $res.Elapsed, $(if ($res.Moved) { '有输出' } else { '无输出' }))
    }
    return $results
}

# ── 按整包名换行显示 update 命令 ────────────────────────────────────────
function Format-UpdateCommand {
    param(
        [Parameter(Mandatory)][string]$Profile,
        [Parameter(Mandatory)][string[]]$QuotedPackages,
        [int]$Width = 66
    )
    $prefix = "dsh plugin --profile $Profile update"
    $result = [System.Collections.Generic.List[string]]::new()
    $result.Add($prefix)

    $line = "  "
    foreach ($q in $QuotedPackages) {
        $piece = $q + " "
        if (($line.Length + $piece.Length) -gt $Width -and $line.Trim()) {
            $result.Add($line.TrimEnd())
            $line = "  " + $piece
        } else {
            $line += $piece
        }
    }
    if ($line.Trim()) { $result.Add($line.TrimEnd()) }
    return ,$result
}

# ── 步骤 1：outdated ──────────────────────────────────────────────────
Write-Step 1 "查询过期插件 (profile: $Profile)"
$sw = [System.Diagnostics.Stopwatch]::StartNew()

$prevConsoleEnc = [Console]::OutputEncoding
$prevOutputEnc  = $OutputEncoding
try {
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = $utf8
    $OutputEncoding = $utf8
    Write-Info "已临时切换控制台编码为 UTF-8"

    Write-Info "执行: dsh plugin --profile $Profile outdated"
    $raw = & dsh plugin --profile $Profile outdated 2>$null
    $exitCode = $LASTEXITCODE
    Write-Info ("命令退出码: {0}（outdated 有过期包时非零属正常）" -f $exitCode)
} finally {
    [Console]::OutputEncoding = $prevConsoleEnc
    $OutputEncoding = $prevOutputEnc
}
$sw.Stop()
Write-Ok ("outdated 完成，耗时 {0}，捕获 {1} 行输出" -f (Format-Duration $sw.Elapsed), @($raw).Count)

if ($ShowRaw) {
    Write-Host ""
    Write-Host "  ── RAW 原始输出（前 15 行）──" -ForegroundColor DarkGray
    $raw | Select-Object -First 15 | ForEach-Object { Write-Host ("    | {0}" -f $_) -ForegroundColor DarkGray }
    Write-Host "  ─────────────────────────────" -ForegroundColor DarkGray
}

# ── 步骤 2：解析 ──────────────────────────────────────────────────────
Write-Step 2 "解析插件数据"
$ansi    = [regex]'\x1B\[[0-9;]*[A-Za-z]'
$pattern = '^\s*[│|]\s*(?<name>\S+)\s*[│|]\s*(?<current>\d[\w.\-]*)\s*[│|]\s*(?<latest>\d[\w.\-]*)\s*[│|]'

$packages = foreach ($line in $raw) {
    $t = $ansi.Replace([string]$line, '').Trim()
    if ($t -match $pattern) {
        [PSCustomObject]@{
            Name    = $Matches['name']
            Current = $Matches['current']
            Latest  = $Matches['latest']
        }
    }
}

if ($packages) {
    Write-Ok ("主解析成功，匹配到 {0} 个插件" -f @($packages).Count)
} else {
    Write-Warn2 "主解析未命中，尝试兜底解析"
    $fallback = '^\s*[│|]?\s*(?<name>[@\w][\w@/.\-]*)\s*[│|]\s*(?<current>\d+\.\d+\.\d+[\w.\-]*)\s*[│|]\s*(?<latest>\d+\.\d+\.\d+[\w.\-]*)\s*[│|]?\s*$'
    $packages = foreach ($line in $raw) {
        $t = $ansi.Replace([string]$line, '').Trim()
        if ($t -match $fallback) {
            [PSCustomObject]@{
                Name    = $Matches['name']
                Current = $Matches['current']
                Latest  = $Matches['latest']
            }
        }
    }
    if ($packages) { Write-Ok ("兜底解析成功，匹配到 {0} 个插件" -f @($packages).Count) }
}

if (-not $packages) {
    Write-Err "未解析到任何过期插件"
    Write-Host ""
    Write-Host "  排查建议：" -ForegroundColor Yellow
    Write-Host "    1. 加 -ShowRaw 查看原始输出" -ForegroundColor Yellow
    Write-Host "    2. 确认 dsh 版本与输出格式未变化" -ForegroundColor Yellow
    Write-Host "    3. 确认 profile 名称正确：-Profile $Profile" -ForegroundColor Yellow
    return
}

Write-Host ""
Write-Host "  待更新插件明细：" -ForegroundColor White
Write-Host ("  {0,-32} {1,-12} → {2,-12} {3}" -f 'Package','Current','Latest','Delta') -ForegroundColor DarkGray
Write-Host ("  " + ("-" * 66)) -ForegroundColor DarkGray
foreach ($p in $packages) {
    $delta = 'patch'
    $c = $p.Current.Split('.'); $l = $p.Latest.Split('.')
    if ($c[0] -ne $l[0]) { $delta = 'MAJOR' }
    elseif ($c[1] -ne $l[1]) { $delta = 'minor' }
    $deltaColor = switch ($delta) {
        'MAJOR' { 'Red' }
        'minor' { 'Yellow' }
        default { 'DarkGray' }
    }
    Write-Host ("  {0,-32} {1,-12} → {2,-12} " -f $p.Name, $p.Current, $p.Latest) -NoNewline -ForegroundColor White
    Write-Host $delta -ForegroundColor $deltaColor
}

# ── 步骤 3：查 repository ─────────────────────────────────────────────
Write-Step 3 "查询 GitHub 仓库地址"
$repoMap = @{}
if ($NoRepoQuery) {
    Write-Warn2 "已指定 -NoRepoQuery，跳过 registry 查询"
} else {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $total = @($packages).Count
    Write-Info ("并行查询 {0} 个包的 registry 元数据（ThrottleLimit=8，单包超时 10s）" -f $total)

    $repoResults = $packages.Name | ForEach-Object -Parallel {
        $pkg = $_
        $sw1 = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            $enc  = [uri]::EscapeDataString($pkg)
            $meta = Invoke-RestMethod -Uri "https://registry.npmjs.org/$enc/latest" `
                                      -TimeoutSec 10 -ErrorAction Stop
            $repo = $meta.repository
            $url  = if ($repo -is [string]) { $repo } elseif ($repo) { $repo.url } else { $null }
            [PSCustomObject]@{ Name = $pkg; Repo = $url; Ok = $true; Ms = $sw1.ElapsedMilliseconds }
        } catch {
            [PSCustomObject]@{ Name = $pkg; Repo = $null; Ok = $false; Ms = $sw1.ElapsedMilliseconds; Err = $_.Exception.Message }
        }
    } -ThrottleLimit 8

    $okCount   = @($repoResults | Where-Object { $_.Ok }).Count
    $withRepo  = @($repoResults | Where-Object { $_.Repo }).Count
    $failCount = @($repoResults | Where-Object { -not $_.Ok }).Count

    foreach ($r in $repoResults) {
        $repoMap[$r.Name] = $r.Repo
        if ($r.Ok -and $r.Repo) {
            Write-Host ("  ✓ {0,-32} {1}" -f $r.Name, $r.Repo) -ForegroundColor Green
        } elseif ($r.Ok) {
            Write-Host ("  · {0,-32} (无 repository 字段)" -f $r.Name) -ForegroundColor DarkGray
        } else {
            Write-Host ("  ✗ {0,-32} {1}" -f $r.Name, $r.Err) -ForegroundColor Yellow
        }
    }

    $sw.Stop()
    Write-Ok ("查询完成：{0} 成功，{1} 带仓库，{2} 失败，耗时 {3}" -f $okCount, $withRepo, $failCount, (Format-Duration $sw.Elapsed))
}

function Format-RepoUrl([string]$raw) {
    if (-not $raw) { return $null }
    $u = $raw.Trim()
    $u = $u -replace '^git\+', ''
    $u = $u -replace '^git://', 'https://'
    $u = $u -replace '^ssh://git@', 'https://'
    $u = $u -replace '^git@([^:]+):', 'https://$1/'
    $u = $u -replace '^github:', 'https://github.com/'
    $u = $u -replace '\.git$', ''
    if ($u -match '^[A-Za-z0-9_.\-]+/[A-Za-z0-9_.\-]+$') { $u = "https://github.com/$u" }
    return $u
}

# ── 步骤 4：写临时文件 ────────────────────────────────────────────────
Write-Step 4 "生成待编辑清单"
$sw = [System.Diagnostics.Stopwatch]::StartNew()

$tempFile = Join-Path $env:TEMP ("dsh-update-{0:yyyyMMdd-HHmmss}.txt" -f (Get-Date))
$lines = [System.Collections.Generic.List[string]]::new()
foreach ($p in $packages) {
    $repoUrl = Format-RepoUrl $repoMap[$p.Name]
    $lines.Add("# current: $($p.Current)")
    $lines.Add("$($p.Name)@$($p.Latest)")
    if ($repoUrl) { $lines.Add("# repo: $repoUrl") } else { $lines.Add("#") }
    $lines.Add("")
}
Set-Content -Path $tempFile -Value $lines -Encoding UTF8

$sw.Stop()
Write-Ok ("清单写入完成，耗时 {0}" -f (Format-Duration $sw.Elapsed))
Write-Info ("文件路径: $tempFile")
Write-Info ("文件大小: {0:N0} 字节 / {1} 行" -f (Get-Item $tempFile).Length, $lines.Count)
Write-Host ""
Write-Host "  编辑规则：" -ForegroundColor White
Write-Host "    · 未注释的行（包名@版本）= 要更新的包" -ForegroundColor DarkGray
Write-Host "    · 删除该行 = 跳过该包" -ForegroundColor DarkGray
Write-Host "    · # 开头为注释，可保留可删除" -ForegroundColor DarkGray

# ── 步骤 5：打开文件 + 双阶段静默检测 ────────────────────────────────
Write-Step 5 "打开清单文件"
if ($NoOpen) {
    Write-Warn2 "已指定 -NoOpen，跳过自动打开"
    Write-Info ("请手动打开: $tempFile")
} else {
    $opened = Open-FileClean -Path $tempFile -Method $Editor
    if ($opened) {
        Write-Ok ("已通过 {0} 打开" -f $Editor)
    } else {
        Write-Err "自动打开失败，请手动打开: $tempFile"
    }

    Write-Info ("双阶段静默检测：连续 {0} 轮、每轮 {1} 秒无输出才继续（检测控制台缓冲区最后一行变化）" `
        -f $ConfirmRounds, $IdleStableSeconds)
    $rounds = Wait-ConsoleQuiet -RoundStableSeconds $IdleStableSeconds `
                                -Rounds $ConfirmRounds `
                                -MaxSecondsPerRound $IdleMaxSeconds `
                                -FallbackSeconds $FallbackWaitSeconds

    $stableCount   = @($rounds | Where-Object { $_.Result -eq 'stabilized' }).Count
    $fallbackCount = @($rounds | Where-Object { $_.Result -eq 'fallback' }).Count
    $timeoutCount  = @($rounds | Where-Object { $_.Result -eq 'timeout' }).Count
    $totalS = ($rounds | Measure-Object -Property Elapsed -Sum).Sum

    if ($timeoutCount -gt 0) {
        Write-Warn2 ("有 {0} 轮超时，可能仍有零星日志" -f $timeoutCount)
        Write-Info "如仍有干扰可尝试：-IdleStableSeconds 4 -ConfirmRounds 3（共约 12 秒）"
    } elseif ($fallbackCount -gt 0 -and $stableCount -eq 0) {
        # explorer 打开本来就没日志，fallback 只是检测能力退化，不是失败
        if ($Editor -eq 'explorer') {
            Write-Ok ("检测退化为固定等待（{0:N1}s），explorer 打开无日志，可放心继续" -f $totalS)
        } else {
            Write-Warn2 ("检测退化（当前终端不支持缓冲区读取），累计等待 {0:N1}s" -f $totalS)
            Write-Info "如需精确检测，可改用 Windows Terminal 或 pwsh 7.4+"
        }
    } else {
        Write-Ok ("检测完成：{0} 轮稳定、{1} 轮退化，累计 {2:N1}s" -f $stableCount, $fallbackCount, $totalS)
    }
}

# ── 步骤 6：循环确认（方案 C）─────────────────────────────────────────
Write-Step 6 "等待确认"
Write-Host ""
Write-Host "  清单文件: $tempFile" -ForegroundColor Yellow
Write-Host ""
Write-Host "  在编辑器中修改并保存后，回到本终端输入：" -ForegroundColor White
Write-Host "    u2d    → 继续执行更新" -ForegroundColor Green
Write-Host "    q      → 取消退出" -ForegroundColor DarkYellow
Write-Host "    exit   → 取消退出" -ForegroundColor DarkYellow
Write-Host "    quit   → 取消退出" -ForegroundColor DarkYellow
Write-Host "    Ctrl+C → 随时中断" -ForegroundColor DarkYellow
Write-Host ""

$confirmed = $false
$cancelled = $false
while (-not $confirmed -and -not $cancelled) {
    $ans = Read-Host "  >"
    $lower = if ($null -eq $ans) { '' } else { $ans.Trim().ToLowerInvariant() }

    if ($lower -eq 'u2d') {
        $confirmed = $true
        Write-Ok "已确认（u2d），继续"
    }
    elseif ($lower -in @('q','exit','quit')) {
        $cancelled = $true
        Write-Host ""
        Write-Warn2 ("已取消（输入: '{0}'）" -f $ans)
        Write-Info "临时文件保留: $tempFile"
        Write-Info ("脚本总耗时: {0}" -f (Format-Duration $script:TotalSw.Elapsed))
    }
    else {
        if ([string]::IsNullOrEmpty($ans)) {
            Write-Warn2 "输入为空，请输入 u2d / q / exit / quit（Ctrl+C 中断）"
        } else {
            Write-Warn2 ("无效输入 '{0}'，请输入 u2d / q / exit / quit（Ctrl+C 中断）" -f $ans)
        }
    }
}

if ($cancelled) { return }

# ── 步骤 7：读回清单 ──────────────────────────────────────────────────
Write-Step 7 "读回编辑后的清单"
$sw = [System.Diagnostics.Stopwatch]::StartNew()

$allLines = Get-Content -Path $tempFile -Encoding UTF8
$selected = $allLines |
            ForEach-Object { $_.Trim() } |
            Where-Object { $_ -and -not $_.StartsWith('#') } |
            Select-Object -Unique

$sw.Stop()
Write-Info ("读取 {0} 行，其中有效行 {1} 条（去重后）" -f @($allLines).Count, @($selected).Count)

if (-not $selected) {
    Write-Warn2 "清单为空，无操作"
    Write-Info ("脚本总耗时: {0}" -f (Format-Duration $script:TotalSw.Elapsed))
    return
}

Write-Host ""
Write-Host "  最终选中更新的插件：" -ForegroundColor White
foreach ($s in $selected) { Write-Host "    • $s" -ForegroundColor Green }

# ── 步骤 8：打印 update 命令并等回车 ──────────────────────────────────
Write-Step 8 "生成 update 命令"

$quoted  = @($selected | ForEach-Object { if ($_ -match '[\s@]') { "'$_'" } else { $_ } })

Write-Host ""
Write-Host "  将要执行：" -ForegroundColor White
Write-Host ""
# 按整包名换行，绝不切断
$cmdLines = Format-UpdateCommand -Profile $Profile -QuotedPackages $quoted -Width 66
foreach ($l in $cmdLines) { Write-Host ("    {0}" -f $l) -ForegroundColor Yellow }
Write-Host ""
Write-Info ("共 {0} 个包" -f @($selected).Count)

$null = Read-Host "  按 Enter 执行（Ctrl+C 取消）"
Write-Ok "已确认，开始执行 update"

# ── 步骤 9：执行 update ───────────────────────────────────────────────
Write-Step 9 "执行 update"
$sw = [System.Diagnostics.Stopwatch]::StartNew()

& dsh plugin --profile $Profile update @selected
$updateExit = $LASTEXITCODE

$sw.Stop()
Write-Host ""
if ($updateExit -eq 0) {
    Write-Ok ("update 成功，耗时 {0}" -f (Format-Duration $sw.Elapsed))
} else {
    Write-Err ("update 退出码 {0}，耗时 {1}" -f $updateExit, (Format-Duration $sw.Elapsed))
    Write-Info "排查日志: C:\Users\$env:USERNAME\.dsh\profiles\$Profile\.plugin-manager\logs\"
}

# ── 收尾 ──────────────────────────────────────────────────────────────
$script:TotalSw.Stop()
Write-Step 10 "完成"
Write-Info ("脚本总耗时: {0}" -f (Format-Duration $script:TotalSw.Elapsed))
Write-Info ("临时文件:   $tempFile")
Write-Host ""
Write-Host "  ⚠ 别忘了完全重启 dsh desktop，新版本插件才会生效。" -ForegroundColor Yellow