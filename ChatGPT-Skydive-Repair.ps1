#requires -Version 5.1
[CmdletBinding()]
param([ValidateSet('Menu','Repair','Restore','Detect')][string]$Action = 'Menu')
$ErrorActionPreference = 'Stop'
$script:Self = $PSCommandPath
$script:PolicyPath = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$script:Rules = [ordered]@{
    EnableLUA = @{ Bad = 0; Target = 1; Default = 1; Valid = @(0,1); Label = 'UAC 管理员批准模式' }
    EnableSecureUIAPaths = @{ Bad = 0; Target = 1; Default = 1; Valid = @(0,1); Label = 'UIAccess 安全安装路径限制' }
    ConsentPromptBehaviorAdmin = @{ Bad = 0; Target = 5; Default = 5; Valid = @(0,1,2,3,4,5); Label = '管理员提权提示' }
    PromptOnSecureDesktop = @{ Bad = 0; Target = 1; Default = 1; Valid = @(0,1); Label = '安全桌面提示' }
    EnableUIADesktopToggle = @{ Bad = 1; Target = 0; Default = 0; Valid = @(0,1); Label = 'UIAccess 允许绕开安全桌面提示' }
}
$script:Data = Join-Path $env:LOCALAPPDATA 'ChatGPT-Skydive-Repair'
$script:Backups = Join-Path $script:Data 'Backups'
$script:Logs = Join-Path $script:Data 'Logs'
$null = New-Item -ItemType Directory -Path $script:Backups,$script:Logs -Force
$script:Log = Join-Path $script:Logs ('{0}-{1}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),$PID)
$script:View = if ([Environment]::Is64BitOperatingSystem) { [Microsoft.Win32.RegistryView]::Registry64 } else { [Microsoft.Win32.RegistryView]::Registry32 }
$script:Hive = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,$script:View)
$script:Identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$script:IsAdmin = ([Security.Principal.WindowsPrincipal]::new($script:Identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

function Say([string]$Message,[string]$Level = 'INFO') {
    $line = '[{0}] [{1}] {2}' -f (Get-Date -Format 'HH:mm:ss'),$Level,$Message
    $color = switch ($Level) { 'OK' {'Green'} 'WARN' {'Yellow'} 'ERROR' {'Red'} default {'Gray'} }
    Write-Host $line -ForegroundColor $color
    Add-Content -LiteralPath $script:Log -Value $line -Encoding UTF8
}
function Get-State([string]$Name) {
    $key = $script:Hive.OpenSubKey($script:PolicyPath,$false)
    if ($null -eq $key) { throw '系统策略注册表项不存在，停止修改。' }
    try {
        if ($key.GetValueNames() -notcontains $Name) {
            return [pscustomobject]@{ Name=$Name; Exists=$false; Kind='Missing'; Value=$null }
        }
        return [pscustomobject]@{ Name=$Name; Exists=$true; Kind=$key.GetValueKind($Name).ToString(); Value=$key.GetValue($Name) }
    } finally { $key.Dispose() }
}
function Set-Policy([string]$Name,[int]$Value) {
    if (-not $script:Rules.Contains($Name)) { throw '拒绝修改不在允许列表中的配置。' }
    if ($script:Rules[$Name].Valid -notcontains $Value) { throw '拒绝写入无效策略值。' }
    $key = $script:Hive.OpenSubKey($script:PolicyPath,$true)
    if ($null -eq $key) { throw '无法打开策略注册表项。' }
    try { $key.SetValue($Name,$Value,[Microsoft.Win32.RegistryValueKind]::DWord) }
    finally { $key.Dispose() }
    $check = Get-State $Name
    if ($check.Kind -ne 'DWord' -or $check.Value -ne $Value) { throw "写入后验证失败：$Name" }
}
function Get-MachineId {
    $key = $script:Hive.OpenSubKey('SOFTWARE\Microsoft\Cryptography',$false)
    if ($null -eq $key) { throw '无法读取本机标识。' }
    try {
        $id = [string]$key.GetValue('MachineGuid')
        if ([string]::IsNullOrWhiteSpace($id)) { throw '本机标识为空。' }
        return $id
    } finally { $key.Dispose() }
}
function Write-Backup([object[]]$Changes,[string]$Type) {
    $file = Join-Path $script:Backups ('{0}-{1}-{2}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),$PID,$Type)
    $snapshot = [ordered]@{
        Schema = 1; Type = $Type; Machine = (Get-MachineId); Created = (Get-Date).ToString('o')
        Registry = 'HKLM\' + $script:PolicyPath
        Changes = @($Changes)
    }
    $json = $snapshot | ConvertTo-Json -Depth 5
    $json | Set-Content -LiteralPath $file -Encoding UTF8 -ErrorAction Stop
    $verified = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($verified.Machine -ne $snapshot.Machine -or @($verified.Changes).Count -ne $Changes.Count) {
        throw '备份校验失败，取消修改。'
    }
    for ($i=0; $i -lt $Changes.Count; $i++) {
        $a=$Changes[$i]; $b=$verified.Changes[$i]
        if ($a.Name -ne $b.Name -or $a.Before -ne $b.Before -or $a.After -ne $b.After) { throw '备份数值校验失败。' }
    }
    Say "注册表备份：$file" 'OK'
    return $file
}
function Show-Path([string]$Source,[string]$Name,[string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { Say "$Source | $Name | 未返回安装路径" 'WARN'; return }
    $isC = $Path -match '^C:[\\/]'
    $tag = if ($isC) { 'C 盘' } elseif ($Path -match '^[A-Za-z]:[\\/]') { '非 C 盘' } else { '盘符未确认' }
    $level = if ($isC) {'OK'} else {'WARN'}
    Say "$Source | $Name | $tag | $Path" $level
}
function Show-Install {
    Write-Host "`n=== ChatGPT / OpenAI.Codex 安装位置 ===" -ForegroundColor Cyan
    $found = $false
    $seen = @{}
    $processes = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '^(ChatGPT|Codex|Skydive)([-_.].*)?$' })
    foreach ($p in $processes) {
        try { $location = $p.Path } catch { $location = $null }
        $fingerprint = "$($p.ProcessName)|$location"
        if (-not $seen.ContainsKey($fingerprint)) {
            $seen[$fingerprint] = $true
            Show-Path '运行进程' $p.ProcessName $location
            $found = $true
        }
    }
    if (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue) {
        $packages = @()
        try { $packages += @(Get-AppxPackage | Where-Object { $_.Name -match 'ChatGPT|OpenAI\.Codex' }) }
        catch { Say "当前用户应用包查询失败：$($_.Exception.Message)" 'WARN' }
        if ($script:IsAdmin) {
            try { $packages += @(Get-AppxPackage -AllUsers | Where-Object { $_.Name -match 'ChatGPT|OpenAI\.Codex' }) }
            catch { Say "所有用户应用包查询失败：$($_.Exception.Message)" 'WARN' }
        } else { Say '当前非管理员：仅检查当前账户应用包。' 'WARN' }
        foreach ($pkg in @($packages | Sort-Object PackageFullName -Unique)) {
            Show-Path '应用包目录（不等同于运行中的 EXE）' "$($pkg.Name) $($pkg.Version)" $pkg.InstallLocation
            $found = $true
        }
    }
    $roots = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
    foreach ($app in @(Get-ItemProperty -Path $roots -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'ChatGPT|OpenAI\s*Codex|^Codex$' })) {
        Show-Path '传统安装记录' $app.DisplayName $app.InstallLocation
        $found = $true
    }
    foreach ($path in @((Join-Path $env:LOCALAPPDATA 'OpenAI\Codex'),(Join-Path $env:LOCALAPPDATA 'OpenAI\ChatGPT'))) {
        if (Test-Path -LiteralPath $path -PathType Container) {
            Show-Path '用户组件目录（不是主程序证明）' 'OpenAI' $path
        }
    }
    if (-not $found) { Say '未发现主程序或应用包。请正常启动 ChatGPT 后重新检测，必要时使用管理员权限。' 'WARN' }
    Say 'C 盘并非 UIAccess 的充分条件。工具不搬移程序、不更改 WindowsApps 权限；签名、应用清单、受信任路径及实际 UIAccess 令牌也需满足要求。'
}
function Show-Account {
    $sid = $script:Identity.User.Value
    $state = Get-State 'FilterAdministratorToken'
    $detail = if (-not $state.Exists) {'未设置（默认 0）'} elseif ($state.Kind -eq 'DWord') { [string]$state.Value } else { '类型异常' }
    Say "当前执行账户：$($script:Identity.Name)；管理员权限：$($script:IsAdmin)"
    Say "内置 Administrator 管理员批准模式 FilterAdministratorToken：$detail（仅检查）"
    if ($sid -match '^S-1-5-21-\d+-\d+-\d+-500$') {
        Say '当前执行账户 SID 以 -500 结尾，属于内置管理员账户（本机或域）。建议优先使用普通管理员账户日常登录；本工具不改变该账户策略。' 'WARN'
    }
    try {
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        if ($cs.PartOfDomain) { Say '检测到域加入：系统策略可能由组织管理。' 'WARN' }
        return [bool]$cs.PartOfDomain
    } catch {
        Say '无法确认域加入状态；修复前须确认设备授权。' 'WARN'
        return $null
    }
}
function Show-Policies {
    Write-Host "`n=== Windows UAC / UIAccess 策略 ===" -ForegroundColor Cyan
    $plan = @()
    foreach ($name in $script:Rules.Keys) {
        $rule = $script:Rules[$name]
        $state = Get-State $name
        if (-not $state.Exists) {
            Say "$name | $($rule.Label) | 未显式设置（Microsoft 默认 $($rule.Default)）；不写入。" 'WARN'
        } elseif ($state.Kind -ne 'DWord' -or $rule.Valid -notcontains $state.Value) {
            Say "$name | $($rule.Label) | 类型或值异常；不自动改写，请核实组织策略。" 'WARN'
        } elseif ($state.Value -eq $rule.Bad) {
            Say "$name | $($rule.Label) | $($state.Value) -> $($rule.Target)（可修复）" 'WARN'
            $plan += [pscustomobject]@{Name=$name; Before=[int]$state.Value; After=[int]$rule.Target}
        } else { Say "$name | $($rule.Label) | $($state.Value)（保留）" 'OK' }
    }
    return $plan
}
function Invoke-Detect {
    Say '开始只读检测（不修改注册表）。'
    Show-Install
    $null = Show-Account
    $changes = @(Show-Policies)
    Say "明确可修复项目：$($changes.Count)"
    Say "本次日志：$script:Log"
}
function Confirm-Managed {
    $domain = Show-Account
    if ($null -eq $domain -or $domain) {
        Say '如为单位、学校、域或 MDM 管理设备，请先取得管理员授权；组策略可能覆盖本地设置。' 'WARN'
        return ((Read-Host '确认有权限修改本地策略，请输入 YES；其他键取消') -ceq 'YES')
    }
    return $true
}
function Require-Admin([string]$NextAction) {
    if ($script:IsAdmin) { return $true }
    Say '此操作需要管理员权限，将打开 Windows 权限确认窗口。' 'WARN'
    try {
        $exe = Join-Path $PSHOME 'powershell.exe'
        $arg = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Action {1}' -f $script:Self,$NextAction
        Start-Process -FilePath $exe -Verb RunAs -ArgumentList $arg -Wait -ErrorAction Stop
    } catch { Say "提权未完成：$($_.Exception.Message)" 'WARN' }
    return $false
}
function Invoke-Repair {
    if (-not (Require-Admin 'Repair')) { return }
    Show-Install
    if (-not (Confirm-Managed)) { Say '已取消修改。'; return }
    $plan = @(Show-Policies)
    if ($plan.Count -eq 0) { Say '没有明确需要自动修复的策略。' 'OK'; return }
    $null = Write-Backup -Changes $plan -Type 'Repair'
    $ok = 0; $failed = 0
    foreach ($change in $plan) {
        try {
            $current = Get-State $change.Name
            if ($current.Kind -ne 'DWord' -or $current.Value -ne $change.Before) { throw '配置已变化，跳过以免覆盖其他修改。' }
            Set-Policy $change.Name $change.After
            Say "$($change.Name)：$($change.Before) -> $($change.After)，写入并复查通过。" 'OK'
            $ok++
        } catch { Say "$($change.Name)：$($_.Exception.Message)" 'ERROR'; $failed++ }
    }
    Say "修复完成：成功 $ok 项，失败或跳过 $failed 项。"
    $null = Show-Policies
    if ($ok -gt 0) { Say '建议保存工作后重启电脑，再正常启动 ChatGPT 验证 Skydive。未自动重启。' 'WARN' }
}
function Invoke-Restore {
    if (-not (Require-Admin 'Restore')) { return }
    if (-not (Confirm-Managed)) { Say '已取消恢复。'; return }
    $files = @(Get-ChildItem -LiteralPath $script:Backups -Filter '*-Repair.json' -File | Sort-Object LastWriteTime -Descending)
    if ($files.Count -eq 0) { Say '当前账户没有修复备份。' 'WARN'; return }
    for ($i=0; $i -lt $files.Count; $i++) { Write-Host ('[{0}] {1}' -f ($i+1),$files[$i].Name) }
    $index = 0
    $pick = Read-Host '输入备份编号，0 取消'
    if (-not [int]::TryParse($pick,[ref]$index) -or $index -le 0 -or $index -gt $files.Count) { Say '取消恢复。'; return }
    $backup = Get-Content -LiteralPath $files[$index-1].FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($backup.Schema -ne 1 -or $backup.Type -ne 'Repair' -or $backup.Machine -ne (Get-MachineId) -or $backup.Registry -ne ('HKLM\' + $script:PolicyPath)) { throw '备份格式、类型、注册表位置或本机标识不匹配。' }
    $entries = @($backup.Changes)
    if ($entries.Count -lt 1 -or $entries.Count -gt $script:Rules.Count) { throw '备份记录数量异常。' }
    $used = @{}
    $undo = @()
    foreach ($entry in $entries) {
        $name = [string]$entry.Name
        if (-not $script:Rules.Contains($name) -or $used.ContainsKey($name)) { throw '备份包含未知或重复策略。' }
        $used[$name] = $true
        $rule = $script:Rules[$name]
        if ($entry.Before -isnot [int] -and $entry.Before -isnot [long]) { throw '备份原值类型异常。' }
        if ($entry.After -isnot [int] -and $entry.After -isnot [long]) { throw '备份目标值类型异常。' }
        if ($entry.Before -ne $rule.Bad -or $entry.After -ne $rule.Target) { throw '备份不符合本工具的修复规则。' }
        $current = Get-State $name
        if ($current.Kind -eq 'DWord' -and $current.Value -eq $entry.Before) { Say "$name 已为原值，跳过。"; continue }
        if ($current.Kind -ne 'DWord' -or $current.Value -ne $entry.After) { Say "$name 已发生其他变化，拒绝覆盖。" 'WARN'; continue }
        $undo += [pscustomobject]@{ Name=$name; Before=[int]$entry.After; After=[int]$entry.Before }
        Say "待恢复：$name $($entry.After) -> $($entry.Before)" 'WARN'
    }
    if ($undo.Count -eq 0) { Say '没有可安全回退的项目。'; return }
    Say '警告：恢复旧值可能关闭 UAC、降低 UIAccess 或提权保护，仅用于故障回退。' 'WARN'
    if ((Read-Host '确认了解风险并恢复旧值，请输入 RESTORE（大写），否则取消') -cne 'RESTORE') { Say '取消恢复。'; return }
    $null = Write-Backup -Changes $undo -Type 'BeforeRestore'
    foreach ($item in $undo) {
        try {
            $now = Get-State $item.Name
            if ($now.Kind -ne 'DWord' -or $now.Value -ne $item.Before) { throw '配置已经变化，跳过。' }
            Set-Policy $item.Name $item.After
            Say "已恢复并复查：$($item.Name) = $($item.After)" 'OK'
        } catch { Say "恢复失败：$($item.Name) $($_.Exception.Message)" 'ERROR' }
    }
    Say '恢复流程结束。若改变 UAC 设置，需重启后生效。' 'WARN'
}
function Invoke-Restart {
    Say '重启会中断当前工作，请先保存所有文件。' 'WARN'
    if ((Read-Host '输入 RESTART 确认立即重启，其他键取消') -ceq 'RESTART') {
        Restart-Computer -ErrorAction Stop
    } else { Say '已取消重启。' }
}
function Show-Menu {
    while ($true) {
        Write-Host "`n==========================================" -ForegroundColor Cyan
        Write-Host '   ChatGPT / Skydive 一键检测修复 V1.0' -ForegroundColor Cyan
        Write-Host '==========================================' -ForegroundColor Cyan
        Write-Host '1. 一键检测并修复明确异常（需管理员）' -ForegroundColor Green
        Write-Host '2. 仅检测，不改变系统策略'
        Write-Host '3. 查看安装位置及是否位于 C 盘'
        Write-Host '4. 恢复修复前备份（需确认）'
        Write-Host '5. 打开日志及备份目录'
        Write-Host '6. 手动确认重启'
        Write-Host '0. 退出'
        try {
            switch (Read-Host '请选择') {
                '1' { Invoke-Repair }
                '2' { Invoke-Detect }
                '3' { Show-Install }
                '4' { Invoke-Restore }
                '5' { Invoke-Item -LiteralPath $script:Data }
                '6' { Invoke-Restart }
                '0' { return }
                default { Write-Host '请输入 0 至 6。' -ForegroundColor Yellow }
            }
        } catch { Say $_.Exception.Message 'ERROR' }
    }
}
try {
    Say '工具启动；不联网、不安装组件、不移动程序。'
    switch ($Action) {
        'Menu' { Show-Menu }
        'Repair' { Invoke-Repair }
        'Restore' { Invoke-Restore }
        'Detect' { Invoke-Detect }
    }
} catch { Say $_.Exception.Message 'ERROR' }
finally {
    $script:Hive.Dispose()
    $script:Identity.Dispose()
    if ($Action -ne 'Menu') { $null = Read-Host '按回车退出' }
}
