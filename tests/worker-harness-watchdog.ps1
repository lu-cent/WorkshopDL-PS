# ============================================================
#  WorkshopDL-PS 看门狗 harness（手动运行，非 run-tests 门）
#  用法：powershell -NoProfile -ExecutionPolicy Bypass -File tests\worker-harness-watchdog.ps1
#        pwsh -NoProfile -File tests\worker-harness-watchdog.ps1
#  零真实网络：假 SteamCMD 由 csc 编译（控制台子系统，重定向可靠），
#  行为由环境变量 WDL_FAKE_MODE 控制（auth-stdout/auth-log/auth-quick/hang/ok/slow/stall-write/fail-fast）。
#  提取真实 worker 文本并按 Start-Download 同款手法注入 funcDefs，
#  单 AddScript + BeginInvoke（禁 Invoke/AddStatement）。
# ============================================================
$ErrorActionPreference = 'Stop'
$env:WDL_LANG = 'zh'   # i18n：本 harness 断言中文日志，显式锁定 zh（与 CI/系统区域无关）
$script:HTotal = 0; $script:HFailed = 0
function HAssert($Cond, $Name) {
    $script:HTotal++
    if ($Cond) { Write-Host "  PASS  $Name" } else { $script:HFailed++; Write-Host "  FAIL  $Name" }
}

$Root = Split-Path -Parent $PSScriptRoot
. (Join-Path $Root 'WorkshopDL-PS.ps1')   # dot-source 守卫：只暴露函数

# ---- 提取真实 worker 文本（锚点唯一） ----
$src = Get-Content (Join-Path $Root 'WorkshopDL-PS.ps1') -Raw -Encoding UTF8
$sm = '$workerText = ({'
$a = $src.IndexOf($sm)
$b = $src.IndexOf('}).ToString()', $a)
if ($a -lt 0 -or $b -lt 0) { throw 'worker 文本提取失败' }
$workerText = $src.Substring($a + $sm.Length, $b - ($a + $sm.Length))

# 与 Start-Download 的 funcDefs 保持一致（看门狗逻辑内联于 worker，未新增注入函数）
$injectNames = @('Get-WorkshopFailureReason','Get-RetryDelayMs','Get-FailureAdvice','T')
$funcDefs = ($injectNames | ForEach-Object { "function $_ {`n$((Get-Command $_).Definition)`n}" }) -join "`n"
$paramLine = 'param($Ids, $BatchSize)'
$pos = $workerText.IndexOf($paramLine) + $paramLine.Length
if ($pos -lt $paramLine.Length) { throw 'worker param line not found' }
$combined = $workerText.Substring(0, $pos) + "`n" + $funcDefs + "`n" + $workerText.Substring($pos)

# ---- csc 编译假 SteamCMD：解析参数→按 WDL_FAKE_MODE 模拟各场景 ----
$hDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wdl-watchdog-harness-" + $PID)
[void][System.IO.Directory]::CreateDirectory($hDir)
$csPath = Join-Path $hDir 'fake-steamcmd.cs'
$fakeExe = Join-Path $hDir 'fake-steamcmd.exe'
$cs = @'
using System;
using System.IO;
using System.Collections.Generic;
using System.Threading;

