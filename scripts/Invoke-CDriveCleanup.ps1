[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('Scan', 'Clean', 'AdminClean', 'Full')]
    [string]$Mode = 'Scan',

    [switch]$DeepScan,
    [switch]$IncludeRecycleBin,
    [switch]$DisableHibernation,

    [ValidateRange(1, 90)]
    [int]$RecentDays = 14,

    [ValidateRange(100, 10240)]
    [int]$LargeFileMB = 500
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-CDriveInfo {
    $disk = [System.IO.DriveInfo]::new('C:\')
    $total = [double]$disk.TotalSize
    $free = [double]$disk.AvailableFreeSpace
    [pscustomobject]@{
        TotalGB = [math]::Round($total / 1GB, 2)
        UsedGB  = [math]::Round(($total - $free) / 1GB, 2)
        FreeGB  = [math]::Round($free / 1GB, 2)
        FreePct = [math]::Round(100 * $free / $total, 1)
    }
}

function Get-PathSizeBytes {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return [int64]0
    }

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($item -and -not $item.PSIsContainer) {
        return [int64]$item.Length
    }

    [int64]$sum = 0
    Get-ChildItem -LiteralPath $Path -Force -File -Recurse -ErrorAction SilentlyContinue |
        ForEach-Object { $sum += [int64]$_.Length }
    return $sum
}

function New-CleanupTarget {
    param(
        [string]$Category,
        [string]$Scope,
        [string]$Path,
        [bool]$RemoveRoot = $true
    )

    [pscustomobject]@{
        Category   = $Category
        Scope      = $Scope
        Path       = $Path
        RemoveRoot = $RemoveRoot
    }
}

function Get-BrowserCacheTargets {
    param(
        [string]$BrowserName,
        [string]$UserDataPath
    )

    if (-not (Test-Path -LiteralPath $UserDataPath)) {
        return
    }

    $profiles = Get-ChildItem -LiteralPath $UserDataPath -Force -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' -or $_.Name -eq 'Guest Profile' }

    foreach ($profile in $profiles) {
        foreach ($relativePath in @('Cache', 'Code Cache', 'GPUCache', 'Service Worker\CacheStorage')) {
            New-CleanupTarget "$BrowserName cache" 'User' (Join-Path $profile.FullName $relativePath)
        }
    }
}

