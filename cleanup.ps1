#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Scan', 'Apply')]
    [string]$Mode = 'Scan',

    [ValidateRange(1, 3)]
    [int]$Plan,

    [ValidatePattern('^[a-f0-9]{64}$')]
    [string]$PlanToken
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-Result($Result) {
    ConvertTo-Json -InputObject $Result -Depth 8 -Compress
}

function Test-InFolder([string]$Path, [string]$Folder) {
    $root = $Folder.TrimEnd('\')
    return $Path.Equals($root, [StringComparison]::OrdinalIgnoreCase) -or
        $Path.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Get-Rule([int]$Tier, [string]$Category, [string]$Path, [string]$Pattern, [int]$AgeDays) {
    [pscustomobject]@{
        Tier = $Tier
        Category = $Category
        Path = $Path
        Pattern = $Pattern
        Cutoff = [DateTime]::UtcNow.AddDays(-$AgeDays).ToFileTimeUtc()
    }
}

function Get-BrowserRules([string]$Process, [string]$BrowserData) {
    if (Get-Process -Name $Process -ErrorAction SilentlyContinue) {
        $browserRunning.Add($Process)
        return
    }

    $parent = [WindowsCacheCleanup.CacheFolder]::Open($BrowserData)
    if ($null -eq $parent) { return }
    try {
        foreach ($profile in [IO.Directory]::EnumerateDirectories($BrowserData)) {
            if ([IO.Path]::GetFileName($profile) -notmatch '^(Default|Profile [0-9]+)$') { continue }

            Get-Rule 2 ($Process + '_http_cache') (Join-Path $profile 'Cache\Cache_Data') $httpEntries 1
            Get-Rule 2 ($Process + '_http_cache') (Join-Path $profile 'Cache\Cache_Data\index-dir') '^the-real-index(-tmp)?$' 1
            foreach ($type in @('js', 'wasm')) {
                $codeCache = Join-Path $profile ('Code Cache\' + $type)
                Get-Rule 3 ($Process + '_code_cache') $codeCache $httpEntries 1
                Get-Rule 3 ($Process + '_code_cache') (Join-Path $codeCache 'index-dir') '^the-real-index(-tmp)?$' 1
            }
            Get-Rule 3 ($Process + '_gpu_cache') (Join-Path $profile 'GPUCache') $httpEntries 1
        }
    }
    catch [IO.IOException] { }
    catch [UnauthorizedAccessException] { }
    finally { $parent.Dispose() }
}

function Get-Candidates($Rule) {
    if ($protectedFolders.Where({ Test-InFolder $Rule.Path $_ }).Count -gt 0) { return }

    $folder = [WindowsCacheCleanup.CacheFolder]::Open($Rule.Path)
    if ($null -eq $folder) { return }
    try {
        foreach ($path in [IO.Directory]::EnumerateFiles($Rule.Path)) {
            $name = [IO.Path]::GetFileName($path)
            if ($name -notmatch $Rule.Pattern) { continue }
            $file = $folder.Inspect($name, $Rule.Cutoff, $null)
            if ($null -eq $file) { continue }

            [pscustomobject]@{ Rule = $Rule; Name = $name; File = $file; Path = $path }
        }
    }
    catch [IO.IOException] { }
    catch [UnauthorizedAccessException] { }
    finally { $folder.Dispose() }
}

function Get-Token($Items) {
    $manifest = [Text.StringBuilder]::new()
    foreach ($candidate in ($Items | Sort-Object Path)) {
        [void]$manifest.AppendLine(('{0}|{1}|{2}|{3}' -f $candidate.Rule.Tier,
            $candidate.Rule.Category, $candidate.Path, $candidate.File.Identity))
    }

    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(
            $manifest.ToString()))).Replace('-', '').ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

function Get-SumBytes($Items) {
    [long]$bytes = 0
    foreach ($candidate in $Items) { $bytes += $candidate.File.AllocatedBytes }
    return $bytes
}

try {
    if ($env:OS -ne 'Windows_NT' -or $env:SystemDrive -ne 'C:') {
        Write-Result @{ status = 'unsupported_environment' }
        exit 2
    }
    if ($Mode -eq 'Apply' -and (!$PSBoundParameters.ContainsKey('Plan') -or !$PlanToken)) {
        Write-Result @{ status = 'selection_required' }
        exit 2
    }

    $drive = [IO.DriveInfo]::new('C:\')
    if (!$drive.IsReady -or $drive.DriveType -ne [IO.DriveType]::Fixed -or $drive.DriveFormat -ne 'NTFS') {
        Write-Result @{ status = 'unsupported_drive' }
        exit 2
    }

    $profilePath = [Environment]::GetFolderPath('UserProfile')
    $localData = [Environment]::GetFolderPath('LocalApplicationData')
    if (!$profilePath -or !$localData -or !(Test-InFolder $profilePath 'C:\Users') -or
        $localData -ne (Join-Path $profilePath 'AppData\Local')) {
        Write-Result @{ status = 'unsupported_profile' }
        exit 2
    }

    $protectedFolders = @(
        foreach ($location in @('DesktopDirectory', 'MyDocuments', 'MyPictures', 'MyVideos', 'MyMusic')) {
            [Environment]::GetFolderPath($location, 'DoNotVerify')
        }
        Join-Path $profilePath 'Downloads'
        $shellFolders = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
        foreach ($name in @('{374DE290-123F-4565-9164-39C4925E467B}', '{7D83EE9B-2244-4E70-B1F5-5393042AF1E4}')) {
            $value = $shellFolders.PSObject.Properties[$name]
            if ($null -ne $value -and $value.Value) { [Environment]::ExpandEnvironmentVariables($value.Value) }
        }
        $env:OneDrive
        $env:OneDriveCommercial
        $env:OneDriveConsumer
    ).Where({ $_ -and [IO.Path]::IsPathRooted($_) }).ForEach({ [IO.Path]::GetFullPath($_) })

    Add-Type -Path (Join-Path $PSScriptRoot 'CacheFiles.cs') | Out-Null
    $browserRunning = [Collections.Generic.List[string]]::new()
    $httpEntries = '^(index|data_[0-9]+|f_[0-9a-f]{6,}|[0-9a-f]{16}_[0-9]+|[0-9a-f]{16}_s)$'
    $rules = @(
        Get-Rule 1 'old_root_temp_files' (Join-Path $localData 'Temp') '^.+\.tmp$' 14
        Get-Rule 1 'windows_thumbnails' (Join-Path $localData 'Microsoft\Windows\Explorer') '^thumbcache_[0-9]+\.db$' 1
        Get-BrowserRules 'msedge' (Join-Path $localData 'Microsoft\Edge\User Data')
        Get-BrowserRules 'chrome' (Join-Path $localData 'Google\Chrome\User Data')
    )
    $items = @(foreach ($rule in $rules) { Get-Candidates $rule })
    $before = $drive.TotalFreeSpace
    $capacity = $drive.TotalSize

    if ($Mode -eq 'Scan') {
        $plans = @(
            foreach ($tier in 1..3) {
                if (!($items | Where-Object { $_.Rule.Tier -eq $tier } | Select-Object -First 1)) { continue }
                $selection = @($items | Where-Object { $_.Rule.Tier -le $tier })
                $estimated = Get-SumBytes $selection
                [ordered]@{
                    number = $tier
                    estimatedReleaseBytes = $estimated
                    estimatedFreeAfterBytes = [Math]::Min($capacity, $before + $estimated)
                    categories = @(foreach ($group in ($selection | Group-Object { $_.Rule.Category })) {
                        @{ id = $group.Name; estimatedBytes = (Get-SumBytes $group.Group) }
                    })
                    token = Get-Token $selection
                }
            }
        )

        Write-Result ([ordered]@{
            status = 'scan_complete'
            capacityBytes = $capacity
            freeBytes = $before
            usedBytes = $capacity - $before
            plans = $plans
            runningBrowsersSkipped = @($browserRunning.ToArray())
        })
        exit 0
    }

    $approved = @($items | Where-Object { $_.Rule.Tier -le $Plan })
    if (!($approved | Where-Object { $_.Rule.Tier -eq $Plan } | Select-Object -First 1) -or
        $PlanToken -cne (Get-Token $approved)) {
        Write-Result @{ status = 'plan_changed'; freeBytes = $before }
        exit 3
    }

    $removed = 0
    $skipped = 0
    foreach ($group in ($approved | Group-Object { $_.Rule.Path })) {
        $category = $group.Group[0].Rule.Category
        if ($category -match '^(chrome|msedge)_' -and
            (Get-Process -Name $Matches[1] -ErrorAction SilentlyContinue)) {
            $skipped += $group.Count
            continue
        }

        $folder = [WindowsCacheCleanup.CacheFolder]::Open($group.Name)
        if ($null -eq $folder) {
            $skipped += $group.Count
            continue
        }
        try {
            foreach ($candidate in $group.Group) {
                if ($null -eq $folder.Inspect($candidate.Name, $candidate.Rule.Cutoff, $candidate.File.Identity)) {
                    $skipped++
                }
                else { $removed++ }
            }
        }
        finally { $folder.Dispose() }
    }

    $after = $drive.TotalFreeSpace
    Write-Result ([ordered]@{
        status = 'apply_complete'
        plan = $Plan
        freeBeforeBytes = $before
        freeAfterBytes = $after
        freeSpaceChangeBytes = $after - $before
        removedFiles = $removed
        skippedFiles = $skipped
    })
}
catch {
    Write-Result @{ status = 'local_error'; errorType = $_.Exception.GetType().Name }
    exit 1
}