class FakeSteamCmd {
    static string FindInstallDir(string[] args) {
        for (int i = 0; i < args.Length; i++) {
            if (args[i] == "+force_install_dir" && i + 1 < args.Length) { return args[i + 1]; }
        }
        return null;
    }
    static string FindAppId(string[] args) {
        for (int i = 0; i < args.Length; i++) {
            if (args[i] == "+workshop_download_item" && i + 2 < args.Length) { return args[i + 1]; }
        }
        return null;
    }
    static List<string> FindIds(string[] args) {
        var ids = new List<string>();
        for (int i = 0; i < args.Length; i++) {
            if (args[i] == "+workshop_download_item" && i + 2 < args.Length) { ids.Add(args[i + 2]); i += 2; }
        }
        return ids;
    }
    static int Main(string[] args) {
        string mode = Environment.GetEnvironmentVariable("WDL_FAKE_MODE");
        if (string.IsNullOrEmpty(mode)) { mode = "ok"; }
        string installDir = FindInstallDir(args);
        string appId = FindAppId(args);
        List<string> ids = FindIds(args);
        if (mode == "auth-stdout") {
            Console.WriteLine("password: ");
            Console.Out.Flush();
            Thread.Sleep(3600000);
            return 0;
        }
        if (mode == "auth-log") {
            string exeDir = AppDomain.CurrentDomain.BaseDirectory;
            string logDir = Path.Combine(exeDir, "logs");
            Directory.CreateDirectory(logDir);
            string logPath = Path.Combine(logDir, "console_log.txt");
            File.AppendAllText(logPath, "\r\nCached credentials not found.\r\npassword: \r\n");
            Thread.Sleep(3600000);
            return 0;
        }
        if (mode == "auth-quick") {
            Console.WriteLine("Cached credentials not found.");
            Console.WriteLine("FAILED (No cached credentials and @NoPromptForPassword is set)");
            Console.Out.Flush();
            return 5;
        }
        if (mode == "stall-write") {
            // 每次 attempt 都往 content 目录新增一个文件再挂起（模拟末轮被 Stall 杀但目录有新增文件）
            if (installDir != null) {
                foreach (string id in ids) {
                    string wdir = Path.Combine(installDir, "steamapps", "workshop", "content", appId, id);
                    Directory.CreateDirectory(wdir);
                    File.WriteAllText(Path.Combine(wdir, "part-" + Guid.NewGuid().ToString("N") + ".bin"), "partial");
                }
            }
            Thread.Sleep(3600000);
            return 0;
        }
        if (mode == "hang") {
            Thread.Sleep(3600000);
            return 0;
        }
        if (mode == "slow") {
            int n = 0;
            while (true) {
                n++;
                Console.WriteLine("progress line " + n + " ........................................");
                Console.Out.Flush();
                Thread.Sleep(500);
            }
        }
        if (mode == "fail-fast") {
            // 立即输出 Failure 并退出：触发 worker 3000ms 分类退避（用于「退避期间取消」用例）
            foreach (string id in ids) {
                Console.WriteLine("ERROR! Download item " + id + " failed (Failure).");
            }
            Console.Out.Flush();
            return 0;
        }
        // ok（默认）
        Thread.Sleep(500);
        if (installDir != null) {
            foreach (string id in ids) {
                string dir = Path.Combine(installDir, "steamapps", "workshop", "content", appId, id);
                Directory.CreateDirectory(dir);
                File.WriteAllText(Path.Combine(dir, "mod.bin"), "fake-content-" + id);
                Console.WriteLine("Success. Downloaded item " + id + " from workshop");
            }
            Console.Out.Flush();
        }
        return 0;
    }
}
'@
Set-Content -LiteralPath $csPath -Value $cs -Encoding UTF8
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /optimize "/out:$fakeExe" $csPath | Out-Null
if (-not (Test-Path -LiteralPath $fakeExe)) { throw 'csc 编译假 SteamCMD 失败' }

function Get-FakeProcs {
    # 仅统计本 harness 编译的假 exe（按完整路径过滤）：同机并发跑其它 worktree 的 harness 时互不误判为孤儿
    $mine = @()
    foreach ($fp in @(Get-Process -Name 'fake-steamcmd' -ErrorAction SilentlyContinue)) {
        $pth = $null
        try { $pth = $fp.Path } catch { }
        if ($pth -and ($pth -ieq $fakeExe)) { $mine += $fp }
    }
    return $mine
}