function Get-CleanupTargets {
    $local = $env:LOCALAPPDATA
    $roaming = $env:APPDATA
    $user = $env:USERPROFILE
    $targets = @()

    $targets += New-CleanupTarget 'Temporary files' 'User' (Join-Path $local 'Temp') $false
    if ($env:TEMP -and $env:TEMP -ne (Join-Path $local 'Temp')) {
        $targets += New-CleanupTarget 'Temporary files' 'User' $env:TEMP $false
    }
    $targets += New-CleanupTarget 'npm cache' 'User' (Join-Path $local 'npm-cache')
    $targets += New-CleanupTarget 'pnpm cache' 'User' (Join-Path $local 'pnpm-cache')
    $targets += New-CleanupTarget 'pnpm store cache' 'User' (Join-Path $local 'pnpm\store')
    $targets += New-CleanupTarget 'Codex runtime cache' 'User' (Join-Path $user '.cache\codex-runtimes')
    $targets += New-CleanupTarget 'n8n cache' 'User' (Join-Path $user '.cache\n8n')
    $targets += New-CleanupTarget 'Codex temporary files' 'User' (Join-Path $user '.codex\.tmp')
    $targets += New-CleanupTarget 'Codex cache' 'User' (Join-Path $user '.codex\cache')
    $targets += New-CleanupTarget 'OpenCode updater cache' 'User' (Join-Path $local '@opencode-aidesktop-updater')
    $targets += New-CleanupTarget 'Crash dumps' 'User' (Join-Path $local 'CrashDumps')
    $targets += New-CleanupTarget 'Direct3D shader cache' 'User' (Join-Path $local 'D3DSCache')

    $chromeData = Join-Path $local 'Google\Chrome\User Data'
    foreach ($name in @('OptGuideOnDeviceModel', 'OptGuideOnDeviceClassifierModel', 'optimization_guide_model_store', 'extensions_crx_cache', 'component_crx_cache')) {
        $targets += New-CleanupTarget 'Chrome downloadable model/cache' 'User' (Join-Path $chromeData $name)
    }
    $chromeTargets = Get-BrowserCacheTargets 'Chrome' $chromeData
    if ($chromeTargets) {
        $targets += $chromeTargets
    }
    $edgeTargets = Get-BrowserCacheTargets 'Edge' (Join-Path $local 'Microsoft\Edge\User Data')
    if ($edgeTargets) {
        $targets += $edgeTargets
    }

    foreach ($name in @('update', 'CodeCache', 'GrShaderCache', 'ShaderCache', 'GraphiteDawnCache')) {
        $targets += New-CleanupTarget 'Feishu update/cache' 'User' (Join-Path $roaming "LarkShell\$name")
    }
    foreach ($name in @('Cache', 'Code Cache', 'GPUCache', 'DawnWebGPUCache', 'DawnGraphiteCache', 'logs', 'temp')) {
        $targets += New-CleanupTarget 'RoxyBrowser cache' 'User' (Join-Path $roaming "RoxyBrowser\$name")
    }
    foreach ($name in @('Cache', 'Code Cache', 'GPUCache')) {
        $targets += New-CleanupTarget 'Jianying cache' 'User' (Join-Path $local "JianyingPro\User Data\$name")
    }

    $targets += New-CleanupTarget 'Windows temporary files' 'Admin' 'C:\Windows\Temp' $false
    $targets += New-CleanupTarget 'Windows Update downloads' 'Admin' 'C:\Windows\SoftwareDistribution\Download'
    $targets += New-CleanupTarget 'Windows error reports' 'Admin' 'C:\ProgramData\Microsoft\Windows\WER\ReportArchive'
    $targets += New-CleanupTarget 'Windows error queue' 'Admin' 'C:\ProgramData\Microsoft\Windows\WER\ReportQueue'
    $targets += New-CleanupTarget 'Logitech G Hub cache' 'Admin' 'C:\ProgramData\LGHUB\cache'
    $targets += New-CleanupTarget 'PC Manager crash dumps' 'Admin' 'C:\ProgramData\Comms\BasicService\werdump'
    $targets += New-CleanupTarget 'PC Manager driver downloads' 'Admin' 'C:\ProgramData\Comms\PCManager\DriverUpgrade\Update\Downloaded'

    return $targets | Group-Object Path | ForEach-Object { $_.Group[0] }
}

