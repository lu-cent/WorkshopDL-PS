# ============================================================
#  WorkshopDL-PS 纯函数测试运行器
#  用法：pwsh -NoProfile -File tests\run-tests.ps1
#        powershell -NoProfile -File tests\run-tests.ps1
#  兼容：Windows PowerShell 5.1 / PowerShell 7（无 PS7-only 语法）
#  末行输出 ALL PASS（exit 0）或 FAILED: n（exit 1）
# ============================================================

$ErrorActionPreference = 'Continue'
$script:Total  = 0
$script:Failed = 0

function Assert($Condition, $Name) {
    $script:Total++
    if ($Condition) {
        Write-Host "  PASS  $Name"
    } else {
        $script:Failed++
        Write-Host "  FAIL  $Name"
    }
}

# 比较字符串数组（保序、逐元素、区分大小写），失败时打印期望/实际
function Assert-StringArray($Actual, [string[]]$Expected, $Name) {
    $a = @($Actual)
    $e = @($Expected)
    $ok = ($a.Count -eq $e.Count)
    if ($ok) {
        for ($i = 0; $i -lt $e.Count; $i++) {
            if ([string]$a[$i] -cne $e[$i]) { $ok = $false; break }
        }
    }
    if (-not $ok) {
        Write-Host ("        expected=[" + ($e -join ', ') + "]  actual=[" + ($a -join ', ') + "]")
    }
    Assert $ok $Name
}

# dot-source 主脚本（tests/ 上一级，绝对路径定位）。
# 主脚本内的 dot-source 守卫保证此处不构建/显示 UI。
$MainScript = Join-Path (Split-Path -Parent $PSScriptRoot) 'WorkshopDL-PS.ps1'
. $MainScript

# ---------------- Extract-ModIds ----------------
Write-Host '== Extract-ModIds =='

function Test-ExtractCase([string]$Text, [string[]]$Expected, $Name) {
    try {
        $actual = @(Extract-ModIds $Text)
        Assert-StringArray $actual $Expected $Name
    } catch {
        Assert $false "$Name [异常: $($_.Exception.Message)]"
    }
}

Test-ExtractCase "123456789, 987654321`n123456789" @('123456789','987654321') '裸列表：去重保序'
Test-ExtractCase "12345 294100" @('294100') '裸数字 6 位起（5 位不收）'
Test-ExtractCase "https://steamcommunity.com/sharedfiles/filedetails/?id=2009463077" @('2009463077') 'filedetails URL 提取 id'
Test-ExtractCase "workshop_download_item 294100 2009463077`nworkshop_download_item 294100 1234567890" @('2009463077','1234567890') 'SteamCMD 脚本：只收 ModID，AppID 294100 不得出现'
Test-ExtractCase "https://steamcommunity.com/app/294100/workshop/" @() '工坊主页 URL：剔除不收'
Test-ExtractCase "filedetails/?id=111111111 222222222" @('111111111','222222222') '混合：URL id + 裸数字'
Test-ExtractCase "" @() '空串'
Test-ExtractCase "没有任何数字的文本" @() '无数字文本'
Test-ExtractCase "https://steamcommunity.com/sharedfiles/filedetails/?id=123456789&searchtext=7654321" @('123456789') 'N2: URL 尾随参数数字不误收'
Test-ExtractCase "filedetails/?id=111111111,222222222" @('111111111','222222222') 'N2: 逗号相邻裸 ID 保留'
Test-ExtractCase "filedetails/?id=111111111；222222222" @('111111111','222222222') 'N2: 中文分号相邻裸 ID 保留'

# ---------------- Get-WorkshopFailureReason ----------------
Write-Host '== Get-WorkshopFailureReason =='

function Test-ReasonCase([string]$LogText, [string]$ItemId, [string]$Expected, $Name) {
    try {
        $actual = Get-WorkshopFailureReason $LogText $ItemId
        Assert ($actual -ceq $Expected) $Name
    } catch {
        Assert $false "$Name [异常: $($_.Exception.Message)]"
    }
}