function Run-Worker([string]$Mode, [string[]]$Ids, [int]$CancelAfterMs, [double]$StallLimitSec, [double]$CapSec, [int]$WaitMs, [switch]$BreakWatchdog, [string]$CancelOnLogMatch = '') {
    $env:WDL_FAKE_MODE = $Mode
    $td = Join-Path $hDir ("run-" + [guid]::NewGuid().ToString('N'))
    $installDir = Join-Path $td 'install'
    [void][System.IO.Directory]::CreateDirectory($installDir)
    $sync = [hashtable]::Synchronized(@{})
    $sync.En       = @{}   # 显式 zh：worker 内 T 返回原文（不翻译）
    $sync.Log      = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
    $sync.Pids     = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
    $sync.Cfg      = @{ SteamCmd = $fakeExe; SteamUser = ''; InstallDir = $installDir
                        Games = @{ '294100' = @{ Name = '环世界'; ModsDir = ''; CopyToMods = $false } } }
    $sync.AppId    = '294100'
    $sync.FailFast = $true
    $sync.Cancel   = $false
    $sync.Running  = $true
    $sync.StallLimitSec = $StallLimitSec
    $sync.CapSec        = $CapSec
    if ($BreakWatchdog) { $sync.StallLimitSec = 'not-a-number' }   # 注入看门狗内部异常（[double] 转换失败）
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'MTA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
    $rs.SessionStateProxy.SetVariable('sync', $sync)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($combined)            # 单 AddScript
    [void]$ps.AddArgument($Ids)               # Ids
    [void]$ps.AddArgument(20)                 # BatchSize
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $h = $ps.BeginInvoke()                    # BeginInvoke（禁 Invoke）
    $cancelAtMs = -1
    if ($CancelOnLogMatch) {
        # 等待 worker 日志出现锚点（如「秒后重试」= 已进入退避等待）后再取消：确定性命中退避窗口
        $deadline = [DateTime]::UtcNow.AddSeconds(15)
        while ([DateTime]::UtcNow -lt $deadline) {
            $curLog = ($sync.Log.ToArray() -join "`n")
            if ($curLog.IndexOf($CancelOnLogMatch, [System.StringComparison]::Ordinal) -ge 0) { break }
            Start-Sleep -Milliseconds 25
        }
        $sync.Cancel = $true
        $cancelAtMs = $sw.ElapsedMilliseconds
    } elseif ($CancelAfterMs -gt 0) {
        Start-Sleep -Milliseconds $CancelAfterMs
        $sync.Cancel = $true
        $cancelAtMs = $sw.ElapsedMilliseconds
    }
    $done = $h.AsyncWaitHandle.WaitOne($WaitMs)
    $sw.Stop()
    $elapsedMs = $sw.ElapsedMilliseconds
    $out = $null
    if ($done) { $out = $ps.EndInvoke($h) } else { try { $ps.Stop() } catch { } }
    $state = "$($ps.InvocationStateInfo.State)"
    $errCount = $ps.Streams.Error.Count
    $errs = @($ps.Streams.Error | ForEach-Object { "$_" })
    $log = @($sync.Log.ToArray())
    $running = $sync.Running
    $pidsLeft = $sync.Pids.Count
    try { $h.AsyncWaitHandle.Close() } catch { }
    $ps.Dispose(); $rs.Dispose()
    return [pscustomobject]@{ Done = $done; ElapsedMs = $elapsedMs; CancelAtMs = $cancelAtMs; State = $state; ErrCount = $errCount; Errs = $errs
                              Log = $log; Running = $running; PidsLeft = $pidsLeft; InstallDir = $installDir }
}

function Show-Errors($R, [string]$Tag) {
    if ($R.ErrCount -gt 0) { Write-Host ("        [{0} errors] {1}" -f $Tag, ($R.Errs -join ' | ')) }
}

