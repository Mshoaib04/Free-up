# free-up-space cleaner. Changes only what it is explicitly told to.
# Usage:
#   clean.ps1 -Ids chrome-cache,nvidia-shader         clear catalog targets
#   clean.ps1 -Ids chrome-cache -DryRun                show what would be cleared, change nothing
#   clean.ps1 -Path "E:\Old\setup-files","E:\x.iso"    delete specific items found by the scan (user-confirmed)
#   clean.ps1 -Relocate ollama-models -To "E:\Relocated\ollama-models" [-KeepContents]
#                                                      move a relocatable cache to another drive (junction)
#   clean.ps1 -Restore ollama-models                   undo a relocation (cache goes back to its normal place, empty)
# Safety:
#   - skips a target while its app is running (never kills apps)
#   - never follows junctions/links while deleting (rd /s /q removes a link, not what it points to)
#   - refuses drive roots, profile/system top folders, anything inside Windows or Program Files (-Path),
#     and installed game folders (uninstall those from the launcher)
#   - admin targets re-run in an elevated PowerShell: Windows shows its own UAC prompt to the user
param(
  [string[]]$Ids = @(),
  [string[]]$Path = @(),
  [switch]$DryRun,
  [string]$Relocate,
  [string]$To,
  [switch]$KeepContents,
  [string]$Restore,
  [switch]$Elevated,
  [string]$LogPath
)

$ErrorActionPreference = 'SilentlyContinue'
. "$PSScriptRoot\catalog.ps1"
. "$PSScriptRoot\common.ps1"

