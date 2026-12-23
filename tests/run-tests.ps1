# ============================================================
#  WorkshopDL-PS 纯函数测试运行器
#  用法：pwsh -NoProfile -File tests\run-tests.ps1
#        powershell -NoProfile -File tests\run-tests.ps1
#  兼容：Windows PowerShell 5.1 / PowerShell 7（无 PS7-only 语法）
#  末行输出 ALL PASS（exit 0）或 FAILED: n（exit 1）
# ============================================================

$ErrorActionPreference = 'Continue'
$env:WDL_LANG = 'zh'   # i18n：本测试断言中文输出，显式锁定 zh（与系统区域无关）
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

# ---------------- i18n: Resolve-UiLang / EnTable / T / Get-GameDisplayName / 静态回归 ----------------
Write-Host '== i18n: Resolve-UiLang =='

$langCases = @(
    @('en-US', 'zh-CN', 'en', 'env=en-US 覆盖 zh-CN 系统'),
    @('EN',    'zh-CN', 'en', 'env=EN 大小写不敏感'),
    @('en-GB', '',      'en', 'env=en-GB'),
    @('zh',    'en-US', 'zh', 'env=zh 覆盖 en-US 系统'),
    @('zh-CN', 'en-US', 'zh', 'env=zh-CN'),
    @('zh-Hans','en-US','zh', 'env=zh-Hans'),
    @('',      'zh-CN', 'zh', '空 env + zh-CN 系统'),
    @('',      'zh-Hans','zh','空 env + zh-Hans 系统'),
    @('',      'zh-TW', 'zh', '空 env + zh-TW 系统'),
    @('',      'en-US', 'en', '空 env + en-US 系统'),
    @('',      'ja-JP', 'en', '空 env + 非中文系统 → en'),
    @($null,   'zh-CN', 'zh', 'null env + zh-CN 系统'),
    @('  zh  ', 'en-US','zh', 'env 带空白 trim'),
    @('fr',    'zh-CN', 'zh', '未识别 env 回落系统语言'),
    @('',      $null,   'en', '空 env + null culture → en')
)
foreach ($lc in $langCases) {
    $got = Resolve-UiLang $lc[0] $lc[1]
    Assert ($got -ceq $lc[2]) ("Resolve-UiLang: " + $lc[3] + " → $got")
}

Write-Host '== i18n: EnTable 完整性 =='
$enTbl = $script:EnTable
$usedKeys = New-Object System.Collections.Generic.HashSet[string]
$srcText = [System.IO.File]::ReadAllText($MainScript, [System.Text.Encoding]::UTF8)
foreach ($m in [regex]::Matches($srcText, "\bT\s+'((?:[^']|'')*)'")) {
    [void]$usedKeys.Add($m.Groups[1].Value.Replace("''", "'"))
}
foreach ($m in [regex]::Matches($srcText, '\bT\s+"([^"]*)"')) {
    [void]$usedKeys.Add($m.Groups[1].Value)
}
Assert ($enTbl -is [hashtable] -and $enTbl.Count -ge 80) ("EnTable 存在且 Count=$($enTbl.Count) ≥ 80")
$badKey = 0; $badVal = 0; $cjkVal = 0
foreach ($k in $enTbl.Keys) {
    if ([string]::IsNullOrWhiteSpace([string]$k)) { $badKey++ }
    $v = [string]$enTbl[$k]
    if ([string]::IsNullOrWhiteSpace($v)) { $badVal++ }
    if ($v -match '[\u4e00-\u9fff]') { $cjkVal++ }
}
Assert ($badKey -eq 0) 'EnTable: 所有 key 非空'
Assert ($badVal -eq 0) 'EnTable: 所有 value 非空'
Assert ($cjkVal -eq 0) "EnTable: value 不含 CJK 字符（违规 $cjkVal 条）"

$missingKeys = @()
foreach ($k in $usedKeys) { if (-not $enTbl.ContainsKey($k)) { $missingKeys += $k } }
$unusedKeys = @()
foreach ($k in $enTbl.Keys) { if (-not $usedKeys.Contains($k)) { $unusedKeys += $k } }
Assert ($usedKeys.Count -ge 80) "静态: ps1 中 T 调用 key 数=$($usedKeys.Count)（≥80）"
Assert ($missingKeys.Count -eq 0) ("静态: 所有 T 调用 key 均在 EnTable 中（缺失 " + $missingKeys.Count + "）")
Assert ($unusedKeys.Count -eq 0) ("静态: EnTable 无未使用条目（多余 " + $unusedKeys.Count + "）")

Write-Host '== i18n: T 行为 =='
$origLang = $script:Lang
$origSync = $script:sync
try {
    $script:Lang = 'zh'
    Assert ((T '开始下载') -ceq '开始下载') 'T(zh): 返回 key 原文'
    Assert ((T '配置：{0}' 'RimWorld') -ceq '配置：RimWorld') 'T(zh): 占位符格式化作用于 key'
    $script:Lang = 'en'
    Assert ((T '开始下载') -ceq 'Start download') 'T(en): 返回英文翻译'
    Assert ((T '(批次 {0}/{1}) 下载 {2} 个 Mod：{3}' 1 2 3 'a, b') -ceq '(Batch 1/2) Downloading 3 mod(s): a, b') 'T(en): 多占位符格式化正确'
    Assert ((T '不存在的 key') -ceq '不存在的 key') 'T(en): 缺 key 回落原文'
    # worker 场景：$script:EnTable 不可见（worker runspace），由 $sync.En 驱动
    $savedTbl = $script:EnTable
    try {
        $script:EnTable = $null
        $script:sync = @{ En = @{ '开始下载' = 'Start download'; '配置：{0}' = 'Configure: {0}' } }
        Assert ((T '开始下载') -ceq 'Start download') 'T(worker,en): $sync.En 非空时翻译'
        Assert ((T '配置：{0}' 'RimWorld') -ceq 'Configure: RimWorld') 'T(worker,en): 带参数格式化'
        $script:sync = @{ En = @{} }
        Assert ((T '开始下载') -ceq '开始下载') 'T(worker,zh): $sync.En 空表返回 key'
    } finally {
        $script:EnTable = $savedTbl
    }
} finally {
    $script:Lang = $origLang
    $script:sync = $origSync
}