# ---- 用例 1：auth-stdout（重定向 stdout 尾部出现 password:） ----
Write-Host '== 用例 1：auth-stdout =='
$r1 = Run-Worker -Mode 'auth-stdout' -Ids @('123456789') -CancelAfterMs 0 -StallLimitSec 3 -CapSec 8 -WaitMs 30000
Show-Errors $r1 '1'
$log1 = $r1.Log -join "`n"
HAssert ($r1.Done) '1: 30s 内完成'
HAssert ($r1.State -eq 'Completed' -and $r1.ErrCount -eq 0) '1: State=Completed 错误流 0'
HAssert ($r1.ElapsedMs -le 4000) "1: ≤4s 内进程被杀并结算（实际 $($r1.ElapsedMs)ms）"
HAssert (-not $r1.Running) '1: Running=false'
HAssert ($log1 -match '看门狗触发（AuthPrompt）') '1: 日志含 看门狗触发（AuthPrompt）'
HAssert ($log1 -match '请求密码/Steam Guard') '1: 日志含 请求密码/Steam Guard 指引'
HAssert ($log1 -match '已终止：成功 0，失败 1') '1: 汇总 成功 0 / 失败 1'
HAssert ($log1 -notmatch '已重试 3 次') '1: 未浪费 3 次重试'
HAssert ($log1 -match '原始日志：') '1: 诊断含 原始日志 路径'
HAssert ($log1 -match '失败项：123456789') '1: 诊断含 失败项 汇总'
HAssert ($r1.PidsLeft -eq 0) '1: PID 列表已清空'
$left1 = @(Get-FakeProcs)
HAssert ($left1.Count -eq 0) '1: 无孤儿假进程'

# ---- 用例 2：auth-log（仅写 <exe>\logs\console_log.txt，stdout 无提示） ----
Write-Host '== 用例 2：auth-log（console_log 分支） =='
$r2 = Run-Worker -Mode 'auth-log' -Ids @('123456789') -CancelAfterMs 0 -StallLimitSec 3 -CapSec 8 -WaitMs 30000
Show-Errors $r2 '2'
$log2 = $r2.Log -join "`n"
HAssert ($r2.Done) '2: 30s 内完成'
HAssert ($r2.State -eq 'Completed' -and $r2.ErrCount -eq 0) '2: State=Completed 错误流 0'
HAssert ($r2.ElapsedMs -le 4000) "2: ≤4s 内进程被杀并结算（实际 $($r2.ElapsedMs)ms）"
HAssert (-not $r2.Running) '2: Running=false'
HAssert ($log2 -match '看门狗触发（AuthPrompt）') '2: 日志含 看门狗触发（AuthPrompt）'
HAssert ($log2 -match '请求密码/Steam Guard') '2: 日志含 请求密码/Steam Guard 指引'
HAssert ($log2 -match '已终止：成功 0，失败 1') '2: 汇总 成功 0 / 失败 1'
HAssert ($log2 -notmatch '已重试 3 次') '2: 未浪费 3 次重试'
$left2 = @(Get-FakeProcs)
HAssert ($left2.Count -eq 0) '2: 无孤儿假进程'

# ---- 用例 3：hang（无输出无磁盘进展 → Stall → 按 Timeout 重试至 maxRetry） ----
Write-Host '== 用例 3：hang（Stall → Timeout 重试） =='
$r3 = Run-Worker -Mode 'hang' -Ids @('123456789') -CancelAfterMs 0 -StallLimitSec 3 -CapSec 8 -WaitMs 60000
Show-Errors $r3 '3'
$log3 = $r3.Log -join "`n"
HAssert ($r3.Done) '3: 60s 内完成'
HAssert ($r3.State -eq 'Completed' -and $r3.ErrCount -eq 0) '3: State=Completed 错误流 0'
HAssert (-not $r3.Running) '3: Running=false'
$stallCount = ([regex]::Matches($log3, '看门狗触发（Stall）')).Count
HAssert ($stallCount -eq 3) "3: 看门狗触发（Stall）次数=3（实际 $stallCount）"
HAssert ($log3 -notmatch '看门狗触发（Cap）') '3: 未误触 Cap'
HAssert ($log3 -match '下载失败（已重试 3 次）') '3: 末轮按已重试 3 次结算'
HAssert ($log3 -match '已终止：成功 0，失败 1') '3: 汇总 成功 0 / 失败 1'
HAssert ($log3 -notmatch '下载成功') '3: 无成功误判'
HAssert ($log3 -match '→ \[Timeout\]') '3: 诊断含 Timeout 原因建议'
HAssert ($log3 -match '原始日志：') '3: 诊断含 原始日志 路径'
HAssert ($log3 -match '失败项：123456789') '3: 诊断含 失败项 汇总'
HAssert ($r3.PidsLeft -eq 0) '3: PID 列表已清空'
$left3 = @(Get-FakeProcs)
HAssert ($left3.Count -eq 0) '3: 无孤儿假进程'