function Get-ProtectedPaths {
    @(
        [pscustomobject]@{ Category = 'Global npm tools'; Path = (Join-Path $env:APPDATA 'npm\node_modules') }
        [pscustomobject]@{ Category = 'Godot export templates'; Path = (Join-Path $env:APPDATA 'Godot\export_templates') }
        [pscustomobject]@{ Category = 'RoxyBrowser program files'; Path = (Join-Path $env:APPDATA 'RoxyBrowser\chrome-bin') }
        [pscustomobject]@{ Category = 'Kingsoft application data'; Path = (Join-Path $env:APPDATA 'kingsoft') }
        [pscustomobject]@{ Category = 'WinGet managed packages'; Path = (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages') }
        [pscustomobject]@{ Category = 'Feishu application'; Path = (Join-Path $env:LOCALAPPDATA 'Feishu') }
        [pscustomobject]@{ Category = 'OpenAI application data'; Path = (Join-Path $env:LOCALAPPDATA 'OpenAI') }
        [pscustomobject]@{ Category = 'Windows app packages'; Path = (Join-Path $env:LOCALAPPDATA 'Packages') }
    )
}

function Show-Scan {
    param([switch]$IncludeDeepScan)

    Write-Host "`nC drive"
    Get-CDriveInfo | Format-Table -AutoSize

    Write-Host "`nKnown reclaimable caches"
    $cacheRows = foreach ($target in Get-CleanupTargets) {
        $bytes = Get-PathSizeBytes $target.Path
        if ($bytes -gt 0) {
            [pscustomobject]@{
                GB       = [math]::Round($bytes / 1GB, 3)
                Scope    = $target.Scope
                Category = $target.Category
                Path     = $target.Path
            }
        }
    }
    $cacheRows | Sort-Object GB -Descending | Format-Table -AutoSize -Wrap

    Write-Host "`nLarge protected application data (report only)"
    $protectedRows = foreach ($item in Get-ProtectedPaths) {
        $bytes = Get-PathSizeBytes $item.Path
        if ($bytes -gt 0) {
            [pscustomobject]@{
                GB       = [math]::Round($bytes / 1GB, 3)
                Category = $item.Category
                Path     = $item.Path
            }
        }
    }
    $protectedRows | Sort-Object GB -Descending | Format-Table -AutoSize -Wrap

    if ($IncludeDeepScan) {
        Write-Host "`nRecent large files (report only)"
        $cutoff = (Get-Date).AddDays(-$RecentDays)
        $minimum = $LargeFileMB * 1MB
        Get-ChildItem -LiteralPath $env:USERPROFILE, 'C:\ProgramData' -Force -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.Length -ge $minimum -and $_.LastWriteTime -ge $cutoff } |
            Sort-Object Length -Descending |
            Select-Object -First 40 @{ Name = 'GB'; Expression = { [math]::Round($_.Length / 1GB, 3) } }, LastWriteTime, FullName |
            Format-Table -AutoSize -Wrap
    }

    Write-Host "`nSystem files"
    Get-Item 'C:\hiberfil.sys', 'C:\pagefile.sys', 'C:\swapfile.sys' -Force -ErrorAction SilentlyContinue |
        Select-Object Name, @{ Name = 'GB'; Expression = { [math]::Round($_.Length / 1GB, 3) } } |
        Format-Table -AutoSize
}

function Clear-Target {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([Parameter(Mandatory = $true)]$Target)

    $before = Get-PathSizeBytes $Target.Path
    if ($before -le 0) {
        return
    }

    if ($PSCmdlet.ShouldProcess($Target.Path, "Remove $($Target.Category)")) {
        if ($Target.RemoveRoot) {
            Remove-Item -LiteralPath $Target.Path -Force -Recurse -ErrorAction SilentlyContinue
        }
        else {
            Get-ChildItem -LiteralPath $Target.Path -Force -ErrorAction SilentlyContinue |
                Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
        }
    }

    $after = Get-PathSizeBytes $Target.Path
    [pscustomobject]@{
        FreedGB     = [math]::Round(($before - $after) / 1GB, 3)
        RemainingGB = [math]::Round($after / 1GB, 3)
        Category    = $Target.Category
        Path        = $Target.Path
    }
}

function Invoke-UserCleanup {
    $before = (Get-CDriveInfo).FreeGB
    $results = foreach ($target in Get-CleanupTargets | Where-Object Scope -eq 'User') {
        Clear-Target $target -WhatIf:$WhatIfPreference
    }

    if ($IncludeRecycleBin) {
        if ($WhatIfPreference) {
            Write-Host 'WhatIf: empty C drive recycle bin'
        }
        else {
            Clear-RecycleBin -DriveLetter C -Force -ErrorAction SilentlyContinue
        }
    }

    $results | Where-Object { $_ } | Sort-Object FreedGB -Descending | Format-Table -AutoSize -Wrap
    $after = (Get-CDriveInfo).FreeGB
    Write-Host ("User cleanup: {0:N2} GB -> {1:N2} GB free (change {2:N2} GB)" -f $before, $after, ($after - $before))
}

function Invoke-ElevatedStage {
    if ($WhatIfPreference) {
        Write-Host 'WhatIf: skipping UAC launch and elevated cleanup.'
        return
    }

    $arguments = @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', ('"{0}"' -f $PSCommandPath),
        '-Mode', 'AdminClean'
    )
    if ($DisableHibernation) {
        $arguments += '-DisableHibernation'
    }

    $gHubWasRunning = [bool](Get-Process -Name lghub, lghub_agent, lghub_system_tray -ErrorAction SilentlyContinue)
    $process = Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList $arguments -Wait -PassThru
    if ($process.ExitCode -ne 0) {
        throw "Elevated cleanup failed with exit code $($process.ExitCode)."
    }

    if ($gHubWasRunning) {
        $tray = 'C:\Program Files\LGHUB\system_tray\lghub_system_tray.exe'
        if ((Test-Path -LiteralPath $tray) -and -not (Get-Process -Name lghub_system_tray -ErrorAction SilentlyContinue)) {
            Start-Process -FilePath $tray -WindowStyle Hidden
        }
    }
}

