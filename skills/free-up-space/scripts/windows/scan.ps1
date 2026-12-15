# free-up-space scanner. READ-ONLY: never deletes, moves or changes anything.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scan.ps1 [options]
#   -Drives C,D     drives to sweep for big files/folders (default: all fixed drives)
#   -MinMB 50       hide catalog items smaller than this
#   -BigFileGB 1    list personal files at least this big
#   -Quick          catalog + checks only (skips games, discovery, big-file sweep)
#   -Duplicates     also look for duplicate big files (>= 200 MB) on the swept drives (slower)
#   -NoGames        skip the installed games list
param([string[]]$Drives, [int]$MinMB = 50, [double]$BigFileGB = 1, [switch]$Quick, [switch]$Duplicates, [switch]$NoGames)

$ErrorActionPreference = 'SilentlyContinue'
. "$PSScriptRoot\catalog.ps1"
. "$PSScriptRoot\common.ps1"
New-Item -ItemType Directory -Force -Path $script:FusState | Out-Null

$sysDrive = $env:SystemDrive.ToUpper()
$all = Get-FixedDrives
if ($Drives) { $Drives = @($Drives | ForEach-Object { ($_.TrimEnd(':\') + ':').ToUpper() } | Where-Object { $all -contains $_ }) } else { $Drives = $all }

# ================= 0. drives =================
"=== DRIVES ==="
foreach ($d in $all) {
  $ld = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$d'"
  $pct = 100 * $ld.FreeSpace / $ld.Size
  $flag = if ($pct -lt 10 -or $ld.FreeSpace -lt 15GB) { '  <-- LOW' } else { '' }
  "{0}  {1,7:N1} GB free of {2,7:N1} GB ({3:N0}% free){4}{5}" -f $d, ($ld.FreeSpace/1GB), ($ld.Size/1GB), $pct, ($(if ($d -eq $sysDrive) { '  [system]' } else { '' })), $flag
}

# ================= 1. known caches =================
$catalog = Get-Catalog
$rows = foreach ($t in $catalog) {
  $size = Get-TargetSize $t
  $first = if ($t.Paths.Count) { Get-Item -LiteralPath $t.Paths[0] -Force } else { $null }
  [pscustomobject]@{
    Id = $t.Id; Name = $t.Name; Group = $t.Group; Safety = $t.Safety; Bytes = $size; GB = Format-GB $size
    Running = ((Get-RunningProcs $t) -join ','); Relocatable = $t.Relocatable
    MovedTo = $(if (Test-Reparse $first) { [string]$first.Target } else { '' })
    Why = $t.Why; Prevent = $t.Prevent; Paths = @(Resolve-TargetPaths $t)
  }
}
$shown = $rows | Where-Object { $_.Bytes -lt 0 -or $_.Bytes -ge ($MinMB * 1MB) } | Sort-Object Bytes -Descending
""
"=== KNOWN CACHES (Id is what clean.ps1 -Ids takes) ==="
if ($shown) {
  $shown | Format-Table @{n='GB';e={$_.GB};a='right'}, Id, Safety, Group,
    @{n='Running';e={$_.Running}}, @{n='Notes';e={ $(if ($_.MovedTo) { "moved to $($_.MovedTo)" } elseif ($_.Relocatable) { 'relocatable' } else { '' }) }}, Name -AutoSize | Out-String -Width 240
} else { "(nothing over $MinMB MB)" }
$sum = ($shown | Where-Object { $_.Bytes -gt 0 -and $_.Safety -in 'safe', 'regen' } | Measure-Object Bytes -Sum).Sum
"Safe + regen total: {0} GB" -f (Format-GB $sum)

# ================= 2. checks =================
""
"=== CHECKS ==="
# relocations: recorded ones must still be junctions; also pick up junctions made by hand
$relocs = @(Get-Relocations)
foreach ($r in $rows | Where-Object { $_.MovedTo }) {
  if (-not ($relocs | Where-Object { $_.Id -eq $r.Id })) { $relocs += [pscustomobject]@{ Id = $r.Id; Link = ($catalog | Where-Object Id -eq $r.Id).Paths[0]; Target = $r.MovedTo; When = (Get-Date).ToString('s') } }
}
if ($relocs.Count) { Save-Relocations $relocs }
foreach ($r in $relocs) {
  $li = Get-Item -LiteralPath $r.Link -Force
  if (Test-Reparse $li) {
    if (Test-Path -LiteralPath $r.Target) { "[ok]   $($r.Id) is relocated: $($r.Link) -> $($r.Target)" }
    else { "[warn] $($r.Id): link points to $($r.Target), which is missing (drive unplugged?). The app may fail to cache." }
  } elseif ($li) { "[warn] $($r.Id): relocation lost (an app update/reinstall replaced the link). Fix: clean.ps1 -Relocate $($r.Id) -To `"$($r.Target)`"" }
}
$hib = Get-ChildItem -Path "$sysDrive\" -Force -Filter 'hiberfil.sys' | Select-Object -First 1
if ($hib) { "[info] Hibernation is ON: hiberfil.sys uses {0} GB (Id: hibernation)" -f (Format-GB $hib.Length) } else { "[ok]   Hibernation is off" }
$pf = Get-ChildItem -Path "$sysDrive\" -Force -Filter 'pagefile.sys' | Select-Object -First 1
if ($pf -and $pf.Length -gt 16GB) { "[info] pagefile.sys is {0} GB (managed by Windows; don't delete. Can be moved/limited in System > Advanced > Performance)" -f (Format-GB $pf.Length) }
$ss = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy').'01'
if ($ss -eq 1) { "[ok]   Storage Sense is on" } else { "[tip]  Storage Sense is off (Settings > System > Storage): it auto-clears temp files and the Recycle Bin" }
$mp = Get-MpComputerStatus
if ($mp) {
  $threats = @(Get-MpThreat | Where-Object { $_.IsActive -or $_.DidThreatExecute })
  $age = if ($mp.AntivirusSignatureLastUpdated) { ((Get-Date) - $mp.AntivirusSignatureLastUpdated).Days } else { 999 }
  $state = if (-not $mp.RealTimeProtectionEnabled -or $threats.Count -or $age -gt 7) { 'WARN' } else { 'ok  ' }
  "[{0}] Defender real-time protection: {1}; signatures {2} days old; active threats: {3}" -f $state, $mp.RealTimeProtectionEnabled, $age, $threats.Count
} else { "[info] Microsoft Defender status unavailable (another antivirus may be in charge)" }
if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { "[info] Windows is waiting for a restart; some update files free up only after it" }
$wold = "$sysDrive\Windows.old"
if (Test-Path -LiteralPath $wold) { "[info] Windows.old exists: {0} GB (Id: windows-old; removing it ends rollback to the previous Windows)" -f (Format-GB (Get-PathSize $wold)) }
# WSL / Docker virtual disks never shrink on their own
$vdisks = @(Get-ChildItem -Path "$env:LOCALAPPDATA\Packages\*\LocalState\ext4.vhdx", "$env:LOCALAPPDATA\Docker\wsl\*\*.vhdx", "$env:LOCALAPPDATA\wsl\*\ext4.vhdx" -Force)
foreach ($v in $vdisks) { "[info] WSL/Docker disk {0} GB: {1} (grows but never shrinks; compact: wsl --shutdown, then Optimize-VHD as admin, or 'docker system prune')" -f (Format-GB $v.Length), $v.FullName }

# ================= 3. games =================
$games = @()
if (-not $Quick -and -not $NoGames) {
  $games = @(Get-InstalledGames | Sort-Object Bytes -Descending)
  ""
  "=== INSTALLED GAMES (uninstall from the launcher, never by deleting folders) ==="
  if ($games.Count) {
    $games | Format-Table @{n='GB';e={Format-GB $_.Bytes};a='right'}, Launcher,
      @{n='LastPlayed';e={ if ($_.LastPlayed) { $_.LastPlayed.ToString('yyyy-MM-dd') } else { '?' } }},
      @{n='Update';e={ if ($_.StagedBytes -gt 100MB) { "stuck/partial: $(Format-GB $_.StagedBytes) GB staged" } elseif ($_.UpdatePending) { 'pending' } else { '' } }}, Name -AutoSize | Out-String -Width 220
  } else { "(no Steam/Epic games found)" }
}

# ================= 4. unknown big folders in AppData / ProgramData =================
$unknown = @()
if (-not $Quick -and ($Drives -contains $sysDrive)) {
  $covered = @($rows | ForEach-Object { $_.Paths } | Where-Object { $_ })
  foreach ($root in @($env:LOCALAPPDATA, $env:APPDATA, (Join-Path $env:USERPROFILE 'AppData\LocalLow'), $env:ProgramData)) {
    foreach ($d in (Get-ChildItem -LiteralPath $root -Directory -Force | Where-Object { -not (Test-Reparse $_) })) {
      $sz = Get-PathSize $d.FullName
      if ($sz -lt 1GB) { continue }
      $cov = ($covered | Where-Object { $_ -like "$($d.FullName)\*" -or $_ -eq $d.FullName } | ForEach-Object { Get-PathSize $_ } | Measure-Object -Sum).Sum
      $rest = $sz - $cov
      if ($rest -lt 1GB) { continue }
      $subs = Get-ChildItem -LiteralPath $d.FullName -Directory -Force | Where-Object { -not (Test-Reparse $_) } |
        ForEach-Object { [pscustomobject]@{ N = $_.Name; B = (Get-PathSize $_.FullName) } } | Sort-Object B -Descending | Select-Object -First 3
      $unknown += [pscustomobject]@{ GB = Format-GB $rest; Bytes = $rest; Path = $d.FullName; Inside = (($subs | ForEach-Object { "$($_.N) $(Format-GB $_.B)" }) -join ' | ') }
    }
  }
  ""
  "=== NOT IN CATALOG: big app folders (investigate before deciding) ==="
  if ($unknown.Count) { $unknown | Sort-Object Bytes -Descending | Format-Table GB, Path, Inside -AutoSize | Out-String -Width 260 } else { "(none over 1 GB)" }
}

# ================= 5. drive sweep: top folders, installers, archives, images, big files =================
$topFolders = @(); $big = @(); $pkgFolders = @(); $twins = @(); $dupes = @(); $script:dupPool = @()
if (-not $Quick) {
  $gamePaths = @($games | ForEach-Object { $_.Path } | Where-Object { $_ })
  foreach ($drv in $Drives) {
    $root = "$drv\"
    $skip = @('Windows', 'Program Files', 'Program Files (x86)', 'ProgramData', '$Recycle.Bin', 'System Volume Information', 'Recovery', 'Windows.old', '$WinREAgent', '$SysReset', 'MSOCache') | ForEach-Object { Join-Path $root $_ }
    $skip += @(Get-ChildItem -Path "${root}Users\*\AppData" -Directory -Force | ForEach-Object { $_.FullName })
    $skip += @(Get-SteamLibraries | ForEach-Object { "$_\steamapps" })
    $skip += $gamePaths

    # on the system drive, show the user's own folders instead of one giant "Users" entry
    $topCandidates = if ($drv -eq $sysDrive) {
      @(Get-ChildItem -LiteralPath $root -Directory -Force | Where-Object { $_.Name -ne 'Users' }) + @(Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Force | Where-Object { $_.Name -ne 'AppData' })
    } else { @(Get-ChildItem -LiteralPath $root -Directory -Force) }
    $tops = $topCandidates | Where-Object { -not (Test-Reparse $_) -and ($skip -notcontains $_.FullName) -and $_.Name -notin '$Recycle.Bin', 'System Volume Information' } |
      ForEach-Object { $b = Get-PathSize $_.FullName; [pscustomobject]@{ Drive = $drv; GB = Format-GB $b; Bytes = $b; Modified = $_.LastWriteTime.ToString('yyyy-MM-dd'); Path = $_.FullName } }
    $topFolders += @($tops | Sort-Object Bytes -Descending | Select-Object -First 12)

    $files = @(Find-Files $root 100MB $skip)
    foreach ($f in $files) {
      if ($f.DirectoryName.TrimEnd('\') -eq $drv -and $f.Name -in 'pagefile.sys', 'swapfile.sys', 'hiberfil.sys', 'DumpStack.log', 'DumpStack.log.tmp') { continue }
      $kind = Get-FileKind $f.Extension
      if ($f.Length -ge ($BigFileGB * 1GB) -or $kind -in 'disk image', 'virtual machine disk', 'archive', 'installer') {
        if ($f.Length -ge 300MB -or $f.Length -ge ($BigFileGB * 1GB)) {
          $twin = if ($kind -eq 'archive') { Find-ExtractedTwin $f } else { $null }
          $big += [pscustomobject]@{ Bytes = $f.Length; GB = Format-GB $f.Length; Kind = $kind; Modified = $f.LastWriteTime.ToString('yyyy-MM-dd'); Path = $f.FullName; ExtractedTo = $twin }
          if ($twin) { $twins += $big[-1] }
        }
      }
    }
    # folders that are an installer package: setup*.exe next to big data parts (repacks, ISO extracts, game setups)
    foreach ($g in ($files | Where-Object { (Get-FileKind $_.Extension) -in 'data / installer part', 'archive', 'other' } | Group-Object DirectoryName)) {
      $dir = $g.Name
      $setup = Get-ChildItem -LiteralPath $dir -File -Filter 'setup*.exe' -Force | Select-Object -First 1
      if (-not $setup) { continue }
      $tot = Get-PathSize $dir
      if ($tot -ge 1GB) { $pkgFolders += [pscustomobject]@{ Bytes = $tot; GB = Format-GB $tot; Modified = (Get-Item -LiteralPath $dir).LastWriteTime.ToString('yyyy-MM-dd'); Path = $dir } }
    }
    if ($Duplicates) { $script:dupPool += @($files | Where-Object { $_.Length -ge 200MB }) }
  }

  ""
  "=== BIGGEST FOLDERS PER DRIVE (outside Windows, programs, game libraries) ==="
  $topFolders | Format-Table Drive, @{n='GB';e={$_.GB};a='right'}, Modified, Path -AutoSize | Out-String -Width 240

  ""
  "=== INSTALLER PACKAGES (setup.exe + data parts; usually removable once the program is installed) ==="
  if ($pkgFolders.Count) { $pkgFolders | Sort-Object Bytes -Descending | Format-Table @{n='GB';e={$_.GB};a='right'}, Modified, Path -AutoSize | Out-String -Width 240 } else { "(none)" }

  ""
  "=== ARCHIVES ALREADY EXTRACTED (the same content is stored twice) ==="
  if ($twins.Count) { $twins | Sort-Object Bytes -Descending | ForEach-Object { "  {0,6} GB  {1}`n          extracted copy: {2}" -f $_.GB, $_.Path, $_.ExtractedTo } } else { "(none)" }

  ""
  "=== BIG FILES (user decides; disk images, VM disks, archives, installers, videos, models) ==="
  $inPkg = @($pkgFolders | ForEach-Object { $_.Path })
  $list = @($big | Where-Object { $inPkg -notcontains (Split-Path $_.Path) } | Sort-Object Bytes -Descending | Select-Object -First 30)
  if ($list.Count) { $list | Format-Table @{n='GB';e={$_.GB};a='right'}, Kind, Modified, Path -AutoSize | Out-String -Width 260 } else { "(none)" }

  if ($Duplicates) {
    ""
    "=== DUPLICATE BIG FILES (same size + same sampled content) ==="
    foreach ($grp in ($script:dupPool | Group-Object Length | Where-Object Count -gt 1)) {
      foreach ($h in ($grp.Group | ForEach-Object { [pscustomobject]@{ F = $_; H = (Get-QuickHash $_.FullName $_.Length) } } | Group-Object H | Where-Object Count -gt 1)) {
        $dupes += [pscustomobject]@{ Bytes = [double]$grp.Name; Copies = @($h.Group | ForEach-Object { $_.F.FullName }) }
      }
    }
    if ($dupes.Count) { $dupes | Sort-Object Bytes -Descending | ForEach-Object { "  {0} GB x {1} copies (keep one):" -f (Format-GB $_.Bytes), $_.Copies.Count; $_.Copies | ForEach-Object { "      $_" } } } else { "(none)" }
  }

  $dl = Join-Path $env:USERPROFILE 'Downloads'
  if (Test-Path -LiteralPath $dl) {
    $old = @(Get-ChildItem -LiteralPath $dl -Recurse -File -Force | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-90) })
    ""
    "Downloads folder: {0} files older than 90 days, {1} GB (user files: list, never bulk-delete)" -f $old.Count, (Format-GB (($old | Measure-Object Length -Sum).Sum))
  }
}

# ================= save =================
$report = [pscustomobject]@{ When = (Get-Date).ToString('s'); Drives = $Drives; Targets = $rows; Games = $games; Unknown = $unknown
  TopFolders = $topFolders; BigFiles = $big; InstallerPackages = $pkgFolders; Duplicates = $dupes }
$report | ConvertTo-Json -Depth 5 | Out-File -Encoding utf8 (Join-Path $script:FusState 'last-scan.json')
""
"Saved: $(Join-Path $script:FusState 'last-scan.json')"