# ---- 用例 4：ok（正常 Success 不受看门狗影响，回归） ----
Write-Host '== 用例 4：ok（回归） =='
$r4 = Run-Worker -Mode 'ok' -Ids @('2009463077', '1234567890') -CancelAfterMs 0 -StallLimitSec 3 -CapSec 8 -WaitMs 30000
Show-Errors $r4 '4'
$log4 = $r4.Log -join "`n"
HAssert ($r4.Done) '4: 30s 内完成'
HAssert ($r4.State -eq 'Completed' -and $r4.ErrCount -eq 0) '4: State=Completed 错误流 0'
HAssert (-not $r4.Running) '4: Running=false'
HAssert ($log4 -notmatch '看门狗触发') '4: 未触发看门狗'
HAssert ($log4 -match '全部完成：成功 2，失败 0') '4: 汇总行正确'
HAssert ($log4 -match '\[2009463077\] 下载成功') '4: 2009463077 下载成功'
HAssert ($log4 -match '\[1234567890\] 下载成功') '4: 1234567890 下载成功'
HAssert ($log4 -notmatch '第 2 次尝试成功') '4: 均为第 1 次尝试成功'
$left4 = @(Get-FakeProcs)
HAssert ($left4.Count -eq 0) '4: 无孤儿假进程'

# ---- 用例 5：hang + Cancel（停止按钮即时终止，≤4s 结束） ----
Write-Host '== 用例 5：hang + Cancel =='
$r5 = Run-Worker -Mode 'hang' -Ids @('123456789') -CancelAfterMs 1200 -StallLimitSec 3 -CapSec 8 -WaitMs 30000
Show-Errors $r5 '5'
$log5 = $r5.Log -join "`n"
HAssert ($r5.Done) '5: 30s 内完成'
HAssert ($r5.State -eq 'Completed' -and $r5.ErrCount -eq 0) '5: State=Completed 错误流 0'
HAssert ($r5.ElapsedMs -le 4000) "5: ≤4s 结束（实际 $($r5.ElapsedMs)ms）"
HAssert (-not $r5.Running) '5: Running=false'
HAssert ($log5 -match '已取消') '5: 日志含 已取消'
HAssert ($log5 -match '已取消：成功 0，失败 0') '5: 取消汇总行正确'
HAssert ($log5 -notmatch '看门狗触发') '5: 取消不误报看门狗触发'
HAssert ($log5 -notmatch '已重试 3 次') '5: 未按失败结算'
HAssert ($r5.PidsLeft -eq 0) '5: PID 列表已清空'
$left5 = @(Get-FakeProcs)
HAssert ($left5.Count -eq 0) '5: 无孤儿假进程'

# ---- 用例 6：slow + Cap（持续有输出，仍受 Cap 上限约束） ----
Write-Host '== 用例 6：slow + Cap =='
$r6 = Run-Worker -Mode 'slow' -Ids @('123456789') -CancelAfterMs 0 -StallLimitSec 10 -CapSec 2 -WaitMs 60000
Show-Errors $r6 '6'
$log6 = $r6.Log -join "`n"
HAssert ($r6.Done) '6: 60s 内完成'
HAssert ($r6.State -eq 'Completed' -and $r6.ErrCount -eq 0) '6: State=Completed 错误流 0'
HAssert (-not $r6.Running) '6: Running=false'
$capCount = ([regex]::Matches($log6, '看门狗触发（Cap）')).Count
HAssert ($capCount -eq 3) "6: 看门狗触发（Cap）次数=3（实际 $capCount）"
HAssert ($log6 -notmatch '看门狗触发（Stall）') '6: 输出持续进展未误触 Stall'
HAssert ($log6 -match '下载失败（已重试 3 次）') '6: 末轮按已重试 3 次结算'
HAssert ($log6 -match '已终止：成功 0，失败 1') '6: 汇总 成功 0 / 失败 1'
HAssert ($log6 -notmatch '视为成功') '6: 未走文件系统兜底误判成功'
$left6 = @(Get-FakeProcs)
HAssert ($left6.Count -eq 0) '6: 无孤儿假进程'