function Invoke-AdminCleanup {
    if (-not (Test-IsAdministrator)) {
        Invoke-ElevatedStage
        return
    }

    if ($WhatIfPreference) {
        foreach ($target in Get-CleanupTargets | Where-Object Scope -eq 'Admin') {
            Clear-Target $target -WhatIf
        }
        Write-Host 'WhatIf: skip service changes, Delivery Optimization cleanup, DISM, and hibernation changes.'
        return
    }

    $before = (Get-CDriveInfo).FreeGB
    $serviceNames = @('LGHUBUpdaterService', 'wuauserv', 'BITS', 'DoSvc')
    $wasRunning = @{}
    foreach ($name in $serviceNames) {
        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($service) {
            $wasRunning[$name] = ($service.Status -eq 'Running')
        }
    }

    try {
        Stop-Service -Name $serviceNames -Force -ErrorAction SilentlyContinue
        Get-Process -Name lghub, lghub_agent, lghub_system_tray, lghub_updater, logi_crashpad_handler -ErrorAction SilentlyContinue |
            Stop-Process -Force -ErrorAction SilentlyContinue

        $results = foreach ($target in Get-CleanupTargets | Where-Object Scope -eq 'Admin') {
            Clear-Target $target
        }
        $results | Where-Object { $_ } | Sort-Object FreedGB -Descending | Format-Table -AutoSize -Wrap

        if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) {
            Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue
        }

        & DISM.exe /Online /Cleanup-Image /StartComponentCleanup /NoRestart
        if ($LASTEXITCODE -notin @(0, 3010)) {
            Write-Warning "DISM returned exit code $LASTEXITCODE."
        }

        if ($DisableHibernation) {
            & powercfg.exe /hibernate off
        }
    }
    finally {
        foreach ($name in $wasRunning.Keys) {
            if ($wasRunning[$name]) {
                Start-Service -Name $name -ErrorAction SilentlyContinue
            }
        }
    }

    $after = (Get-CDriveInfo).FreeGB
    Write-Host ("Admin cleanup: {0:N2} GB -> {1:N2} GB free (change {2:N2} GB)" -f $before, $after, ($after - $before))
}

Write-Host "C-drive cleanup mode: $Mode"
$start = Get-CDriveInfo

switch ($Mode) {
    'Scan' {
        Show-Scan -IncludeDeepScan:$DeepScan
    }
    'Clean' {
        Invoke-UserCleanup
    }
    'AdminClean' {
        Invoke-AdminCleanup
    }
    'Full' {
        Invoke-UserCleanup
        Invoke-AdminCleanup
    }
}

$finish = Get-CDriveInfo
Write-Host "`nFinal C drive state"
$finish | Format-Table -AutoSize
Write-Host ("Session free-space change: {0:N2} GB" -f ($finish.FreeGB - $start.FreeGB))
