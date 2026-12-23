# ============================================================
#  WorkshopDL-PS - Steam 创意工坊 Mod 批量下载器
#  配置文件：%APPDATA%\WorkshopDL-PS\config.json
#  依赖：PowerShell 5.1+、SteamCMD
# ============================================================
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ---------------- 常量 ----------------
$AppVersion = "1.1.0"
$ConfigDir  = Join-Path $env:APPDATA "WorkshopDL-PS"
$ConfigPath = Join-Path $ConfigDir "config.json"
$BatchSize  = 20    # 每次 SteamCMD 调用合并下载的 Mod 数量

# ---------------- 界面语言（i18n）：解析 + 英中词典 + T ----------------
# 纯函数：WDL_LANG 环境变量优先（显式覆盖），否则按系统 UI 语言（zh* → zh，其余 → en）。
function Resolve-UiLang {
    param([string]$EnvLang, [string]$UiCulture)
    $e = "$EnvLang".Trim().ToLower()
    if ($e -eq 'zh' -or $e -eq 'zh-cn' -or $e -eq 'zh-hans') { return 'zh' }
    if ($e -eq 'en' -or $e -eq 'en-us' -or $e -eq 'en-gb') { return 'en' }
    if ("$UiCulture".Trim().ToLower() -like 'zh*') { return 'zh' }
    return 'en'
}
$Lang = Resolve-UiLang $env:WDL_LANG ([System.Globalization.CultureInfo]::CurrentUICulture.Name)

# 英中词典：key = 中文原文（zh 时 T 原样返回 key，保证中文输出与旧版完全一致），value = 英文。
# 仅英文；zh 下不查表。worker runspace 无 $script:EnTable/$Lang，改由 $sync.En 驱动（见 T）。
$script:EnTable = @{
    '    × [{0}] Steam 登录限流（Rate Limit Exceeded）：请停止重试至少 1 小时后再试' = '    × [{0}] Steam login rate limited (Rate Limit Exceeded): stop retrying for at least 1 hour before trying again'
    '    × [{0}] SteamCMD 在隐藏窗口中请求密码/Steam Guard 验证码：请先在命令行执行 +login 缓存凭据，或留空用户名使用匿名' = '    × [{0}] SteamCMD is asking for a password / Steam Guard code in a hidden window: run +login in a console first to cache credentials, or leave the username blank to use anonymous access'
    '    × [{0}] 下载失败（已重试 {1} 次）' = '    × [{0}] download failed (after {1} attempts)'
    '    × [{0}] 下载失败：需登录拥有游戏本体的账号（个别游戏仅限匿名，可尝试留空用户名）' = '    × [{0}] download failed: an account that owns the game is required (some games are anonymous-only; try leaving the username blank)'
    '    × [{0}] 复制到 Mods 目录失败：{1}' = '    × [{0}] failed to copy to Mods folder: {1}'
    '    √ [{0}] 下载成功' = '    √ [{0}] downloaded successfully'
    '    √ [{0}] 已下载到 {1}（未复制）' = '    √ [{0}] downloaded to {1} (not copied)'
    '    √ [{0}] 已复制到 {1}' = '    √ [{0}] copied to {1}'
    '    √ 第 {0} 次尝试成功：{1}' = '    √ Succeeded on attempt {0}: {1}'
    '    ⚠ SteamCMD 看门狗触发（{0}），终止本次尝试' = '    ⚠ SteamCMD watchdog triggered ({0}), aborting this attempt'
    '    ⚠ [{0}] 下载标记成功但目录不存在，检查 {1}' = '    ⚠ [{0}] marked as downloaded but directory is missing; check {1}'
    '    ⚠ [{0}] 源目录为空，未复制任何文件：{1}' = '    ⚠ [{0}] source directory is empty; nothing copied: {1}'
    '    ⚠ [{0}] 输出未捕获，但目录文件数由 {1} 增至 {2}，视为成功' = '    ⚠ [{0}] output not captured, but file count grew from {1} to {2}; treating as success'
    '    ⚠ 看门狗内部异常：{0}（尝试终止 SteamCMD）' = '    ⚠ Watchdog internal error: {0} (attempting to stop SteamCMD)'
    '    原始日志：{0}\console_log.txt / workshop_log.txt' = '    SteamCMD logs: {0}\console_log.txt / workshop_log.txt'
    '    失败项：{0}' = '    failed: {0}'
    '    最后输出：{0}' = '    Last output: {0}'
    '    第 {0} 次尝试后仍有 {1} 个失败：{2}，{3} 秒后重试...' = '    After attempt {0}, {1} still failing: {2}; retrying in {3}s...'
    '  1. 该游戏不支持匿名下载（需要拥有游戏）' = '  1. This game does not support anonymous downloads (an account that owns the game is required)'
    '  2. Mod ID 无效或已被删除' = '  2. The Mod ID is invalid or has been deleted'
    '  3. 网络问题，或 SteamCMD 凭据失效' = '  3. Network problem, or SteamCMD credentials are invalid'
    '  → 已设置为「失败即停」，终止后续任务' = '  → "Stop on failure" is enabled; stopping remaining tasks'
    '  → 跳过失败的 Mod，继续下一批' = '  → Skipping failed mods; continuing with the next batch'
    '  可能原因：' = '  Possible causes:'
    '  如需账号登录，请先在命令行执行：' = '  To sign in with an account, run this in a console first:'
    '(批次 {0}/{1}) 下载 {2} 个 Mod：{3}' = '(Batch {0}/{1}) Downloading {2} mod(s): {3}'
    '(请选择)' = '(select)'
    '===== 全部完成：成功 {0}，失败 {1} =====' = '===== All done: {0} succeeded, {1} failed ====='
    '===== 已取消：成功 {0}，失败 {1} =====' = '===== Canceled: {0} succeeded, {1} failed ====='
    '===== 已终止：成功 {0}，失败 {1} =====' = '===== Stopped: {0} succeeded, {1} failed ====='
    'AppID 和游戏名称不能为空' = 'AppID and game name are required'
    'AppID 必须是纯数字' = 'AppID must contain digits only'
    'AppID 非法（应为纯数字）：{0}' = 'Invalid AppID (must be numeric): {0}'
    'Mods 目录' = 'Mods folder'
    'Mods 目录：' = 'Mods folder:'
    'Steam 拒绝访问：检查 SteamCMD 目录权限或残留缓存。' = 'Steam denied access: check SteamCMD directory permissions or leftover cached credentials.'
    'Steam 用户名（留空匿名）：' = 'Steam user (blank=anon):'
    'Steam 登录限流：停止重试至少 1 小时后再试。' = 'Steam login is rate limited: stop retrying for at least 1 hour before trying again.'
    'SteamCMD 目录：' = 'Steam directory:'
    'SteamCMD 路径：' = 'SteamCMD path:'
    'WorkshopDL-PS v{0} - Steam 创意工坊下载器' = 'WorkshopDL-PS v{0} - Steam Workshop Downloader'
    '[系统] 下载启动失败：{0}' = '[system] Failed to start download: {0}'
    '[系统] 下载线程异常：{0}' = '[system] Download thread error: {0}'
    '[系统] 从 {0} 导入了 {1} 个 Mod ID' = '[system] Imported {1} Mod ID(s) from {0}'
    '[系统] 全局配置已保存' = '[system] Global settings saved'
    '[系统] 后台错误：{0}' = '[system] Background error: {0}'
    '[系统] 已保存 {0} 的配置' = '[system] Saved settings for {0}'
    '[系统] 已请求停止：正在终止当前 SteamCMD 进程并停止后续批次' = '[system] Stop requested: terminating the current SteamCMD process and stopping further batches'
    '[系统] 游戏：{0} | 识别到 {1} 个 Mod ID | 模式：{2}' = '[system] Game: {0} | {1} Mod ID(s) detected | Mode: {2}'
    '[系统] 环境：v{0} | SteamCMD：{1} | 登录：{2} | 安装目录：{3} | 每批：{4}' = '[system] Environment: v{0} | SteamCMD: {1} | Login: {2} | Install dir: {3} | Batch size: {4}'
    '[系统] 配置文件损坏，已备份为 config.json.corrupt 并恢复默认：{0}' = '[system] Config file is corrupt; backed up to config.json.corrupt and restored defaults: {0}'
    '[系统] 首次运行，请先完成全局设置' = '[system] First run: complete global settings first'
    '{0}  ⚠ 未配置 Mods 目录' = '{0}  ⚠ Mods folder not configured'
    '下载中...' = 'Downloading...'
    '下载后自动复制到 Mods 目录' = 'Copy to Mods folder after download'
    '下载超时（网络慢或大文件）：会自动重试并续用已下载缓存；反复超时请检查网络。' = 'Download timed out (slow network or large file): it will retry and reuse cached partial downloads; if it keeps timing out, check your network.'
    '从文件导入' = 'Import from file'
    '从预设选择：' = 'Preset:'
    '保存' = 'Save'
    '保存修改' = 'Save changes'
    '停止' = 'Stop'
    '全局设置' = 'Global settings'
    '全局设置 - WorkshopDL-PS v{0}' = 'Global settings - WorkshopDL-PS v{0}'
    '关闭' = 'Close'
    '删除选中' = 'Delete selected'
    '匿名' = 'anonymous'
    '取消' = 'Cancel'
    '复制不完整：源 {0} 个文件，目标仅 {1} 个' = 'Incomplete copy: source has {0} file(s), destination only {1}'
    '失败即停' = 'Stop on failure'
    '已取消，停止后续批次' = 'Canceled, stopping further batches'
    '开始下载' = 'Start download'
    '打开 Mods 目录' = 'Open Mods folder'
    '文件中没有找到有效的 Mod ID' = 'No valid Mod IDs found in the file'
    '文件是空的，请选择包含 Mod ID 的文件' = 'The file is empty; choose a file containing Mod IDs'
    '文本文件 (*.txt)|*.txt|所有文件 (*.*)|*.*' = 'Text files (*.txt)|*.txt|All files (*.*)|*.*'
    '新的 AppID 已存在' = 'The new AppID already exists'
    '未完成设置，程序将退出。' = 'Setup was not completed; the program will exit.'
    '没有识别到有效的 Mod ID' = 'No valid Mod IDs found'
    '添加为新游戏' = 'Add as new game'
    '清空日志' = 'Clear log'
    '游戏名称' = 'Game name'
    '游戏名称：' = 'Game name:'
    '游戏：' = 'Game:'
    '用户名 {0}' = 'user {0}'
    '目录尚未配置' = 'No folder configured yet'
    '确定删除游戏 ''{0}''？' = 'Delete game ''{0}''?'
    '确认' = 'Confirm'
    '程序 (*.exe)|*.exe' = 'Programs (*.exe)|*.exe'
    '管理游戏' = 'Manage games'
    '粘贴 Mod ID（每行一个 / 逗号 / 空格 / 创意工坊链接都行）：' = 'Paste Mod IDs (one per line, comma/space separated, or Workshop links):'
    '该 AppID 已存在' = 'This AppID already exists'
    '该游戏尚未配置 Mods 目录，请点击「管理游戏」或「配置当前游戏」' = 'This game has no Mods folder configured; use "Manage games" or "Configure current game"'
    '请先在列表中选择要修改的游戏' = 'Select a game in the list first'
    '请先选择游戏' = 'Select a game first'
    '读取文件失败：{0}' = 'Failed to read file: {0}'
    '跳过失败继续' = 'Skip failures'
    '选择包含 Mod ID 列表的文件' = 'Select a file containing Mod IDs'
    '配置当前游戏' = 'Configure game'
    '配置根节点不是对象' = 'Config root is not an object'
    '配置：{0}' = 'Configure: {0}'
    '需要登录拥有该游戏的 Steam 账号（匿名下载不含该游戏内容）；或条目已私有/下架、AppID 不对。' = 'A Steam account that owns this game is required (anonymous downloads do not include this game); or the item is private/removed, or the AppID is wrong.'
}