Write-Host '== i18n: Get-GameDisplayName =='
$gRim = @{ Name = '环世界 (RimWorld)' }
$gExplicit = @{ Name = 'x'; En = 'Explicit Name' }
$gCustom = @{ Name = 'My Custom Game' }
try {
    $script:Lang = 'zh'
    Assert ((Get-GameDisplayName $gRim '294100') -ceq '环世界 (RimWorld)') 'GameDisplay(zh): 返回中文原名'
    $script:Lang = 'en'
    Assert ((Get-GameDisplayName $gRim '294100') -ceq 'RimWorld') 'GameDisplay(en): 按 AppId 取预设 En'
    Assert ((Get-GameDisplayName @{ Name = '求生之路2 (L4D2)' }) -ceq 'Left 4 Dead 2 (L4D2)') 'GameDisplay(en): 无 AppId 按原名匹配预设'
    Assert ((Get-GameDisplayName $gExplicit '999') -ceq 'Explicit Name') 'GameDisplay(en): 显式 En 优先'
    Assert ((Get-GameDisplayName $gCustom '999') -ceq 'My Custom Game') 'GameDisplay(en): 自定义游戏回落存储名'
    Assert ((Get-GameDisplayName $null '294100') -ceq '') 'GameDisplay: null 安全返回空串'
} finally {
    $script:Lang = $origLang
}

Write-Host '== i18n: 静态回归 =='
$cjkRe = '[\u4e00-\u9fff]'
$staticPats = @(
    @(('\.Text\s*=\s*"[^"]*' + $cjkRe), '.Text 赋值无直接中文'),
    @(('\.Title\s*=\s*"[^"]*' + $cjkRe), '.Title 赋值无直接中文'),
    @(('Write-Log\s+"[^"]*' + $cjkRe), 'Write-Log 无直接中文串'),
    @(('Log\.Add\(\s*"[^"]*' + $cjkRe), 'Log.Add 无直接中文串'),
    @(('\.Show\(\s*"[^"]*' + $cjkRe), 'MessageBox.Show 无直接中文串'),
    @(('\.Filter\s*=\s*"[^"]*' + $cjkRe), '.Filter 赋值无直接中文'),
    @(('Columns\.Add\(\s*"[^"]*' + $cjkRe), 'Columns.Add 无直接中文'),
    @(('throw\s+"[^"]*' + $cjkRe), 'throw 无直接中文串')
)
foreach ($sp in $staticPats) {
    $hits = @([regex]::Matches($srcText, $sp[0]))
    Assert ($hits.Count -eq 0) ("静态: " + $sp[1] + "（命中 $($hits.Count)）")
}
$addScriptCount = @([regex]::Matches($srcText, '\.AddScript\(')).Count
$addStmtCount = @([regex]::Matches($srcText, '\.AddStatement\(')).Count
Assert ($addScriptCount -eq 1) "静态: AddScript 单次（实际 $addScriptCount）"
Assert ($addStmtCount -eq 0) "静态: 无 AddStatement（实际 $addStmtCount）"

# worker 注入函数：主脚本 funcDefs 含 T；harness injectNames 与之一致
foreach ($fn in @('Get-WorkshopFailureReason', 'Get-RetryDelayMs', 'Get-FailureAdvice', 'T')) {
    $pat = 'Get-Command ' + [regex]::Escape($fn) + '\)\.Definition'
    Assert ($srcText -match $pat) "静态: funcDefs 注入 $fn"
}
$hdrText = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'worker-harness-watchdog.ps1'), [System.Text.Encoding]::UTF8)
$m = [regex]::Match($hdrText, '\$injectNames\s*=\s*@\(([^)]*)\)')
$hNames = @()
if ($m.Success) { foreach ($x in [regex]::Matches($m.Groups[1].Value, "'([^']+)'")) { $hNames += $x.Groups[1].Value } }
Assert (($hNames -join ',') -ceq 'Get-WorkshopFailureReason,Get-RetryDelayMs,Get-FailureAdvice,T') ("静态: harness injectNames 为 4 个含 T（实际 " + ($hNames -join ',') + "）")
Assert ($hdrText -match "\`$sync\.En\s*=") '静态: harness sync.En 已设置'
Assert ($hdrText -match "WDL_LANG\s*=\s*'zh'") '静态: harness 锁定 WDL_LANG=zh'
Assert ($srcText -match '\$sync\.En\s*=') '静态: 主脚本设置 $sync.En'

# BOM 红线：PS 5.1 解析含中文 .ps1 必须带 BOM
$mainBytes = [System.IO.File]::ReadAllBytes($MainScript)
Assert ((@($mainBytes[0..2]) -join ',') -ceq '239,187,191') '静态: WorkshopDL-PS.ps1 带 UTF-8 BOM'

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