# drive free space at start: the end report shows what each drive really gained (sparse/preallocated
# files and files in use make per-item size estimates differ from real disk space)
$freeAtStart = @{}
foreach ($d in (Get-FixedDrives)) { $freeAtStart[$d] = (Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$d'").FreeSpace }

function Write-Out([string]$s) { if ($LogPath) { $s | Out-File -FilePath $LogPath -Append -Encoding utf8 } else { $s } }

$profileTops = @('Documents', 'Desktop', 'Pictures', 'Videos', 'Music', 'Downloads', 'OneDrive', 'AppData', 'Favorites', 'Contacts', 'Saved Games') | ForEach-Object { Join-Path $env:USERPROFILE $_ }
$protected = @($env:USERPROFILE, $env:LOCALAPPDATA, $env:APPDATA, $env:windir, $env:ProgramData, $env:ProgramFiles, ${env:ProgramFiles(x86)},
  (Join-Path $env:USERPROFILE 'AppData\LocalLow'), "$env:SystemDrive\Users", $env:TEMP) + $profileTops |
  Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\').ToLower() }

function Assert-Deletable([string]$p) {
  $n = $p.TrimEnd('\').ToLower()
  if ($n.Length -lt 4 -or $n -match '^[a-z]:$' -or $protected -contains $n) { throw "Refusing to delete protected path: $p" }
}

function Remove-Entry([System.IO.FileSystemInfo]$e) {
  if ($DryRun) { return }
  if ($e.PSIsContainer) {
    if (Test-Reparse $e) { cmd /c rmdir "`"$($e.FullName)`"" 2>$null }   # unlink only, target untouched
    else { cmd /c rd /s /q "`"$($e.FullName)`"" 2>$null }
  } else { Remove-Item -LiteralPath $e.FullName -Force }
}

function Clear-Target($t) {
  foreach ($p in @(Resolve-TargetPaths $t)) {
    switch ($t.Kind) {
      'contents' { Get-ChildItem -LiteralPath $p -Force | Where-Object { $t.Exclude -notcontains $_.Name } | ForEach-Object { Assert-Deletable $_.FullName; Remove-Entry $_ } }
      'dir'      { Assert-Deletable $p; $i = Get-Item -LiteralPath $p -Force; if ($i) { Remove-Entry $i } }
      'files'    { Assert-Deletable $p; $i = Get-Item -LiteralPath $p -Force; if ($i -and -not $i.PSIsContainer) { Remove-Entry $i } }
    }
  }
}

function Invoke-Special($t) {
  if ($DryRun) { return }
  switch ($t.Id) {
    'recycle-bin'     { Clear-RecycleBin -Force }
    'wu-download'     { Stop-Service wuauserv, bits -Force; Get-ChildItem -LiteralPath $t.Paths[0] -Force | ForEach-Object { Remove-Entry $_ }; Start-Service wuauserv, bits }
    'delivery-opt'    { if (Get-Command Delete-DeliveryOptimizationCache) { Delete-DeliveryOptimizationCache -Force } }
    'hibernation'     { powercfg -h off | Out-Null }
    'component-store' { Dism.exe /Online /Cleanup-Image /StartComponentCleanup | Out-Null }
    'windows-old'     {
      $w = $t.Paths[0]
      if (Test-Path -LiteralPath $w) {
        takeown /F "$w" /R /A /D Y | Out-Null
        icacls "$w" /grant '*S-1-5-32-544:F' /T /C /Q | Out-Null
        cmd /c rd /s /q "`"$w`"" 2>$null
      }
    }
  }
}

function Test-NeedsAdmin($t) { $t.Safety -eq 'admin' -or $t.Id -eq 'hibernation' }

# =============== relocate a cache to another drive ===============
if ($Relocate) {
  $t = Get-Catalog | Where-Object Id -eq $Relocate | Select-Object -First 1
  if (-not $t) { "Unknown id '$Relocate'"; exit 1 }
  if (-not $t.Relocatable) { "$($t.Name) is not marked relocatable (moving it could break the app)."; exit 1 }
  $link = $t.Paths[0]
  $running = Get-RunningProcs $t
  if ($running.Count) { "Close $($running -join ', ') first (also from the system tray), then run again."; exit 1 }
  $li = Get-Item -LiteralPath $link -Force
  if (Test-Reparse $li) { "Already relocated: $link -> $($li.Target)"; exit 0 }
  if (-not $To) { "Give a destination with -To, e.g. -To `"E:\Relocated\$Relocate`" (a different drive)."; exit 1 }
  $To = [IO.Path]::GetFullPath($To)
  if ($To.Substring(0, 2).ToUpper() -eq $link.Substring(0, 2).ToUpper()) { "Destination must be on a different drive than $link."; exit 1 }
  if (-not (Test-Path -LiteralPath (Split-Path -Qualifier $To))) { "Drive of $To not found."; exit 1 }
  $current = if ($li) { Get-PathSize $link } else { 0 }
  if ($DryRun) { "Would {0} {1} GB currently in {2}, then link {2} -> {3}" -f ($(if ($KeepContents) { 'move' } else { 'delete' })), (Format-GB $current), $link, $To; exit 0 }
  New-Item -ItemType Directory -Force -Path $To | Out-Null
  if ($li) {
    if ($KeepContents) { robocopy "$link" "$To" /E /MOVE /XJ /R:1 /W:1 /NFL /NDL /NJH /NJS | Out-Null }
    cmd /c rd /s /q "`"$link`"" 2>$null
    if (Test-Path -LiteralPath $link) { "Could not remove $link (a file is in use). Close the app and retry."; exit 1 }
  } else { New-Item -ItemType Directory -Force -Path (Split-Path $link) | Out-Null }
  cmd /c mklink /J "`"$link`"" "`"$To`"" | Out-Null
  $chk = Get-Item -LiteralPath $link -Force
  if (-not (Test-Reparse $chk)) { "FAILED to create the link."; exit 1 }
  $list = @(Get-Relocations | Where-Object { $_.Id -ne $Relocate }) + [pscustomobject]@{ Id = $Relocate; Link = $link; Target = $To; When = (Get-Date).ToString('s') }
  Save-Relocations $list
  "Relocated $($t.Name): $link -> $To ({0} GB {1})" -f (Format-GB $current), ($(if ($KeepContents) { 'moved' } else { 'cleared' }))
  "Freed on $($link.Substring(0,2)): $(Format-GB $current) GB"
  if (-not $Ids -and -not $Path) { exit 0 }
}

# =============== undo a relocation ===============
if ($Restore) {
  $t = Get-Catalog | Where-Object Id -eq $Restore | Select-Object -First 1
  $rec = Get-Relocations | Where-Object Id -eq $Restore | Select-Object -First 1
  $link = if ($rec) { $rec.Link } elseif ($t) { $t.Paths[0] } else { $null }
  if (-not $link) { "Unknown id '$Restore'"; exit 1 }
  if ($t) { $running = Get-RunningProcs $t; if ($running.Count) { "Close $($running -join ', ') first."; exit 1 } }
  $li = Get-Item -LiteralPath $link -Force
  if (-not (Test-Reparse $li)) { "$link is not relocated."; exit 0 }
  $target = [string]$li.Target
  if ($DryRun) { "Would unlink $link (data stays in $target) and recreate an empty folder."; exit 0 }
  cmd /c rmdir "`"$link`"" 2>$null
  New-Item -ItemType Directory -Force -Path $link | Out-Null
  Save-Relocations @(Get-Relocations | Where-Object { $_.Id -ne $Restore })
  "Restored $link as a normal folder. The old cache is still in $target - delete that folder if you don't need it."
  if (-not $Ids -and -not $Path) { exit 0 }
}

# =============== delete specific paths (from scan discovery, user-confirmed) ===============
$results = @()
# "powershell -File" passes a,b,c as ONE string: split on commas unless the whole string is a real path
$Path = @($Path | ForEach-Object { if (Test-Path -LiteralPath $_) { $_ } else { $_ -split ',' } } | ForEach-Object { $_.Trim().Trim('"') } | Where-Object { $_ })
if ($Path.Count) {
  $noGo = @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}) | ForEach-Object { $_.TrimEnd('\').ToLower() + '\' }
  $gameDirs = @(Get-InstalledGames | ForEach-Object { $_.Path } | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\').ToLower() })
  $steamApps = @(Get-SteamLibraries | ForEach-Object { "$_\steamapps".ToLower() })
  foreach ($p in $Path) {
    $full = [IO.Path]::GetFullPath($p); $n = $full.TrimEnd('\').ToLower()
    $item = Get-Item -LiteralPath $full -Force
    if (-not $item) { Write-Out "[skip] not found: $full"; continue }
    try { Assert-Deletable $full } catch { Write-Out "[skip] $_"; continue }
    if ($noGo | Where-Object { $n.StartsWith($_) }) { Write-Out "[skip] $full is inside Windows/Program Files: uninstall the program instead"; continue }
    if (($gameDirs | Where-Object { $n -eq $_ -or $n.StartsWith($_ + '\') }) -or ($steamApps | Where-Object { $n -eq $_ -or $n.StartsWith($_ + '\') })) {
      Write-Out "[skip] $full belongs to an installed game: uninstall it from its launcher"; continue }
    $before = Get-PathSize $full
    Remove-Entry $item
    $freed = if ($DryRun) { $before } elseif (Test-Path -LiteralPath $full) { [math]::Max(0, $before - (Get-PathSize $full)) } else { $before }
    $results += [pscustomobject]@{ Id = $full; Freed = $freed }
    Write-Out ("[{0}] {1}: {2} GB{3}" -f ($(if ($DryRun) { 'dry-run' } else { 'done' })), $full, (Format-GB $freed), ($(if (-not $DryRun -and (Test-Path -LiteralPath $full)) { ' (partly: some files in use)' } else { '' })))
  }
}

# =============== clear catalog targets ===============
$Ids = @($Ids | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$catalog = Get-Catalog
$isAdmin = Test-IsAdmin
$deferred = @()

foreach ($id in $Ids) {
  $t = $catalog | Where-Object Id -eq $id | Select-Object -First 1
  if (-not $t) { Write-Out "[skip] unknown id '$id'"; continue }
  if ((Test-NeedsAdmin $t) -and -not $isAdmin) { $deferred += $id; continue }
  $running = Get-RunningProcs $t
  if ($running.Count) { Write-Out ("[skip] {0}: close {1} first" -f $t.Name, ($running -join ', ')); continue }
  $before = Get-TargetSize $t
  try { if ($t.Kind -eq 'special') { Invoke-Special $t } else { Clear-Target $t } }
  catch { Write-Out "[error] $($t.Name): $_"; continue }
  $after = if ($DryRun) { $before } else { Get-TargetSize $t }
  $freed = if ($DryRun -or $before -lt 0) { $before } else { [math]::Max(0, $before - $after) }
  $results += [pscustomobject]@{ Id = $id; Freed = [math]::Max(0, $freed) }
  $where = ''
  $fi = if ($t.Paths.Count) { Get-Item -LiteralPath $t.Paths[0] -Force } else { $null }
  if (Test-Reparse $fi) { $where = " (on $(([string]$fi.Target).Substring(0,2)))" }
  Write-Out ("[{0}] {1}{2}: {3} GB{4}" -f ($(if ($DryRun) { 'dry-run' } else { 'done' })), $t.Name, $where, (Format-GB $freed),
    ($(if (-not $DryRun -and $after -gt 50MB) { " ($(Format-GB $after) GB left - files in use)" } else { '' })))
}

if ($deferred.Count) {
  if ($Elevated) { Write-Out "[error] still not admin for: $($deferred -join ',')" }
  else {
    $log = Join-Path $script:FusState 'admin-clean.log'
    New-Item -ItemType Directory -Force -Path $script:FusState | Out-Null
    Remove-Item -LiteralPath $log -Force
    "Asking Windows for administrator rights for: $($deferred -join ', ') (click Yes in the prompt)"
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Ids', ($deferred -join ','), '-Elevated', '-LogPath', "`"$log`"")
    if ($DryRun) { $a += '-DryRun' }
    try { Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList $a -ErrorAction Stop; Get-Content -LiteralPath $log }
    catch { "[skip] administrator prompt was declined: $($deferred -join ', ')" }
  }
}

if (-not $Elevated -and ($Ids.Count -or $Path.Count)) {
  ""
  "{0} {1} GB (admin items are listed above separately)" -f ($(if ($DryRun) { 'Would free' } else { 'Freed' })), (Format-GB (($results | Measure-Object Freed -Sum).Sum))
  Get-FixedDrives | ForEach-Object {
    $ld = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$_'"
    $gain = if ($freeAtStart.ContainsKey($_)) { $ld.FreeSpace - $freeAtStart[$_] } else { 0 }
    "{0} {1:N1} GB free{2}" -f $_, ($ld.FreeSpace / 1GB), ($(if ([math]::Abs($gain) -ge 50MB) { " ({0}{1:N1} GB actually freed on this drive)" -f ($(if ($gain -ge 0) { '+' } else { '' })), ($gain / 1GB) } else { '' }))
  }
}