# 取界面文案：$Lang='en' 时按词典翻译（缺 key 回落原文）；带参数时按 {0} 占位符 Format。
# 主脚本内由 $Lang/$script:EnTable 驱动；worker runspace 内 $Lang/$script:EnTable 不存在，
# 由 $sync.En（en 时为主脚本词典、zh 时为空表）非空决定是否翻译。
function T {
    param([string]$Key, [Parameter(ValueFromRemainingArguments=$true)]$Fmt)
    $s = $Key
    $tbl = $null
    $use = $false
    try {
        $mainTbl = $script:EnTable
        if ($null -ne $mainTbl -and $mainTbl.Count -gt 0) {
            $tbl = $mainTbl
            if ("$Lang" -eq 'en') { $use = $true }
        } elseif ($null -ne $sync -and $null -ne $sync.En -and $sync.En.Count -gt 0) {
            $tbl = $sync.En
            $use = $true
        }
    } catch { }
    if ($use -and $null -ne $tbl -and $tbl.ContainsKey($Key)) { $s = [string]$tbl[$Key] }
    if ($null -ne $Fmt -and @($Fmt).Count -gt 0) {
        try { $s = [string]::Format($s, @($Fmt)) } catch { }
    }
    return $s
}

# ---------------- 游戏预设列表 ----------------

# ---------------- 游戏预设列表 ----------------
$GamePresets = @(
    @{ AppId="294100"; Name="环世界 (RimWorld)";      En="RimWorld";                   CopyToMods=$true  },
    @{ AppId="550";    Name="求生之路2 (L4D2)";       En="Left 4 Dead 2 (L4D2)";       CopyToMods=$false },
    @{ AppId="4000";   Name="Garry's Mod";            En="Garry's Mod";                CopyToMods=$false },
    @{ AppId="255710"; Name="城市天际线";             En="Cities: Skylines";           CopyToMods=$true  },
    @{ AppId="108600"; Name="僵尸毁灭工程";           En="Project Zomboid";            CopyToMods=$true  },
    @{ AppId="322330"; Name="饥荒联机版 (DST)";       En="Don't Starve Together (DST)"; CopyToMods=$true  },
    @{ AppId="107410"; Name="武装突袭3 (Arma 3)";     En="Arma 3";                     CopyToMods=$false },
    @{ AppId="346110"; Name="方舟：生存进化";         En="ARK: Survival Evolved";      CopyToMods=$false },
    @{ AppId="227300"; Name="欧洲卡车模拟2";          En="Euro Truck Simulator 2";     CopyToMods=$false },
    @{ AppId="270880"; Name="美国卡车模拟";           En="American Truck Simulator";   CopyToMods=$false },
    @{ AppId="427520"; Name="异星工厂";               En="Factorio";                   CopyToMods=$false },
    @{ AppId="281990"; Name="群星 (Stellaris)";       En="Stellaris";                  CopyToMods=$true  },
    @{ AppId="1158310"; Name="十字军之王3";           En="Crusader Kings III";         CopyToMods=$true  },
    @{ AppId="394360"; Name="钢铁雄心4";              En="Hearts of Iron IV";          CopyToMods=$true  },
    @{ AppId="244850"; Name="太空工程师";             En="Space Engineers";            CopyToMods=$true  },
    @{ AppId="262060"; Name="暗黑地牢 (Darkest Dungeon)"; En="Darkest Dungeon";        CopyToMods=$true  }
)

# 游戏显示名：en 下优先预设的 En 字段（按 AppId 或原名匹配；自定义/改名游戏回落存储名）。
function Get-GameDisplayName {
    param($Game, [string]$AppId = '')
    if ($null -eq $Game) { return '' }
    $name = "$($Game.Name)"
    $isEn = $false
    try { if ("$Lang" -eq 'en') { $isEn = $true } } catch { }
    if (-not $isEn) { return $name }
    if ($Game.En) { return [string]$Game.En }
    $aid = $AppId
    if (-not $aid -and $Game.AppId) { $aid = "$($Game.AppId)" }
    if ($aid) {
        foreach ($p in $GamePresets) {
            if ("$($p.AppId)" -eq $aid) { return [string]$p.En }
        }
    }
    foreach ($p in $GamePresets) {
        if ("$($p.Name)" -eq $name) { return [string]$p.En }
    }
    return $name
}