# ---- 用例 7：auth-quick（@NoPromptForPassword 快速失败退出：输出兜底识别 AuthPrompt） ----
Write-Host '== 用例 7：auth-quick（快速失败退出） =='
$r7 = Run-Worker -Mode 'auth-quick' -Ids @('123456789') -CancelAfterMs 0 -StallLimitSec 3 -CapSec 8 -WaitMs 30000
Show-Errors $r7 '7'
$log7 = $r7.Log -join "`n"
HAssert ($r7.Done) '7: 30s 内完成'
HAssert ($r7.State -eq 'Completed' -and $r7.ErrCount -eq 0) '7: State=Completed 错误流 0'
HAssert ($r7.ElapsedMs -le 4000) "7: ≤4s 结束（实际 $($r7.ElapsedMs)ms）"
HAssert (-not $r7.Running) '7: Running=false'
HAssert ($log7 -match '请求密码/Steam Guard') '7: 日志含 请求密码/Steam Guard 指引'
HAssert ($log7 -notmatch '已重试 3 次') '7: 未浪费 3 次重试'
HAssert ($log7 -match '已终止：成功 0，失败 1') '7: 汇总 成功 0 / 失败 1'
$left7 = @(Get-FakeProcs)
HAssert ($left7.Count -eq 0) '7: 无孤儿假进程'

# ---- 用例 8：stall-write（末轮被 Stall 杀且目录有新增文件 → 不得判成功） ----
Write-Host '== 用例 8：stall-write（末轮 Stall 杀 + 目录新增文件 ≠ 成功） =='
$r8 = Run-Worker -Mode 'stall-write' -Ids @('123456789') -CancelAfterMs 0 -StallLimitSec 3 -CapSec 8 -WaitMs 60000
Show-Errors $r8 '8'
$log8 = $r8.Log -join "`n"
HAssert ($r8.Done) '8: 60s 内完成'
HAssert ($r8.State -eq 'Completed' -and $r8.ErrCount -eq 0) '8: State=Completed 错误流 0'
HAssert (-not $r8.Running) '8: Running=false'
$cnt8 = @(Get-ChildItem -LiteralPath (Join-Path $r8.InstallDir 'steamapps\workshop\content\294100\123456789') -File -ErrorAction SilentlyContinue).Count
HAssert ($cnt8 -ge 3) "8: 前提成立——3 次 attempt 均写入新增文件（实际 $cnt8 个）"
HAssert ($log8 -notmatch '视为成功') '8: 未走文件系统兜底误判成功'
HAssert ($log8 -notmatch '下载成功') '8: 无下载成功误判'
HAssert ($log8 -match '下载失败（已重试 3 次）') '8: 末轮按失败结算'
HAssert ($log8 -match '已终止：成功 0，失败 1') '8: 汇总 成功 0 / 失败 1'
HAssert (([regex]::Matches($log8, '看门狗触发（Stall）')).Count -eq 3) '8: 3 次 Stall 触发'
$left8 = @(Get-FakeProcs)
HAssert ($left8.Count -eq 0) '8: 无孤儿假进程'