Test-ReasonCase "ERROR! Download item 2009463077 failed (Timeout)." '2009463077' 'Timeout' 'Timeout 行 → Timeout'
Test-ReasonCase "ERROR! Download item 2009463077 failed (Failure)." '2009463077' 'Failure' 'Failure 行 → Failure'
Test-ReasonCase "ERROR! Download item 2009463077 failed (No subscription)." '2009463077' 'No subscription' 'No subscription 行'
Test-ReasonCase "Success. Downloaded item 2009463077 from workshop" '2009463077' '' '无 failed 行 → 空串'
Test-ReasonCase "ERROR! Download item 9999999999 failed (Timeout)." '2009463077' '' '其他 id 的行不误配'
Test-ReasonCase "Logging in user 'x' to Steam Public...FAILED (Rate Limit Exceeded)." '2009463077' 'Rate Limit Exceeded' 'Rate Limit 登录行兜底 → Rate Limit Exceeded'
Test-ReasonCase "Logging in user 'x' to Steam Public...FAILED (Rate Limit Exceeded).`nSuccess. Downloaded item 2009463077 from workshop" '2009463077' '' 'Rate Limit 但有 Success 行 → 空串'
Test-ReasonCase "Logging in user 'x' to Steam Public...FAILED (Rate Limit Exceeded).`nSuccess. Downloaded item 20094630770 from workshop" '2009463077' 'Rate Limit Exceeded' 'Rate Limit + 前缀相同其他 id 不算本项成功'

# ---------------- Get-RetryDelayMs ----------------
Write-Host '== Get-RetryDelayMs =='

function Test-DelayCase([string]$Reason, [int]$Attempt, [int]$Expected, $Name) {
    try {
        $actual = Get-RetryDelayMs $Reason $Attempt
        Assert ($actual -eq $Expected) $Name
    } catch {
        Assert $false "$Name [异常: $($_.Exception.Message)]"
    }
}

Test-DelayCase 'Timeout' 1 500 'Timeout,1 → 500'
Test-DelayCase 'timeout' 3 500 'Timeout 忽略大小写'
Test-DelayCase 'No subscription' 1 -1 'No subscription,1 → -1（不重试）'
Test-DelayCase 'Rate Limit Exceeded' 1 -1 'Rate Limit,1 → -1（不重试）'
Test-DelayCase 'Failure' 1 3000 'Failure,1 → 3000'
Test-DelayCase 'Failure' 2 6000 'Failure,2 → 6000'
Test-DelayCase 'Failure' 3 12000 'Failure,3 → 12000'
Test-DelayCase 'Failure' 4 12000 'Failure,4 → 12000（封顶）'
Test-DelayCase '' 1 3000 '空原因,1 → 3000'
Test-DelayCase 'No Connection' 2 6000 'No Connection,2 → 6000'

# ---------------- Get-FailureAdvice ----------------
Write-Host '== Get-FailureAdvice =='

function Test-AdviceCase([string]$Reason, [string]$Needle, $Name) {
    $a = ''
    try { $a = [string](Get-FailureAdvice $Reason) } catch { Assert $false "$Name [异常: $($_.Exception.Message)]"; return }
    Assert ($a -and $a.Contains($Needle)) $Name
}

Test-AdviceCase 'Timeout' '超时' 'Timeout → 建议含 超时'
Test-AdviceCase 'No subscription' '账号' 'No subscription → 建议含 账号'
Test-AdviceCase 'Failure' '账号' 'Failure → 建议含 账号'
Test-AdviceCase 'Rate Limit Exceeded' '1 小时' 'Rate Limit → 建议含 1 小时'
Test-AdviceCase 'Access Denied' '权限' 'Access Denied → 建议非空（含 权限）'
Assert ([string]::IsNullOrEmpty((Get-FailureAdvice ''))) '空原因 → 空建议'
Assert ([string]::IsNullOrEmpty((Get-FailureAdvice 'Unknown'))) 'Unknown → 空建议'

# 静态：Get-FailureAdvice 已拼入 worker 注入的 funcDefs
$ps1Text = [System.IO.File]::ReadAllText($MainScript, [System.Text.Encoding]::UTF8)
Assert ($ps1Text -match 'Get-Command Get-FailureAdvice') 'funcDefs 注入包含 Get-FailureAdvice'