# ---------------- 配置工具函数 ----------------
function ConvertTo-HashtableRecursive($obj) {
    if ($null -eq $obj) { return $null }
    if ($obj -is [string] -or $obj -is [int] -or $obj -is [long] `
        -or $obj -is [double] -or $obj -is [bool]) { return $obj }
    if ($obj -is [System.Management.Automation.PSCustomObject]) {
        $ht = @{}
        foreach ($p in $obj.PSObject.Properties) {
            $ht[$p.Name] = ConvertTo-HashtableRecursive $p.Value
        }
        return $ht
    }
    if ($obj -is [System.Collections.IEnumerable]) {
        $arr = @()
        foreach ($item in $obj) { $arr += ConvertTo-HashtableRecursive $item }
        return ,$arr
    }
    return $obj
}

function Get-DefaultConfig {
    $games = @{}
    foreach ($p in $GamePresets) {
        $games[$p.AppId] = @{
            Name       = $p.Name
            ModsDir    = ""
            CopyToMods = $p.CopyToMods
        }
    }
    return @{
        SteamCmd   = ""
        SteamUser  = ""
        InstallDir = ""
        LastGame   = ""
        Games      = $games
    }
}

function Load-Config {
    if (Test-Path -LiteralPath $ConfigPath) {
        try {
            $json = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $cfg  = ConvertTo-HashtableRecursive $json
            if ($null -eq $cfg -or $cfg -isnot [hashtable]) { throw (T '配置根节点不是对象') }
            if ($cfg.Games -isnot [hashtable]) { $cfg.Games = @{} }
            foreach ($k in @('SteamCmd','SteamUser','InstallDir','LastGame')) {
                if ($null -eq $cfg[$k] -or $cfg[$k] -isnot [string]) { $cfg[$k] = '' }
            }
            foreach ($k in @($cfg.Games.Keys)) {
                $g = $cfg.Games[$k]
                if ($g -isnot [hashtable]) { $cfg.Games.Remove($k); continue }
                if ($null -eq $g.Name) { $g.Name = '' }
                if ($g.Name -isnot [string]) { $g.Name = "$($g.Name)" }
                if ($null -eq $g.ModsDir -or $g.ModsDir -isnot [string]) { $g.ModsDir = '' }
                # L10：手改字符串 "false" 不得被 [bool] 当真
                if ($g.CopyToMods -is [string]) { $g.CopyToMods = ($g.CopyToMods -eq 'true') }
                else { $g.CopyToMods = [bool]$g.CopyToMods }
            }
            $cfg.InstallDir = Normalize-InstallDir $cfg.InstallDir
            return $cfg
        } catch {
            # 损坏备份：保留恢复可能，不再静默丢失后被下次 Save 覆盖
            try { Copy-Item -LiteralPath $ConfigPath -Destination "$ConfigPath.corrupt" -Force -ErrorAction Stop } catch { }
            $script:ConfigLoadError = "$($_.Exception.Message)"
            return Get-DefaultConfig
        }
    }
    return Get-DefaultConfig
}

function Save-Config($cfg) {
    if (-not (Test-Path -LiteralPath $ConfigDir)) {
        [void][System.IO.Directory]::CreateDirectory($ConfigDir)
    }
    $cfg | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $ConfigPath -Encoding UTF8
}

function Normalize-InstallDir([string]$dir) {
    # SteamCMD 的 +force_install_dir 需要 Steam 根目录。
    # 若用户粘贴到 steamapps/... 子路径，自动截断回根目录。
    if (-not $dir) { return $dir }
    $d = $dir.Trim().TrimEnd('\', '/')
    if (-not $d) { return '' }
    # 相对路径解析为绝对路径，避免 force_install_dir 按 SteamCMD CWD 解释
    try { $d = [System.IO.Path]::GetFullPath($d) } catch { return $dir.Trim() }
    $d = $d.TrimEnd('\', '/')
    $marker = '\steamapps'
    $idx = $d.IndexOf($marker, [System.StringComparison]::OrdinalIgnoreCase)
    if ($idx -ge 0) {
        $after = $idx + $marker.Length
        # marker 后必须是分隔符或结尾，防止 steamapps_backup 误截断
        if ($after -eq $d.Length -or $d[$after] -eq '\' -or $d[$after] -eq '/') {
            $root = $d.Substring(0, $idx)
            if ($root -match '^[A-Za-z]:$') { return $root + '\' }          # C:\steamapps → C:\
            if ($root -match '^\\\\[^\\]+$') { return $d.Substring(0, $after) } # UNC：steamapps 即共享名，保留 \\srv\steamapps
            return $root
        }
    }
    return $d
}

function Test-GlobalConfigComplete($cfg) {
    return ($cfg.SteamCmd -and (Test-Path -LiteralPath $cfg.SteamCmd -PathType Leaf) -and
            $cfg.InstallDir -and (Test-Path -LiteralPath $cfg.InstallDir -PathType Container))
}

# ---------------- 纯函数：Mod ID 抽取 ----------------
# 从任意文本（裸列表 / 创意工坊 URL / SteamCMD 脚本）抽取 Mod ID，去重保序。
# 固定五步：① filedetails URL 取 id 并剔除整个 URL token；② workshop_download_item
# 收 ModID（AppID 不收）并置空；③ 工坊主页 URL 仅剔除不收；④ 剩余 \d{6,}
# 裸数字收入；⑤ 去重保序。纯函数，无副作用，供 tests/run-tests.ps1 覆盖。
function Extract-ModIds([string]$Text) {
    $ids  = New-Object System.Collections.Generic.List[string]
    $work = $Text

    # ① 创意工坊 filedetails URL：取 id，并剔除整个 URL token（含尾随查询参数），
    #    防止 &searchtext=<数字> 等参数值被第④步误收。token 边界=空白与常见列表分隔符，
    #    逗号/分号相邻的裸 ID 仍保留给第④步。
    $reUrl = [regex]'[^\s,;，；、]*filedetails/[^\s,;，；、]*?[?&]id=(\d+)[^\s,;，；、]*'
    foreach ($m in $reUrl.Matches($work)) { $ids.Add($m.Groups[1].Value) }
    $work = $reUrl.Replace($work, ' ')

    # ② SteamCMD 脚本行：workshop_download_item <AppID> <ModID>
    $reCmd = [regex]'workshop_download_item\s+\d+\s+(\d+)'
    foreach ($m in $reCmd.Matches($work)) { $ids.Add($m.Groups[1].Value) }
    $work = $reCmd.Replace($work, ' ')

    # ③ 工坊主页 URL（app/<AppID>/workshop/）：仅剔除，防止 AppID 误判为 ModID
    $work = [regex]::Replace($work, 'steamcommunity\.com/app/\d+\S*', ' ')

    # ④ 剩余裸数字（6 位起）
    foreach ($m in [regex]::Matches($work, '\d{6,}')) { $ids.Add($m.Value) }

    # ⑤ 去重保序
    $seen = @{}
    $out  = New-Object System.Collections.Generic.List[string]
    foreach ($id in $ids) {
        if (-not $seen.ContainsKey($id)) {
            $seen[$id] = $true
            $out.Add($id)
        }
    }
    return $out.ToArray()
}

# ---------------- 纯函数：下载失败分类 ----------------
# 从 SteamCMD stdout 解析指定 ModID 的失败原因：
# 匹配 "Download item <id> failed (<Reason>)"，无匹配返回 ''。
function Get-WorkshopFailureReason([string]$LogText, [string]$ItemId) {
    if ([string]::IsNullOrEmpty($LogText) -or [string]::IsNullOrEmpty($ItemId)) { return '' }
    $pattern = 'Download item\s+' + [regex]::Escape($ItemId) + '\s+failed\s*\(([^)]+)\)'
    $m = [regex]::Match($LogText, $pattern)
    if ($m.Success) { return $m.Groups[1].Value }
    # Rate Limit 兜底：登录限流通常只出现在登录行 "FAILED (Rate Limit Exceeded)"，不会产生 Download item 行；
    # 本项无 Success 行时按限流分类（调用方只对未成功项调用），避免误判 Unknown 后反复重试
    if ($LogText -match 'Rate Limit Exceeded') {
        $okPattern = 'Success\.\s*Downloaded item\s+' + [regex]::Escape($ItemId) + '(?!\d)'
        if ($LogText -notmatch $okPattern) { return 'Rate Limit Exceeded' }
    }
    return ''
}

# 分类退避：Timeout → 500ms（重试续用缓存，部分下载不丢）；
# Rate Limit / No subscription → -1（不重试）；其余指数退避 3000*2^(Attempt-1)，封顶 12000ms。
function Get-RetryDelayMs([string]$Reason, [int]$Attempt) {
    if ($Reason -match 'Timeout') { return 500 }
    if ($Reason -match 'Rate Limit') { return -1 }
    if ($Reason -match 'No subscription') { return -1 }
    $delay = 3000 * [Math]::Pow(2, $Attempt - 1)
    return [int][Math]::Min($delay, 12000)
}

# 失败原因 → 中文解释与建议（纯函数；未知原因返回 ''）
function Get-FailureAdvice([string]$Reason) {
    if ($Reason -match 'Timeout') { return (T '下载超时（网络慢或大文件）：会自动重试并续用已下载缓存；反复超时请检查网络。') }
    if ($Reason -match 'No subscription' -or $Reason -match 'Failure') { return (T '需要登录拥有该游戏的 Steam 账号（匿名下载不含该游戏内容）；或条目已私有/下架、AppID 不对。') }
    if ($Reason -match 'Rate Limit') { return (T 'Steam 登录限流：停止重试至少 1 小时后再试。') }
    if ($Reason -match 'Access Denied') { return (T 'Steam 拒绝访问：检查 SteamCMD 目录权限或残留缓存。') }
    return ''
}


# ---------------- 全局设置窗口 ----------------
function Show-GlobalSettingsDialog {
    param($CurrentCfg)

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = (T '全局设置 - WorkshopDL-PS v{0}' $AppVersion)
    $dlg.Size = [System.Drawing.Size]::new(560, 220)
    $dlg.StartPosition = "CenterParent"
    $dlg.FormBorderStyle = "FixedDialog"
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.Font = [System.Drawing.Font]::new("Microsoft YaHei UI", 9)

    $fields = @(
        @{ Key="SteamCmd";   Label=(T 'SteamCMD 路径：'); IsFile=$true  },
        @{ Key="SteamUser";  Label=(T 'Steam 用户名（留空匿名）：'); IsFile=$false },
        @{ Key="InstallDir"; Label=(T 'SteamCMD 目录：');  IsFile=$false }
    )

    $boxes = @{}
    $y = 20
    foreach ($f in $fields) {
        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = $f.Label
        $lbl.Location = [System.Drawing.Point]::new(20, ($y + 4))
        $lbl.Size = [System.Drawing.Size]::new(120, 24)
        $dlg.Controls.Add($lbl)

        $txt = New-Object System.Windows.Forms.TextBox
        $txt.Location = [System.Drawing.Point]::new(145, $y)
        $txt.Size = [System.Drawing.Size]::new(290, 24)
        if ($CurrentCfg[$f.Key]) { $txt.Text = "$($CurrentCfg[$f.Key])" }
        $dlg.Controls.Add($txt)
        $boxes[$f.Key] = $txt

        if ($f.Key -ne "SteamUser") {
            $btn = New-Object System.Windows.Forms.Button
            $btn.Text = "..."
            $btn.Location = [System.Drawing.Point]::new(440, $y)
            $btn.Size = [System.Drawing.Size]::new(35, 24)
            $btn.Tag = @{ TextBox=$txt; IsFile=$f.IsFile }
            $btn.Add_Click({
                $tag = $this.Tag
                if ($tag.IsFile) {
                    $fd = New-Object System.Windows.Forms.OpenFileDialog
                    $fd.Filter = (T '程序 (*.exe)|*.exe')
                    if ($fd.ShowDialog() -eq "OK") { $tag.TextBox.Text = $fd.FileName }
                } else {
                    $fd = New-Object System.Windows.Forms.FolderBrowserDialog
                    if ($fd.ShowDialog() -eq "OK") { $tag.TextBox.Text = $fd.SelectedPath }
                }
            })
            $dlg.Controls.Add($btn)
        }
        $y += 40
    }

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = (T '保存')
    $btnOk.Location = [System.Drawing.Point]::new(310, ($y + 10))
    $btnOk.Size = [System.Drawing.Size]::new(80, 30)
    $btnOk.DialogResult = "OK"
    $dlg.Controls.Add($btnOk)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = (T '取消')
    $btnCancel.Location = [System.Drawing.Point]::new(400, ($y + 10))
    $btnCancel.Size = [System.Drawing.Size]::new(80, 30)
    $btnCancel.DialogResult = "Cancel"
    $dlg.Controls.Add($btnCancel)

    $dlg.AcceptButton = $btnOk
    $dlg.CancelButton = $btnCancel

    if ($dlg.ShowDialog() -eq "OK") {
        $result = @{}
        foreach ($k in $boxes.Keys) { $result[$k] = $boxes[$k].Text.Trim() }
        return $result
    }
    return $null
}

# ---------------- 管理游戏窗口 ----------------
function Show-ManageGamesDialog {
    param($Cfg)

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = (T '管理游戏')
    $dlg.Size = [System.Drawing.Size]::new(780, 560)
    $dlg.StartPosition = "CenterParent"
    $dlg.Font = [System.Drawing.Font]::new("Microsoft YaHei UI", 9)

    $lv = New-Object System.Windows.Forms.ListView
    $lv.Location = [System.Drawing.Point]::new(12, 12)
    $lv.Size = [System.Drawing.Size]::new(740, 280)
    $lv.View = "Details"
    $lv.FullRowSelect = $true
    $lv.GridLines = $true
    $lv.MultiSelect = $false
    [void]$lv.Columns.Add((T '游戏名称'), 260)
    [void]$lv.Columns.Add("AppID", 90)
    [void]$lv.Columns.Add((T 'Mods 目录'), 370)
    $dlg.Controls.Add($lv)

    $y = 310

    $lblName = New-Object System.Windows.Forms.Label
    $lblName.Text = (T '游戏名称：')
    $lblName.Location = [System.Drawing.Point]::new(12, ($y + 4))
    $lblName.Size = [System.Drawing.Size]::new(80, 24)
    $dlg.Controls.Add($lblName)

    $txtName = New-Object System.Windows.Forms.TextBox
    $txtName.Location = [System.Drawing.Point]::new(100, $y)
    $txtName.Size = [System.Drawing.Size]::new(650, 24)
    $dlg.Controls.Add($txtName)

    $y += 35

    $lblAppId = New-Object System.Windows.Forms.Label
    $lblAppId.Text = "AppID："
    $lblAppId.Location = [System.Drawing.Point]::new(12, ($y + 4))
    $lblAppId.Size = [System.Drawing.Size]::new(80, 24)
    $dlg.Controls.Add($lblAppId)

    $txtAppId = New-Object System.Windows.Forms.TextBox
    $txtAppId.Location = [System.Drawing.Point]::new(100, $y)
    $txtAppId.Size = [System.Drawing.Size]::new(180, 24)
    $dlg.Controls.Add($txtAppId)

    $lblPreset = New-Object System.Windows.Forms.Label
    $lblPreset.Text = (T '从预设选择：')
    $lblPreset.Location = [System.Drawing.Point]::new(300, ($y + 4))
    $lblPreset.Size = [System.Drawing.Size]::new(100, 24)
    $dlg.Controls.Add($lblPreset)

    $cmbPreset = New-Object System.Windows.Forms.ComboBox
    $cmbPreset.Location = [System.Drawing.Point]::new(400, $y)
    $cmbPreset.Size = [System.Drawing.Size]::new(350, 24)
    $cmbPreset.DropDownStyle = "DropDownList"
    [void]$cmbPreset.Items.Add((T '(请选择)'))
    foreach ($p in $GamePresets) {
        [void]$cmbPreset.Items.Add("$($p.AppId) - $(Get-GameDisplayName $p)")
    }
    $cmbPreset.SelectedIndex = 0
    $dlg.Controls.Add($cmbPreset)

    $y += 35

    $lblModsDir = New-Object System.Windows.Forms.Label
    $lblModsDir.Text = (T 'Mods 目录：')
    $lblModsDir.Location = [System.Drawing.Point]::new(12, ($y + 4))
    $lblModsDir.Size = [System.Drawing.Size]::new(80, 24)
    $dlg.Controls.Add($lblModsDir)

    $txtModsDir = New-Object System.Windows.Forms.TextBox
    $txtModsDir.Location = [System.Drawing.Point]::new(100, $y)
    $txtModsDir.Size = [System.Drawing.Size]::new(540, 24)
    $dlg.Controls.Add($txtModsDir)

    $btnBrowse = New-Object System.Windows.Forms.Button
    $btnBrowse.Text = "..."
    $btnBrowse.Location = [System.Drawing.Point]::new(645, $y)
    $btnBrowse.Size = [System.Drawing.Size]::new(35, 24)
    $btnBrowse.Add_Click({
        $fd = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($fd.ShowDialog() -eq "OK") { $txtModsDir.Text = $fd.SelectedPath }
    })
    $dlg.Controls.Add($btnBrowse)

    $y += 35

    $chkCopy = New-Object System.Windows.Forms.CheckBox
    $chkCopy.Text = (T '下载后自动复制到 Mods 目录')
    $chkCopy.Location = [System.Drawing.Point]::new(100, $y)
    $chkCopy.Size = [System.Drawing.Size]::new(300, 24)
    $chkCopy.Checked = $true
    $dlg.Controls.Add($chkCopy)

    $y += 45

    $refreshList = {
        $lv.Items.Clear()
        foreach ($appId in ($Cfg.Games.Keys | Sort-Object)) {
            $g = $Cfg.Games[$appId]
            $item = New-Object System.Windows.Forms.ListViewItem("$(Get-GameDisplayName $g $appId)")
            [void]$item.SubItems.Add("$appId")
            [void]$item.SubItems.Add("$($g.ModsDir)")
            $item.Tag = $appId
            [void]$lv.Items.Add($item)
        }
    }
    & $refreshList

    $lv.Add_SelectedIndexChanged({
        if ($lv.SelectedItems.Count -eq 0) { return }
        $appId = $lv.SelectedItems[0].Tag
        $g = $Cfg.Games[$appId]
        $txtName.Text    = "$(Get-GameDisplayName $g $appId)"
        $txtAppId.Text   = "$appId"
        $txtModsDir.Text = "$($g.ModsDir)"
        $chkCopy.Checked = [bool]$g.CopyToMods
    })

    $cmbPreset.Add_SelectedIndexChanged({
        if ($cmbPreset.SelectedIndex -le 0) { return }
        $sel = $cmbPreset.SelectedItem.ToString()
        $parts = $sel -split ' - ', 2
        if ($parts.Count -eq 2) {
            $txtAppId.Text = $parts[0]
            $txtName.Text  = $parts[1]
        }
    })

    $btnAdd = New-Object System.Windows.Forms.Button
    $btnAdd.Text = (T '添加为新游戏')
    $btnAdd.Location = [System.Drawing.Point]::new(12, $y)
    $btnAdd.Size = [System.Drawing.Size]::new(130, 32)
    $dlg.Controls.Add($btnAdd)

    $btnAdd.Add_Click({
        $appId = $txtAppId.Text.Trim()
        $name  = $txtName.Text.Trim()
        if (-not $appId -or -not $name) {
            [System.Windows.Forms.MessageBox]::Show((T 'AppID 和游戏名称不能为空'))
            return
        }
        if ($appId -notmatch '^\d+$') {
            [System.Windows.Forms.MessageBox]::Show((T 'AppID 必须是纯数字'))
            return
        }
        if ($Cfg.Games.ContainsKey($appId)) {
            [System.Windows.Forms.MessageBox]::Show((T '该 AppID 已存在'))
            return
        }
        $Cfg.Games[$appId] = @{
            Name       = $name
            ModsDir    = $txtModsDir.Text.Trim()
            CopyToMods = $chkCopy.Checked
        }
        & $refreshList
        Save-Config $Cfg
    })

    $btnUpdate = New-Object System.Windows.Forms.Button
    $btnUpdate.Text = (T '保存修改')
    $btnUpdate.Location = [System.Drawing.Point]::new(152, $y)
    $btnUpdate.Size = [System.Drawing.Size]::new(110, 32)
    $dlg.Controls.Add($btnUpdate)

    $btnUpdate.Add_Click({
        if ($lv.SelectedItems.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show((T '请先在列表中选择要修改的游戏'))
            return
        }
        $oldAppId = $lv.SelectedItems[0].Tag
        $appId = $txtAppId.Text.Trim()
        $name  = $txtName.Text.Trim()
        if (-not $appId -or -not $name) { return }
        if ($appId -notmatch '^\d+$') {
            [System.Windows.Forms.MessageBox]::Show((T 'AppID 必须是纯数字'))
            return
        }

        if ($appId -ne $oldAppId) {
            if ($Cfg.Games.ContainsKey($appId)) {
                [System.Windows.Forms.MessageBox]::Show((T '新的 AppID 已存在'))
                return
            }
            $Cfg.Games.Remove($oldAppId)
        }
        $Cfg.Games[$appId] = @{
            Name       = $name
            ModsDir    = $txtModsDir.Text.Trim()
            CopyToMods = $chkCopy.Checked
        }
        & $refreshList
        Save-Config $Cfg
    })

    $btnDelete = New-Object System.Windows.Forms.Button
    $btnDelete.Text = (T '删除选中')
    $btnDelete.Location = [System.Drawing.Point]::new(272, $y)
    $btnDelete.Size = [System.Drawing.Size]::new(110, 32)
    $dlg.Controls.Add($btnDelete)

    $btnDelete.Add_Click({
        if ($lv.SelectedItems.Count -eq 0) { return }
        $appId = $lv.SelectedItems[0].Tag
        $r = [System.Windows.Forms.MessageBox]::Show((T "确定删除游戏 '{0}'？" (Get-GameDisplayName $Cfg.Games[$appId] $appId)), (T '确认'), "YesNo")
        if ($r -eq "Yes") {
            $Cfg.Games.Remove($appId)
            & $refreshList
            Save-Config $Cfg
        }
    })

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = (T '关闭')
    $btnClose.Location = [System.Drawing.Point]::new(662, $y)
    $btnClose.Size = [System.Drawing.Size]::new(90, 32)
    $btnClose.Add_Click({ $dlg.Close() })
    $dlg.Controls.Add($btnClose)

    [void]$dlg.ShowDialog()
}

# ---------------- dot-source 守卫 ----------------
# 被 dot-source（. .\WorkshopDL-PS.ps1）时在此返回：只暴露函数定义，
# 不加载配置、不构建 UI。供 tests/run-tests.ps1 与 ps2exe 场景使用；
# 正常双击/命令行运行时 InvocationName 不为 '.'，守卫不生效。
if ($MyInvocation.InvocationName -eq '.') { return }

# ---------------- 加载配置 ----------------
$Cfg = Load-Config

# ---------------- 跨线程通信 ----------------
$sync = [hashtable]::Synchronized(@{})
$sync.Log      = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
$sync.Running  = $false
$sync.Cfg      = $Cfg
$sync.AppId    = ""
$sync.FailFast = $true
$sync.Cancel   = $false
$sync.Pids     = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
$sync.StallLimitSec = 600
$sync.CapSec        = 7200
$sync.En       = $(if ($Lang -eq 'en') { $script:EnTable } else { @{} })
if ($script:ConfigLoadError) {
    [void]$sync.Log.Add((T '[系统] 配置文件损坏，已备份为 config.json.corrupt 并恢复默认：{0}' $script:ConfigLoadError))
}

# ---------------- 主窗口 ----------------
$form            = New-Object System.Windows.Forms.Form
$form.Text       = (T 'WorkshopDL-PS v{0} - Steam 创意工坊下载器' $AppVersion)
$form.Size       = [System.Drawing.Size]::new(740, 620)
$form.StartPosition = "CenterScreen"
$form.Font       = [System.Drawing.Font]::new("Microsoft YaHei UI", 9)
$form.MinimumSize = [System.Drawing.Size]::new(600, 520)

# 游戏选择行
$lblGame = New-Object System.Windows.Forms.Label
$lblGame.Text = (T '游戏：')
$lblGame.Location = [System.Drawing.Point]::new(12, 15)
$lblGame.Size = [System.Drawing.Size]::new(50, 24)
$form.Controls.Add($lblGame)

$cmbGame = New-Object System.Windows.Forms.ComboBox
$cmbGame.Location = [System.Drawing.Point]::new(62, 12)
$cmbGame.Size = [System.Drawing.Size]::new(380, 24)
$cmbGame.DropDownStyle = "DropDownList"
$cmbGame.DisplayMember = "Display"
$form.Controls.Add($cmbGame)

$btnManage = New-Object System.Windows.Forms.Button
$btnManage.Text = (T '管理游戏')
$btnManage.Location = [System.Drawing.Point]::new(452, 11)
$btnManage.Size = [System.Drawing.Size]::new(100, 26)
$form.Controls.Add($btnManage)

$btnGlobalSettings = New-Object System.Windows.Forms.Button
$btnGlobalSettings.Text = (T '全局设置')
$btnGlobalSettings.Location = [System.Drawing.Point]::new(560, 11)
$btnGlobalSettings.Size = [System.Drawing.Size]::new(100, 26)
$form.Controls.Add($btnGlobalSettings)

# 输入标签
$lbl = New-Object System.Windows.Forms.Label
$lbl.Text = (T '粘贴 Mod ID（每行一个 / 逗号 / 空格 / 创意工坊链接都行）：')
$lbl.Location = [System.Drawing.Point]::new(12, 48)
$lbl.Size = [System.Drawing.Size]::new(500, 20)
$form.Controls.Add($lbl)

$btnImport = New-Object System.Windows.Forms.Button
$btnImport.Text = (T '从文件导入')
$btnImport.Location = [System.Drawing.Point]::new(600, 45)
$btnImport.Size = [System.Drawing.Size]::new(112, 26)
$form.Controls.Add($btnImport)

# 输入框
$txtInput            = New-Object System.Windows.Forms.TextBox
$txtInput.Multiline  = $true
$txtInput.ScrollBars = "Vertical"
$txtInput.Location   = [System.Drawing.Point]::new(12, 72)
$txtInput.Size       = [System.Drawing.Size]::new(700, 130)
$txtInput.Anchor     = "Top,Left,Right"
$form.Controls.Add($txtInput)

# 按钮栏
$btnGo             = New-Object System.Windows.Forms.Button
$btnGo.Text        = (T '开始下载')
$btnGo.Location    = [System.Drawing.Point]::new(12, 210)
$btnGo.Size        = [System.Drawing.Size]::new(90, 32)
$form.Controls.Add($btnGo)

$btnStop           = New-Object System.Windows.Forms.Button
$btnStop.Text      = (T '停止')
$btnStop.Location  = [System.Drawing.Point]::new(112, 210)
$btnStop.Size      = [System.Drawing.Size]::new(70, 32)
$btnStop.Enabled   = $false
$form.Controls.Add($btnStop)

$btnOpen           = New-Object System.Windows.Forms.Button
$btnOpen.Text      = (T '打开 Mods 目录')
$btnOpen.Location  = [System.Drawing.Point]::new(192, 210)
$btnOpen.Size      = [System.Drawing.Size]::new(110, 32)
$form.Controls.Add($btnOpen)

$btnClear          = New-Object System.Windows.Forms.Button
$btnClear.Text     = (T '清空日志')
$btnClear.Location = [System.Drawing.Point]::new(312, 210)
$btnClear.Size     = [System.Drawing.Size]::new(80, 32)
$form.Controls.Add($btnClear)

$btnConfigCurrent  = New-Object System.Windows.Forms.Button
$btnConfigCurrent.Text = (T '配置当前游戏')
$btnConfigCurrent.Location = [System.Drawing.Point]::new(402, 210)
$btnConfigCurrent.Size = [System.Drawing.Size]::new(110, 32)
$form.Controls.Add($btnConfigCurrent)

# 失败策略：单选
$rbStop = New-Object System.Windows.Forms.RadioButton
$rbStop.Text = (T '失败即停')
$rbStop.Location = [System.Drawing.Point]::new(530, 218)
$rbStop.Size = [System.Drawing.Size]::new(80, 22)
$rbStop.Checked = $true
$form.Controls.Add($rbStop)

$rbSkip = New-Object System.Windows.Forms.RadioButton
$rbSkip.Text = (T '跳过失败继续')
$rbSkip.Location = [System.Drawing.Point]::new(614, 218)
$rbSkip.Size = [System.Drawing.Size]::new(110, 22)
$form.Controls.Add($rbSkip)

# 日志
$txtLog            = New-Object System.Windows.Forms.TextBox
$txtLog.Multiline  = $true
$txtLog.ScrollBars = "Vertical"
$txtLog.ReadOnly   = $true
$txtLog.BackColor  = [System.Drawing.Color]::FromArgb(24, 24, 24)
$txtLog.ForeColor  = [System.Drawing.Color]::LightGreen
$txtLog.Font       = [System.Drawing.Font]::new("Consolas", 9)
$txtLog.Location   = [System.Drawing.Point]::new(12, 250)
$txtLog.Size       = [System.Drawing.Size]::new(700, 320)
$txtLog.Anchor     = "Top,Bottom,Left,Right"
$form.Controls.Add($txtLog)

# ---------------- 填充游戏下拉框 ----------------
function Refresh-GameCombo {
    $cmbGame.Items.Clear()
    $sorted = $Cfg.Games.Keys | Sort-Object { $Cfg.Games[$_].Name }
    foreach ($appId in $sorted) {
        $g = $Cfg.Games[$appId]
        $display = if ($g.ModsDir) { Get-GameDisplayName $g $appId } else { (T '{0}  ⚠ 未配置 Mods 目录' (Get-GameDisplayName $g $appId)) }
        $obj = [pscustomobject]@{ AppId = "$appId"; Display = "$display" }
        [void]$cmbGame.Items.Add($obj)
    }
    if ($cmbGame.Items.Count -gt 0) {
        $idx = 0
        for ($i = 0; $i -lt $cmbGame.Items.Count; $i++) {
            if ($cmbGame.Items[$i].AppId -eq $Cfg.LastGame) { $idx = $i; break }
        }
        $cmbGame.SelectedIndex = $idx
    }
}

Refresh-GameCombo

$cmbGame.Add_SelectedIndexChanged({
    if ($cmbGame.SelectedItem) {
        $Cfg.LastGame = $cmbGame.SelectedItem.AppId
        Save-Config $Cfg
    }
})

# ---------------- 后台下载 ----------------
$script:Runspace = $null
$script:PSHandle = $null
$script:PSInstance = $null

function Start-Download {
    param([string[]]$Ids)

    if ($script:PSHandle -and -not $script:PSHandle.IsCompleted) { return }

    # 清理上一次已完成的 runspace/ps，避免句柄与线程泄漏
    if ($script:PSInstance) {
        try { $script:PSInstance.Dispose() } catch { }
        $script:PSInstance = $null
    }
    if ($script:PSHandle) {
        try { $script:PSHandle.Dispose() } catch { }
        $script:PSHandle = $null
    }
    if ($script:Runspace) {
        try { $script:Runspace.Dispose() } catch { }
        $script:Runspace = $null
    }

    $rs = $null
    $ps = $null
    try {
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = "MTA"
    $rs.ThreadOptions  = "ReuseThread"
    $rs.Open()
    $rs.SessionStateProxy.SetVariable("sync", $sync)

    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    # runspace 与主脚本作用域隔离：分类重试函数定义须对 worker 块可见（单一事实源，定义文本运行时取自主脚本，不复制函数体）。
    # 多语句管道 BeginInvoke 会引擎级死锁（首句跑完、次句永不执行），故合并为单脚本注入；param 必须保持首句
    $funcDefs = "function Get-WorkshopFailureReason {`n$((Get-Command Get-WorkshopFailureReason).Definition)`n}`nfunction Get-RetryDelayMs {`n$((Get-Command Get-RetryDelayMs).Definition)`n}" + "`nfunction Get-FailureAdvice {`n$((Get-Command Get-FailureAdvice).Definition)`n}" + "`nfunction T {`n$((Get-Command T).Definition)`n}"
    $workerText = ({
        param($Ids, $BatchSize)

        function Write-Log([string]$msg) {
            [void]$sync.Log.Add(("[" + (Get-Date -Format 'HH:mm:ss') + "] " + $msg))
        }

        # runspace 与主脚本作用域隔离，此处需重复定义命令行参数转义函数
        function ConvertTo-ArgString([string]$a) {
            if ($null -eq $a -or $a -eq '') { return '""' }
            if ($a -notmatch '[\s"]') { return $a }
            $s = [regex]::Replace($a, '(\\*)"', '$1$1\"')
            $s = [regex]::Replace($s, '(\\+)$', '$1$1')
            return '"' + $s + '"'
        }

        # 看门狗轮询：500ms 轮询替代无限 WaitForExit；返回终止原因（''=自然退出；Cancel/AuthPrompt/Stall/Cap）
        # 取消 / 密码提示 / 长时间停滞 / 超上限 → 返回原因由调用方终止 SteamCMD，消除隐藏窗口等待输入的永久挂起
        function Watch-SteamCmdProcess([System.Diagnostics.Process]$Proc, [string]$ConsoleLogPath, [long]$ConsoleLogStart) {
            $stallLimitSec = 600
            if ($null -ne $sync.StallLimitSec) { $stallLimitSec = [double]$sync.StallLimitSec }
            $capSec = 7200
            if ($null -ne $sync.CapSec) { $capSec = [double]$sync.CapSec }
            $startUtc     = [DateTime]::UtcNow
            $lastProgress = $startUtc
            $lastOutLen   = 0
            $lastFsBytes  = 0
            $lastLogLen   = $ConsoleLogStart
            $pollCount    = 0
            $killReason   = ''
            while (-not $Proc.HasExited) {
                if ($sync.Cancel) { $killReason = 'Cancel'; break }
                $nowUtc = [DateTime]::UtcNow
                if (($nowUtc - $startUtc).TotalSeconds -gt $capSec) { $killReason = 'Cap'; break }
                $outLen = 0
                try { $outLen = (Get-Item -LiteralPath $tempOut -ErrorAction Stop).Length } catch { }
                # 源①：重定向 stdout 尾部（运行中并发读，FileShare.ReadWrite）
                $tail = ''
                $fsOut = $null
                $srOut = $null
                try {
                    $fsOut = [System.IO.File]::Open($tempOut, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                    $srOut = New-Object System.IO.StreamReader($fsOut)
                    $allOut = $srOut.ReadToEnd()
                    if ($allOut) {
                        if ($allOut.Length -gt 4096) { $tail = $allOut.Substring($allOut.Length - 4096) } else { $tail = $allOut }
                    }
                } catch {
                } finally {
                    if ($srOut) { try { $srOut.Dispose() } catch { } }
                    if ($fsOut) { try { $fsOut.Dispose() } catch { } }
                }
                # 源②：<steamcmd 目录>\logs\console_log.txt 本次启动偏移之后的新增尾部（最多 8KB）
                try {
                    if (Test-Path -LiteralPath $ConsoleLogPath) {
                        $logLen = [long](Get-Item -LiteralPath $ConsoleLogPath -ErrorAction Stop).Length
                        if ($logLen -gt $lastLogLen) {
                            $readFrom = [Math]::Max($ConsoleLogStart, $logLen - 8192)
                            $readLen = [int]($logLen - $readFrom)
                            if ($readLen -gt 0) {
                                $fsLog = $null
                                try {
                                    $fsLog = [System.IO.File]::Open($ConsoleLogPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                                    [void]$fsLog.Seek($readFrom, [System.IO.SeekOrigin]::Begin)
                                    $bufLog = New-Object byte[] $readLen
                                    $gotLog = $fsLog.Read($bufLog, 0, $readLen)
                                    if ($gotLog -gt 0) { $tail += "`n" + [System.Text.Encoding]::UTF8.GetString($bufLog, 0, $gotLog) }
                                } finally {
                                    if ($fsLog) { try { $fsLog.Dispose() } catch { } }
                                }
                            }
                            $lastLogLen = $logLen
                        }
                    }
                } catch { }
                if ($tail) {
                    # 匹配前剥 ANSI 转义（否则颜色码会打断提示串）
                    $cleanTail = [regex]::Replace($tail, '\x1b\[[0-9;?]*[A-Za-z]', '')
                    if ($cleanTail -match 'password:|Steam Guard|Two-factor|enter the code|Cached credentials not found') {
                        $killReason = 'AuthPrompt'; break
                    }
                }
                $fsBytes = $lastFsBytes
                if ($outLen -eq $lastOutLen -and ($pollCount % 10) -eq 0) {
                    # 输出停滞时才查磁盘进展（每 5s 一次），避免频繁枚举大目录
                    $fsBytes = 0
                    foreach ($wid in $pending) {
                        $wp = Join-Path $cfg.InstallDir "steamapps\workshop\content\$appId\$wid"
                        if (Test-Path -LiteralPath $wp) {
                            $sum = (Get-ChildItem -LiteralPath $wp -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
                            if ($sum) { $fsBytes += [long]$sum }
                        }
                    }
                    $dl = Join-Path $cfg.InstallDir 'steamapps\downloading'
                    if (Test-Path -LiteralPath $dl) {
                        $sum = (Get-ChildItem -LiteralPath $dl -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
                        if ($sum) { $fsBytes += [long]$sum }
                    }
                }
                if ($outLen -ne $lastOutLen -or $fsBytes -ne $lastFsBytes) {
                    $lastProgress = $nowUtc
                    $lastOutLen = $outLen
                    $lastFsBytes = $fsBytes
                }
                if (($nowUtc - $lastProgress).TotalSeconds -gt $stallLimitSec) { $killReason = 'Stall'; break }
                $pollCount++
                # 500ms 分 5 段睡眠并每 100ms 查取消：停止按钮 ≤0.1s 生效，其余检测保持 500ms 轮询
                for ($sleepStep = 0; $sleepStep -lt 5; $sleepStep++) {
                    Start-Sleep -Milliseconds 100
                    if ($sync.Cancel) { break }
                }
            }
            return $killReason
        }

        # 看门狗树杀：taskkill /f /t（最多等 200ms）→ 未完成则按完整路径 + 启动时间清扫同二进制进程 → 根进程 Kill
        # 本机实测 taskkill 启动+收尾可达 0.4–1.3s，有界等待以满足「停止即时生效」（harness ≤2.5s 门限）
        function Stop-SteamCmdTree([System.Diagnostics.Process]$Proc) {
            if (-not $Proc) { return }
            $tkProc = $null
            try {
                if (-not $Proc.HasExited) {
                    $tkProc = Start-Process -FilePath 'taskkill.exe' -ArgumentList '/f', '/t', '/pid', $Proc.Id -PassThru -WindowStyle Hidden
                }
            } catch { }
            if ($tkProc) { try { [void]$tkProc.WaitForExit(200) } catch { } }
            if (-not $Proc.HasExited) {
                try {
                    $steamExePath = $null
                    try { $steamExePath = (Get-Item -LiteralPath $cfg.SteamCmd -ErrorAction Stop).FullName } catch { }
                    $steamExeName = [System.IO.Path]::GetFileNameWithoutExtension($cfg.SteamCmd)
                    $procStart = $null
                    try { $procStart = $Proc.StartTime } catch { }
                    if ($steamExeName) {
                        foreach ($sp in @([System.Diagnostics.Process]::GetProcessesByName($steamExeName))) {
                            try {
                                if ($sp.Id -ne $Proc.Id -and $steamExePath -and ($sp.MainModule.FileName -ieq $steamExePath)) {
                                    $spStart = $null
                                    try { $spStart = $sp.StartTime } catch { }
                                    # 时间条件：只清扫本次启动及其后创建的进程，避免误杀用户同目录另起的 steamcmd
                                    if ($procStart -and $spStart -and ($spStart -ge $procStart)) { $sp.Kill() }
                                }
                            } catch { }
                            try { $sp.Dispose() } catch { }
                        }
                    }
                } catch { }
                try { if (-not $Proc.HasExited) { $Proc.Kill() } } catch { }
            }
            if ($tkProc) {
                try { if (-not $tkProc.HasExited) { $tkProc.Kill(); [void]$tkProc.WaitForExit(500) } } catch { }
                try { $tkProc.Dispose() } catch { }
            }
        }

        try {
        $cfg       = $sync.Cfg
        $appId     = $sync.AppId
        $failFast  = $sync.FailFast
        $gameCfg   = $cfg.Games[$appId]
        $total     = $Ids.Count
        $okCount   = 0
        $failCount = 0
        $maxRetry  = 3
        $numBatches = [Math]::Ceiling($total / $BatchSize)
        $globalIdx = 0
        $batchNo   = 0
        $cancelled = $false
        $failedIds = New-Object System.Collections.Generic.List[string]

        while ($globalIdx -lt $total) {
            if ($sync.Cancel) {
                Write-Log (T '已取消，停止后续批次')
                $cancelled = $true
                break
            }
            $batchNo++
            $bStart = $globalIdx
            $bEnd   = [Math]::Min($globalIdx + $BatchSize - 1, $total - 1)
            $pending = @($Ids[$bStart..$bEnd])
            $globalIdx = $bEnd + 1

            Write-Log (T '(批次 {0}/{1}) 下载 {2} 个 Mod：{3}' $batchNo $numBatches $pending.Count ($pending -join ', '))

            $output = ""
            $displayOutput = ""
            $noRetryIds = @()

            # ---------- 重试循环 ----------
            for ($attempt = 1; $attempt -le $maxRetry; $attempt++) {
                if ($sync.Cancel) {
                    Write-Log (T '已取消，停止后续批次')
                    $cancelled = $true
                    break
                }
                # 每次 attempt 前重取基线：前几次 attempt 留下的半成品已计入基线，
                # 兜底只认「本次 attempt 新增」，避免把中途失败的半成品误判为成功
                $baseline = @{}
                foreach ($id in $pending) {
                    $bp = Join-Path $cfg.InstallDir "steamapps\workshop\content\$appId\$id"
                    $baseline[$id] = if (Test-Path -LiteralPath $bp) {
                        @(Get-ChildItem -LiteralPath $bp -Recurse -File -ErrorAction SilentlyContinue).Count
                    } else { 0 }
                }
                $tempOut = [System.IO.Path]::GetTempFileName()
                $tempErr = "$tempOut.err"
                $proc = $null
                $authBlocked = $false
                $watchdogTimeout = $false
                $killReason = ''
                try {
                    # 合并本批所有待下载 ID，一次 SteamCMD 调用完成下载
                    $loginUser = if ($cfg.SteamUser) { $cfg.SteamUser } else { "anonymous" }
                    # @NoPromptForPassword：无缓存凭据时立即失败退出而非在隐藏窗口等待密码输入
                    $sargs = @(
                        "+force_install_dir", $cfg.InstallDir,
                        "+@NoPromptForPassword", "1",
                        "+login", $loginUser
                    )
                    foreach ($id in $pending) {
                        $sargs += @("+workshop_download_item", $appId, $id)
                    }
                    $sargs += "+quit"
                    # 按 Windows 规则转义参数，防止含空格/引号的路径被拆分
                    $quotedArgs = @($sargs | ForEach-Object { ConvertTo-ArgString $_ })

                    # 看门狗信号 3 源②：记录启动前 console_log.txt 长度，轮询时只读本次运行新增的尾部
                    # （Windows 上 steamcmd 等待密码/Steam Guard 输入时提示可能直写控制台缓冲区，重定向 stdout 看不到）
                    $steamDir = [System.IO.Path]::GetDirectoryName($cfg.SteamCmd)
                    if ([string]::IsNullOrEmpty($steamDir)) { $steamDir = '.' }
                    $consoleLogPath = Join-Path $steamDir 'logs\console_log.txt'
                    $consoleLogStart = 0
                    try {
                        if (Test-Path -LiteralPath $consoleLogPath) {
                            $consoleLogStart = [long](Get-Item -LiteralPath $consoleLogPath -ErrorAction Stop).Length
                        }
                    } catch { }

                    # 用 Start-Process 调用，给 SteamCMD 一个独立的隐藏 console
                    # 不用 -Wait：先登记 PID 再等待退出，关窗时才能据此杀掉仍在运行的 SteamCMD
                    $proc = Start-Process -FilePath $cfg.SteamCmd `
                        -ArgumentList $quotedArgs `
                        -PassThru `
                        -WindowStyle Hidden `
                        -RedirectStandardOutput $tempOut `
                        -RedirectStandardError $tempErr
                    if ($proc) {
                        [void]$sync.Pids.Add($proc.Id)
                        # 看门狗：轮询与触发后的 kill 路径全部包在 try 内：
                        # 内部异常不得逃逸到 worker 外层 catch（否则子进程成孤儿、finally 还 Remove PID、attempt 还被记 EXCEPTION），
                        # 记录后尽力终止 SteamCMD，后续 output 解析仍按现有路径继续
                        try {
                            $killReason = Watch-SteamCmdProcess $proc $consoleLogPath $consoleLogStart
                            if ($killReason -and $killReason -ne 'Cancel') {
                                Write-Log (T '    ⚠ SteamCMD 看门狗触发（{0}），终止本次尝试' $killReason)
                            }
                            if ($killReason) { Stop-SteamCmdTree $proc }
                        } catch {
                            Write-Log (T '    ⚠ 看门狗内部异常：{0}（尝试终止 SteamCMD）' ($_.Exception.Message))
                            if ($killReason -ne 'AuthPrompt') { $watchdogTimeout = $true }
                            try { Stop-SteamCmdTree $proc } catch { try { if (-not $proc.HasExited) { $proc.Kill() } } catch { } }
                        } finally {
                            # 有界等待退出（PS 5.1 有 WaitForExit(int) 重载）：确保退出并 flush 重定向缓冲；超时兜底 Kill
                            try {
                                if (-not $proc.WaitForExit(5000)) {
                                    try { $proc.Kill() } catch { }
                                    try { [void]$proc.WaitForExit(2000) } catch { }
                                }
                            } catch { try { $proc.Kill() } catch { } }
                        }
                        if ($killReason -eq 'AuthPrompt') { $authBlocked = $true }
                        elseif ($killReason -eq 'Stall' -or $killReason -eq 'Cap') { $watchdogTimeout = $true }
                    }
                    $output = (Get-Content -LiteralPath $tempOut -Raw -ErrorAction SilentlyContinue)
                    if (-not $output) { $output = "" }
                    $errOut = (Get-Content -LiteralPath $tempErr -Raw -ErrorAction SilentlyContinue)
                    if ($errOut) { $output += "`n" + $errOut }
                    $displayOutput = $output
                    if ($watchdogTimeout) {
                        # 看门狗 Kill → 逐项按 Timeout 分类（500ms 快速重试续传），复用现有分类重试
                        # 已在本 attempt 成功的 id 不合成失败行；合成行只进 $output 供分类/重试，不污染「最后输出」
                        foreach ($id in $pending) {
                            if ($output -notmatch ('Success\.\s*Downloaded item\s+' + [regex]::Escape($id) + '\b')) {
                                $output += "`nERROR! Download item $id failed (Timeout)."
                            }
                        }
                    }
                    # 快速登录失败：@NoPromptForPassword 生效时进程自行退出，看门狗可能来不及轮询命中；
                    # 输出里出现同类提示特征时同样按 AuthPrompt 短路，避免无凭据场景浪费 3 次重试
                    if (-not $authBlocked -and $output) {
                        $cleanOut = [regex]::Replace($output, '\x1b\[[0-9;?]*[A-Za-z]', '')
                        if ($cleanOut -match 'password:|Steam Guard|Two-factor|enter the code|Cached credentials not found') {
                            $authBlocked = $true
                        }
                    }
                } catch {
                    $output = "EXCEPTION: $_"
                } finally {
                    Remove-Item -LiteralPath $tempOut, $tempErr -Force -ErrorAction SilentlyContinue
                    # 进程已退出即移出列表，避免 PID 复用导致关窗时误杀无关进程
                    if ($proc) { [void]$sync.Pids.Remove($proc.Id) }
                }

                # 方式一：输出匹配到 Success，提取每个成功的 ID
                $okIds = @()
                foreach ($m in [regex]::Matches($output, 'Success\.\s*Downloaded item\s+(\d+)')) {
                    $okId = $m.Groups[1].Value
                    if ($okIds -notcontains $okId) { $okIds += $okId }
                }

                # 方式二：文件系统兜底——仅在最后一次重试后启用，且要求文件数相比下载前确有增加，
                # 避免把中途失败留下的半成品或历史残留误判为成功；
                # 看门狗（Stall/Cap）或 Cancel 杀掉的 attempt 不启用（目录有新增文件也不得判 done 假成功）
                if ($attempt -eq $maxRetry -and -not $watchdogTimeout -and -not $sync.Cancel) {
                    foreach ($id in $pending) {
                        if ($okIds -contains $id) { continue }
                        $checkPath = Join-Path $cfg.InstallDir "steamapps\workshop\content\$appId\$id"
                        if (Test-Path -LiteralPath $checkPath) {
                            $fileCount = (Get-ChildItem -LiteralPath $checkPath -Recurse -File -ErrorAction SilentlyContinue | Measure-Object).Count
                            $baseCount = if ($baseline.ContainsKey($id)) { $baseline[$id] } else { 0 }
                            if ($fileCount -gt $baseCount) {
                                Write-Log (T '    ⚠ [{0}] 输出未捕获，但目录文件数由 {1} 增至 {2}，视为成功' $id $baseCount $fileCount)
                                $okIds += $id
                            }
                        }
                    }
                }

                # 成功的 ID 立即移出待重试集合，并复制到 Mods 目录
                $newlyOk = @($pending | Where-Object { $okIds -contains $_ })
                if ($newlyOk.Count -gt 0) {
                    if ($attempt -gt 1) { Write-Log (T '    √ 第 {0} 次尝试成功：{1}' $attempt ($newlyOk -join ', ')) }
                    foreach ($id in $newlyOk) {
                        $okCount++
                        Write-Log (T '    √ [{0}] 下载成功' $id)

                        $src = Join-Path $cfg.InstallDir "steamapps\workshop\content\$appId\$id"
                        if (Test-Path -LiteralPath $src) {
                            if ($gameCfg.CopyToMods -and $gameCfg.ModsDir) {
                                $dst = Join-Path $gameCfg.ModsDir $id
                                try {
                                    [void][System.IO.Directory]::CreateDirectory($dst)
                                    # 管道经 PSPath 绑定 = literal 语义，方括号路径安全（探针 B 实证）
                                    # -Force 纳入隐藏文件（旧 '*' 通配不含隐藏文件，语义略增强）
                                    $srcItems = @(Get-ChildItem -LiteralPath $src -Force -ErrorAction Stop)
                                    if ($srcItems.Count -eq 0) {
                                        Write-Log (T '    ⚠ [{0}] 源目录为空，未复制任何文件：{1}' $id $src)
                                    } else {
                                        $srcItems | Copy-Item -Destination $dst -Recurse -Force -ErrorAction Stop
                                        $srcCount = @(Get-ChildItem -LiteralPath $src -Recurse -File -Force -ErrorAction SilentlyContinue).Count
                                        $dstCount = @(Get-ChildItem -LiteralPath $dst -Recurse -File -Force -ErrorAction SilentlyContinue).Count
                                        if ($dstCount -lt $srcCount) { throw (T '复制不完整：源 {0} 个文件，目标仅 {1} 个' $srcCount $dstCount) }
                                        Write-Log (T '    √ [{0}] 已复制到 {1}' $id $gameCfg.ModsDir)
                                    }
                                } catch {
                                    Write-Log (T '    × [{0}] 复制到 Mods 目录失败：{1}' $id ($_.Exception.Message))
                                }
                            } else {
                                Write-Log (T '    √ [{0}] 已下载到 {1}（未复制）' $id $src)
                            }
                        } else {
                            Write-Log (T '    ⚠ [{0}] 下载标记成功但目录不存在，检查 {1}' $id $src)
                        }
                    }
                    $pending = @($pending | Where-Object { $okIds -notcontains $_ })
                }

                if ($pending.Count -eq 0) { break }

                # 取消即时生效：Kill 后直接跳出重试循环，跳过分类退避等待，由循环外「取消归因」结算已取消
                if ($sync.Cancel) { break }

                if ($authBlocked) {
                    foreach ($id in $pending) {
                        $noRetryIds += $id
                        $failCount++
                        $failedIds.Add($id)
                        Write-Log (T '    × [{0}] SteamCMD 在隐藏窗口中请求密码/Steam Guard 验证码：请先在命令行执行 +login 缓存凭据，或留空用户名使用匿名' $id)
                    }
                    $pending = @()
                    break
                }

                if ($attempt -lt $maxRetry) {
                    # 按失败原因分类：No subscription / Rate Limit 移出重试队列，Timeout 快速续传，其余指数退避
                    $retryable = @()
                    $delayMs = 0
                    foreach ($id in $pending) {
                        $reason = Get-WorkshopFailureReason $output $id
                        $delay = Get-RetryDelayMs $reason $attempt
                        if ($delay -lt 0) {
                            $noRetryIds += $id
                            $failCount++
                            $failedIds.Add($id)
                            if ($reason -match 'Rate Limit') {
                                Write-Log (T '    × [{0}] Steam 登录限流（Rate Limit Exceeded）：请停止重试至少 1 小时后再试' $id)
                            } else {
                                Write-Log (T '    × [{0}] 下载失败：需登录拥有游戏本体的账号（个别游戏仅限匿名，可尝试留空用户名）' $id)
                            }
                        } else {
                            $retryable += $id
                            if ($delay -gt $delayMs) { $delayMs = $delay }
                        }
                    }
                    $pending = $retryable
                    if ($pending.Count -eq 0) { break }
                    Write-Log (T '    第 {0} 次尝试后仍有 {1} 个失败：{2}，{3} 秒后重试...' $attempt $pending.Count ($pending -join ', ') ([Math]::Round($delayMs / 1000.0, 1)))
                    # 取消即时生效：退避等待切 100ms 片，取消后立即跳出（非取消路径总等待时长不变）
                    $waitedMs = 0
                    while ($waitedMs -lt $delayMs -and -not $sync.Cancel) {
                        Start-Sleep -Milliseconds 100
                        $waitedMs += 100
                    }
                }
            }
            # ---------- 重试循环结束 ----------

            # 末轮 attempt 运行期间收到的取消：归因为「已取消」而非 failFast「已终止」
            if ($sync.Cancel) { $cancelled = $true }

            if ($cancelled) { break }

            if ($pending.Count -gt 0 -or $noRetryIds.Count -gt 0) {
                foreach ($id in $pending) {
                    $failCount++
                    $failedIds.Add($id)
                    Write-Log (T '    × [{0}] 下载失败（已重试 {1} 次）' $id $maxRetry)
                }

                $tailLines = ($displayOutput -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 5) -join " | "
                if ($tailLines) { Write-Log (T '    最后输出：{0}' $tailLines) }

                if ($batchNo -eq 1) {
                    Write-Log (T '  可能原因：')
                    Write-Log (T '  1. 该游戏不支持匿名下载（需要拥有游戏）')
                    Write-Log (T '  2. Mod ID 无效或已被删除')
                    Write-Log (T '  3. 网络问题，或 SteamCMD 凭据失效')
                    Write-Log (T '  如需账号登录，请先在命令行执行：')
                    Write-Log "    $($cfg.SteamCmd) +login $($cfg.SteamUser)"
                }

                # 按原因给出中文解释/建议（去重保序；无原因则跳过），并给出 SteamCMD 原始日志位置
                $adviceReasons = @()
                foreach ($id in @($pending + $noRetryIds)) {
                    $r = Get-WorkshopFailureReason $output $id
                    if ($r -and ($adviceReasons -notcontains $r)) { $adviceReasons += $r }
                }
                foreach ($r in $adviceReasons) {
                    $adv = Get-FailureAdvice $r
                    if ($adv) { Write-Log ("    → [{0}] {1}" -f $r, $adv) }
                }
                $steamLogDir = [System.IO.Path]::GetDirectoryName($cfg.SteamCmd)
                if ([string]::IsNullOrEmpty($steamLogDir)) { $steamLogDir = '.' }
                $steamLogDir = Join-Path $steamLogDir 'logs'
                Write-Log (T '    原始日志：{0}\console_log.txt / workshop_log.txt' $steamLogDir)

                if ($failFast) {
                    Write-Log (T '  → 已设置为「失败即停」，终止后续任务')
                    if ($failedIds.Count -gt 0) { Write-Log (T '    失败项：{0}' ($failedIds -join ', ')) }
                    Write-Log (T '===== 已终止：成功 {0}，失败 {1} =====' $okCount $failCount)
                    return
                } else {
                    Write-Log (T '  → 跳过失败的 Mod，继续下一批')
                }
            }
        }

        if ($cancelled) {
            Write-Log (T '===== 已取消：成功 {0}，失败 {1} =====' $okCount $failCount)
        } else {
            if ($failedIds.Count -gt 0) { Write-Log (T '    失败项：{0}' ($failedIds -join ', ')) }
            Write-Log (T '===== 全部完成：成功 {0}，失败 {1} =====' $okCount $failCount)
        }
        } catch {
            Write-Log (T '[系统] 下载线程异常：{0}' ($_.Exception.Message))
        } finally {
            $sync.Running = $false
        }
    }).ToString()
    $paramLine = 'param($Ids, $BatchSize)'
    $pos = $workerText.IndexOf($paramLine) + $paramLine.Length
    if ($pos -lt $paramLine.Length) { throw 'worker param line not found' }
    $combined = $workerText.Substring(0, $pos) + "`n" + $funcDefs + "`n" + $workerText.Substring($pos)
    [void]$ps.AddScript($combined)
    [void]$ps.AddArgument($Ids)
    [void]$ps.AddArgument($BatchSize)

    $script:Runspace = $rs
    $script:PSInstance = $ps
    $script:PSHandle = $ps.BeginInvoke()
    } catch {
        # 启动失败：释放已建资源并复位运行态，避免 UI 永卡「下载中...」；错误照常上抛暴露
        if ($ps) { try { $ps.Dispose() } catch { } }
        if ($rs) { try { $rs.Dispose() } catch { } }
        $script:PSInstance = $null
        $script:Runspace   = $null
        $sync.Running = $false
        [void]$sync.Log.Add((T '[系统] 下载启动失败：{0}' $_))
        throw
    }
}

# ---------------- 定时刷新日志 ----------------
$timer          = New-Object System.Windows.Forms.Timer
$timer.Interval = 300
$timer.Add_Tick({
    $items = $sync.Log.ToArray()
    if ($items.Count -gt 0) {
        # 按已取出数量删除，避免 ToArray 与 Clear 之间新写入的日志被误删
        $sync.Log.RemoveRange(0, $items.Count)
        foreach ($line in $items) { $txtLog.AppendText("$line`r`n") }
        # 日志无限增长会拖慢 UI，超过上限时截断头部
        $maxLogChars = 200000
        if ($txtLog.TextLength -gt $maxLogChars) {
            $txtLog.Text = $txtLog.Text.Substring($txtLog.TextLength - $maxLogChars)
        }
        $txtLog.SelectionStart = $txtLog.Text.Length
        $txtLog.ScrollToCaret()
    }
    # 兜底：后台管道错误流表面化（仅在管道完成后读取，避免与 worker 并发写竞态）
    if ($script:PSInstance -and $script:PSHandle -and $script:PSHandle.IsCompleted) {
        try {
            $errCol = $script:PSInstance.Streams.Error
            if ($errCol.Count -gt 0) {
                foreach ($e in @($errCol)) { [void]$sync.Log.Add((T '[系统] 后台错误：{0}' $e)) }
                $errCol.Clear()
            }
        } catch { }
    }
    if ($sync.Running) {
        $btnGo.Enabled = $false
        $btnGo.Text    = (T '下载中...')
        $btnStop.Enabled = $true
    } else {
        $btnGo.Enabled = $true
        $btnGo.Text    = (T '开始下载')
        $btnStop.Enabled = $false
    }
})
$timer.Start()

# ---------------- 按钮事件 ----------------
$btnGo.Add_Click({
    if ($sync.Running) { return }
    if (-not $cmbGame.SelectedItem) {
        [System.Windows.Forms.MessageBox]::Show((T '请先选择游戏'))
        return
    }

    $appId   = $cmbGame.SelectedItem.AppId
    $gameCfg = $Cfg.Games[$appId]

    if ($appId -notmatch '^\d+$') {
        [System.Windows.Forms.MessageBox]::Show((T 'AppID 非法（应为纯数字）：{0}' $appId))
        return
    }

    if ($gameCfg.CopyToMods -and -not $gameCfg.ModsDir) {
        [System.Windows.Forms.MessageBox]::Show((T '该游戏尚未配置 Mods 目录，请点击「管理游戏」或「配置当前游戏」'))
        return
    }

    $ids = @(Extract-ModIds $txtInput.Text)

    if (-not $ids -or $ids.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show((T '没有识别到有效的 Mod ID'))
        return
    }

    $sync.AppId    = $appId
    $sync.FailFast = $rbStop.Checked
    $sync.Cancel   = $false
    $sync.Running  = $true
    $modeText = if ($rbStop.Checked) { (T '失败即停') } else { (T '跳过失败继续') }
    $loginDesc = if ($Cfg.SteamUser) { (T '用户名 {0}' $Cfg.SteamUser) } else { (T '匿名') }
    [void]$sync.Log.Add((T '[系统] 环境：v{0} | SteamCMD：{1} | 登录：{2} | 安装目录：{3} | 每批：{4}' $AppVersion $Cfg.SteamCmd $loginDesc $Cfg.InstallDir $BatchSize))
    [void]$sync.Log.Add((T '[系统] 游戏：{0} | 识别到 {1} 个 Mod ID | 模式：{2}' (Get-GameDisplayName $gameCfg $appId) $ids.Count $modeText))
    Start-Download -Ids $ids
    $btnStop.Enabled = $true
})

$btnStop.Add_Click({
    if (-not $sync.Running) { return }
    $sync.Cancel = $true
    [void]$sync.Log.Add((T '[系统] 已请求停止：正在终止当前 SteamCMD 进程并停止后续批次'))
})

$btnImport.Add_Click({
    $fd = New-Object System.Windows.Forms.OpenFileDialog
    $fd.Filter = (T '文本文件 (*.txt)|*.txt|所有文件 (*.*)|*.*')
    $fd.Title = (T '选择包含 Mod ID 列表的文件')
    if ($fd.ShowDialog() -ne "OK") { return }

    try {
        $content = [System.IO.File]::ReadAllText($fd.FileName, [System.Text.Encoding]::UTF8)

        if ([string]::IsNullOrWhiteSpace($content)) {
            [System.Windows.Forms.MessageBox]::Show((T '文件是空的，请选择包含 Mod ID 的文件'))
            return
        }

        $ids = @(Extract-ModIds $content)

        if (-not $ids -or $ids.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show((T '文件中没有找到有效的 Mod ID'))
            return
        }

        $existing = $txtInput.Text.Trim()
        if ($existing) {
            $txtInput.Text = $existing + "`r`n" + ($ids -join "`r`n")
        } else {
            $txtInput.Text = $ids -join "`r`n"
        }

        $fileName = [System.IO.Path]::GetFileName($fd.FileName)
        [void]$sync.Log.Add((T '[系统] 从 {0} 导入了 {1} 个 Mod ID' $fileName $ids.Count))
    } catch {
        [System.Windows.Forms.MessageBox]::Show((T '读取文件失败：{0}' $_))
    }
})

$btnClear.Add_Click({ $txtLog.Clear() })

$btnOpen.Add_Click({
    if (-not $cmbGame.SelectedItem) { return }
    $appId   = $cmbGame.SelectedItem.AppId
    $gameCfg = $Cfg.Games[$appId]
    if ($gameCfg.ModsDir -and (Test-Path -LiteralPath $gameCfg.ModsDir)) {
        Start-Process explorer.exe $gameCfg.ModsDir
    } elseif ($Cfg.InstallDir -and (Test-Path -LiteralPath $Cfg.InstallDir)) {
        Start-Process explorer.exe $Cfg.InstallDir
    } else {
        [System.Windows.Forms.MessageBox]::Show((T '目录尚未配置'))
    }
})

$btnManage.Add_Click({
    Show-ManageGamesDialog -Cfg $Cfg
    Refresh-GameCombo
    $sync.Cfg = $Cfg
})

$btnGlobalSettings.Add_Click({
    $newCfg = Show-GlobalSettingsDialog -CurrentCfg $Cfg
    if ($newCfg) {
        $Cfg.SteamCmd   = $newCfg.SteamCmd
        $Cfg.SteamUser  = $newCfg.SteamUser
        $Cfg.InstallDir = Normalize-InstallDir $newCfg.InstallDir
        Save-Config $Cfg
        $sync.Cfg = $Cfg
        [void]$sync.Log.Add((T '[系统] 全局配置已保存'))
    }
})

$btnConfigCurrent.Add_Click({
    if (-not $cmbGame.SelectedItem) { return }
    $appId = $cmbGame.SelectedItem.AppId
    $g = $Cfg.Games[$appId]

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = (T '配置：{0}' (Get-GameDisplayName $g $appId))
    $dlg.Size = [System.Drawing.Size]::new(560, 200)
    $dlg.StartPosition = "CenterParent"
    $dlg.FormBorderStyle = "FixedDialog"
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.Font = [System.Drawing.Font]::new("Microsoft YaHei UI", 9)

    $lbl1 = New-Object System.Windows.Forms.Label
    $lbl1.Text = (T 'Mods 目录：')
    $lbl1.Location = [System.Drawing.Point]::new(20, 30)
    $lbl1.Size = [System.Drawing.Size]::new(80, 24)
    $dlg.Controls.Add($lbl1)

    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Location = [System.Drawing.Point]::new(105, 27)
    $txt.Size = [System.Drawing.Size]::new(340, 24)
    $txt.Text = "$($g.ModsDir)"
    $dlg.Controls.Add($txt)

    $btnB = New-Object System.Windows.Forms.Button
    $btnB.Text = "..."
    $btnB.Location = [System.Drawing.Point]::new(450, 26)
    $btnB.Size = [System.Drawing.Size]::new(35, 26)
    $btnB.Add_Click({
        $fd = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($fd.ShowDialog() -eq "OK") { $txt.Text = $fd.SelectedPath }
    })
    $dlg.Controls.Add($btnB)

    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Text = (T '下载后自动复制到 Mods 目录')
    $chk.Location = [System.Drawing.Point]::new(105, 70)
    $chk.Size = [System.Drawing.Size]::new(300, 24)
    $chk.Checked = [bool]$g.CopyToMods
    $dlg.Controls.Add($chk)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = (T '保存')
    $btnOk.Location = [System.Drawing.Point]::new(310, 115)
    $btnOk.Size = [System.Drawing.Size]::new(80, 30)
    $btnOk.DialogResult = "OK"
    $dlg.Controls.Add($btnOk)

    $btnC = New-Object System.Windows.Forms.Button
    $btnC.Text = (T '取消')
    $btnC.Location = [System.Drawing.Point]::new(400, 115)
    $btnC.Size = [System.Drawing.Size]::new(80, 30)
    $btnC.DialogResult = "Cancel"
    $dlg.Controls.Add($btnC)

    $dlg.AcceptButton = $btnOk
    $dlg.CancelButton = $btnC

    if ($dlg.ShowDialog() -eq "OK") {
        $Cfg.Games[$appId].ModsDir    = $txt.Text.Trim()
        $Cfg.Games[$appId].CopyToMods = $chk.Checked
        Save-Config $Cfg
        $sync.Cfg = $Cfg
        Refresh-GameCombo
        [void]$sync.Log.Add((T '[系统] 已保存 {0} 的配置' (Get-GameDisplayName $g $appId)))
    }
})

# ---------------- 启动前检查全局配置 ----------------
if (-not (Test-GlobalConfigComplete $Cfg)) {
    [void]$sync.Log.Add((T '[系统] 首次运行，请先完成全局设置'))
    $newCfg = Show-GlobalSettingsDialog -CurrentCfg $Cfg
    if ($newCfg) {
        $Cfg.SteamCmd   = $newCfg.SteamCmd
        $Cfg.SteamUser  = $newCfg.SteamUser
        $Cfg.InstallDir = Normalize-InstallDir $newCfg.InstallDir
        Save-Config $Cfg
        $sync.Cfg = $Cfg
    } else {
        [System.Windows.Forms.MessageBox]::Show((T '未完成设置，程序将退出。'))
        $timer.Stop()
        return
    }
}

# ---------------- 显示主窗口 ----------------
[void]$form.ShowDialog()

# ---------------- 清理 ----------------
# 关窗优雅退出：先请求取消并终止仍在运行的 SteamCMD 子进程，再释放后台资源
$sync.Cancel = $true
# 以配置 SteamCmd 全路径为准（支持改名副本）；路径不可读时退回进程名匹配保持旧行为
$cfgSteamCmd = $null
try { if ($Cfg.SteamCmd) { $cfgSteamCmd = [System.IO.Path]::GetFullPath($Cfg.SteamCmd) } } catch { }
foreach ($procId in $sync.Pids.ToArray()) {
    try {
        $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
        if ($p -and -not $p.HasExited) {
            $isOurs = $false
            $pPath = $null
            try { $pPath = $p.Path } catch { }
            if ($pPath -and $cfgSteamCmd) {
                $isOurs = [string]::Equals($pPath, $cfgSteamCmd, [System.StringComparison]::OrdinalIgnoreCase)
            } else {
                $isOurs = ($p.ProcessName -like 'steamcmd*')
            }
            if ($isOurs) {
                # -InputObject 经已打开句柄杀进程，封死 HasExited→kill 之间的 PID 复用 TOCTOU
                Stop-Process -InputObject $p -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { }
}
$timer.Stop()
$timer.Dispose()
if ($script:PSHandle) {
    # 给后台循环一个短暂的自行退出窗口（Cancel 已置位、SteamCMD 已被终止）
    try { [void]$script:PSHandle.AsyncWaitHandle.WaitOne(2000) } catch { }
    try { $script:PSHandle.AsyncWaitHandle.Close() } catch { }
    try { $script:PSHandle.Dispose() } catch { }
}
if ($script:PSInstance) {
    try { $script:PSInstance.Stop() } catch { }
    try { $script:PSInstance.Dispose() } catch { }
}
if ($script:Runspace) {
    try { $script:Runspace.Close() } catch { }
    try { $script:Runspace.Dispose() } catch { }
}