# ---- 用例 9：看门狗内部异常（不逃逸、先杀子进程、attempt 继续按 Timeout 结算） ----
Write-Host '== 用例 9：看门狗内部异常 =='
$r9 = Run-Worker -Mode 'hang' -Ids @('123456789') -CancelAfterMs 0 -StallLimitSec 3 -CapSec 8 -WaitMs 30000 -BreakWatchdog
Show-Errors $r9 '9'
$log9 = $r9.Log -join "`n"
HAssert ($r9.Done) '9: 30s 内完成'
HAssert ($r9.State -eq 'Completed' -and $r9.ErrCount -eq 0) '9: State=Completed 错误流 0'
HAssert (-not $r9.Running) '9: Running=false'
$errCnt9 = ([regex]::Matches($log9, '看门狗内部异常')).Count
HAssert ($errCnt9 -eq 3) "9: 看门狗内部异常日志=3（实际 $errCnt9）"
HAssert ($log9 -match '尝试终止 SteamCMD') '9: 日志含 尝试终止 SteamCMD'
HAssert ($log9 -notmatch '下载线程异常|EXCEPTION') '9: 异常未逃逸到 worker 外层 catch'
HAssert ($log9 -match '下载失败（已重试 3 次）') '9: 末轮按已重试 3 次结算'
HAssert ($log9 -match '已终止：成功 0，失败 1') '9: 汇总 成功 0 / 失败 1'
HAssert ($r9.PidsLeft -eq 0) '9: PID 列表已清空'
$left9 = @(Get-FakeProcs)
HAssert ($left9.Count -eq 0) '9: 异常路径仍杀掉假进程（无孤儿）'

# ---- 用例 10：fail-fast（第 1 次失败后 3000ms 退避期间 Cancel → 退避可中断，立即结算已取消） ----
Write-Host '== 用例 10：退避等待期间 Cancel =='
$r10 = Run-Worker -Mode 'fail-fast' -Ids @('123456789') -CancelAfterMs 0 -StallLimitSec 3 -CapSec 8 -WaitMs 30000 -CancelOnLogMatch '秒后重试'
Show-Errors $r10 '10'
$log10 = $r10.Log -join "`n"
$latency10 = 999999
if ($r10.CancelAtMs -ge 0) { $latency10 = $r10.ElapsedMs - $r10.CancelAtMs }
HAssert ($r10.Done) '10: 30s 内完成'
HAssert ($r10.State -eq 'Completed' -and $r10.ErrCount -eq 0) '10: State=Completed 错误流 0'
HAssert (-not $r10.Running) '10: Running=false'
HAssert ($log10 -match '第 1 次尝试后仍有 1 个失败') '10: 前提成立——第 1 次失败后进入 3000ms 退避'
HAssert ($log10 -notmatch '第 2 次尝试后') '10: 未进入第 2 次退避（退避等待中被取消）'
HAssert ($latency10 -le 1500) "10: 取消后 ≤1.5s 结束（实际 ${latency10}ms）"
HAssert ($r10.ElapsedMs -le 3000) "10: 全程 ≤3s（3000ms 退避被中断，实际 $($r10.ElapsedMs)ms）"
HAssert ($log10 -notmatch '已重试 3 次') '10: 未按失败结算'
HAssert ($log10 -match '已取消') '10: 日志含 已取消'
HAssert ($log10 -match '已取消：成功 0，失败 0') '10: 取消汇总行正确'
HAssert ($r10.PidsLeft -eq 0) '10: PID 列表已清空'
$left10 = @(Get-FakeProcs)
HAssert ($left10.Count -eq 0) '10: 无孤儿假进程'

# 清理残留假进程 + 临时目录
foreach ($p in @(Get-FakeProcs)) { try { & taskkill.exe /f /t /pid $p.Id 2>$null | Out-Null } catch { } }
Remove-Item -LiteralPath $hDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host ("harness: {0}, failed: {1}" -f $script:HTotal, $script:HFailed)
if ($script:HFailed -eq 0) { Write-Host 'HARNESS ALL PASS'; exit 0 } else { Write-Host ("HARNESS FAILED: {0}" -f $script:HFailed); exit 1 }