# ---------------- Normalize-InstallDir ----------------
Write-Host '== Normalize-InstallDir =='

function Test-NormCase([string]$In, [string]$Expected, $Name) {
    $a = Normalize-InstallDir $In
    if ($a -cne $Expected) { Write-Host "        expected='$Expected' actual='$a'" }
    Assert ($a -ceq $Expected) $Name
}

Test-NormCase 'C:\steamapps' 'C:\' 'M3: 盘根 steamapps→X:\'
Test-NormCase 'D:\lib\steamapps_backup' 'D:\lib\steamapps_backup' 'M3: steamapps 前缀目录不误截'
Test-NormCase '\\srv\steamapps\share' '\\srv\steamapps' 'M3: UNC 保留共享根'
Test-NormCase 'C:\SteamCMD\' 'C:\SteamCMD' 'M3: 无 marker 统一 Trim'
Test-NormCase 'D:\Games\steamapps\common\x' 'D:\Games' 'M3: 子路径截断回根'
Test-NormCase 'D:\Games[2024]\steamapps\workshop' 'D:\Games[2024]' 'M3+H1: 方括号根保留'
Test-NormCase '' '' 'M3: 空串原样'

# ---------------- Load-Config 类型校验 ----------------
Write-Host '== Load-Config =='

$origConfigDir = $ConfigDir; $origConfigPath = $ConfigPath; $origCfgErr = $script:ConfigLoadError
$script:ConfigLoadError = $null
$td = Join-Path ([System.IO.Path]::GetTempPath()) ("wdlcfg" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($td)
$ConfigDir = $td; $ConfigPath = Join-Path $td 'config.json'
Set-Content -LiteralPath $ConfigPath -Value '"hello"' -Encoding UTF8
$c = Load-Config
Assert ($c.Games -is [hashtable]) 'M1: 字符串配置→默认 hashtable'
Assert (Test-Path -LiteralPath "$ConfigPath.corrupt") 'M1: 损坏文件已备份'
Assert ($script:ConfigLoadError) 'M1: 错误已记录'
Set-Content -LiteralPath $ConfigPath -Value '{"Games":null}' -Encoding UTF8
$c2 = Load-Config
Assert ($c2.Games -is [hashtable] -and $c2.Games.Count -eq 0) 'M1: Games=null→空表不抛'
Set-Content -LiteralPath $ConfigPath -Value '{"Games":{"294100":{"Name":"x","ModsDir":"","CopyToMods":"false"}}}' -Encoding UTF8
$c3 = Load-Config
Assert ($c3.Games['294100'].CopyToMods -eq $false) 'L10: 字符串"false"→False'
Remove-Item -LiteralPath $td -Recurse -Force
$ConfigDir = $origConfigDir; $ConfigPath = $origConfigPath; $script:ConfigLoadError = $origCfgErr

# ---------------- Test-GlobalConfigComplete 方括号路径 ----------------
Write-Host '== Test-GlobalConfigComplete =='

$tb = Join-Path ([System.IO.Path]::GetTempPath()) ("wdltest[" + [guid]::NewGuid().ToString('N') + "]")
[void][System.IO.Directory]::CreateDirectory($tb)
Set-Content -LiteralPath (Join-Path $tb 'steamcmd.exe') -Value 'x'
$cfgT = @{ SteamCmd = (Join-Path $tb 'steamcmd.exe'); InstallDir = $tb }
Assert (Test-GlobalConfigComplete $cfgT) 'H1: 方括号目录下完整性检查=True'
Assert (-not (Test-GlobalConfigComplete @{ SteamCmd = $tb; InstallDir = $tb })) 'L11: SteamCmd 是目录→False'
Remove-Item -LiteralPath $tb -Recurse -Force

# ---------------- 汇总 ----------------
Write-Host ''
Write-Host ("tests: {0}, failed: {1}" -f $script:Total, $script:Failed)
if ($script:Failed -eq 0) {
    Write-Host 'ALL PASS'
    exit 0
} else {
    Write-Host ("FAILED: {0}" -f $script:Failed)
    exit 1
}