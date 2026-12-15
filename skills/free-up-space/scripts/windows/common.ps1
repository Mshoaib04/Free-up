# Shared helpers for scan.ps1 and clean.ps1 (Windows PowerShell 5.1 compatible).

$script:FusState = Join-Path $env:LOCALAPPDATA 'free-up-space'

if (-not ('FusNative' -as [type])) {
  Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class FusNative {
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
  static extern uint GetCompressedFileSizeW(string lpFileName, out uint lpFileSizeHigh);
  // Bytes actually allocated on disk (smaller than Length for sparse/compressed files). -1 on error.
  public static long OnDisk(string path) {
    uint hi; uint lo = GetCompressedFileSizeW(@"\\?\" + path, out hi);
    if (lo == 0xFFFFFFFF && Marshal.GetLastWin32Error() != 0) return -1;
    return ((long)hi << 32) + lo;
  }
}
"@
}

function Test-Reparse($item) { $item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) }

function Get-PathSize([string]$Path) {
  # Logical bytes under a folder (or one file). robocopy list-only mode: fast; /XJ skips junctions below
  # the path, so a link to another drive inside a folder is never double-counted or followed.
  if (-not (Test-Path -LiteralPath $Path)) { return [double]0 }
  $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
  if ($item -and -not $item.PSIsContainer) { return [double]$item.Length }
  $out = robocopy $Path "C:\__fus_nonexistent__" /L /S /NJH /BYTES /NC /NDL /NFL /XJ /R:0 /W:0
  $line = $out | Where-Object { $_ -match '^\s*Bytes\s*:' } | Select-Object -First 1
  if ($line -match 'Bytes\s*:\s*(\d+)') { [double]$matches[1] } else { [double]0 }
}

function Find-Files([string]$Root, [long]$MinBytes = 0, [string[]]$SkipDirs = @(), [int]$MaxDepth = 64) {
  # Fast walker: never follows junctions/symlinks, skips folders it can't read, skips $SkipDirs (full paths).
  $skip = @{}
  foreach ($s in $SkipDirs) { if ($s) { $skip[$s.TrimEnd('\').ToLower()] = 1 } }
  $stack = New-Object System.Collections.Stack
  $stack.Push(@($Root, 0))
  while ($stack.Count -gt 0) {
    $cur = $stack.Pop(); $dir = [string]$cur[0]; $depth = [int]$cur[1]
    try {
      $di = New-Object IO.DirectoryInfo $dir
      foreach ($f in $di.GetFiles()) { if ($f.Length -ge $MinBytes) { $f } }
      if ($depth -lt $MaxDepth) {
        foreach ($d in $di.GetDirectories()) {
          if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
          if ($skip.ContainsKey($d.FullName.ToLower())) { continue }
          $stack.Push(@($d.FullName, ($depth + 1)))
        }
      }
    } catch { }
  }
}

function Get-OnDiskSize([string]$Path) {
  # Real allocated bytes (sparse torrent files report their full movie size but use less).
  if (-not (Test-Path -LiteralPath $Path)) { return [double]0 }
  $t = [double]0
  foreach ($f in (Find-Files $Path)) { $b = [FusNative]::OnDisk($f.FullName); if ($b -lt 0) { $b = $f.Length }; $t += $b }
  $t
}

function Resolve-TargetPaths($Target) {
  # Expands wildcards; returns existing paths only. A junction is returned as-is (its contents live elsewhere).
  $res = @()
  foreach ($p in @($Target.Paths)) {
    if ([string]::IsNullOrWhiteSpace($p)) { continue }
    if ($p -match '[\*\?]') { $res += @(Get-Item -Path $p -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) }
    elseif (Test-Path -LiteralPath $p) { $res += $p }
  }
  $seen = @{}
  @($res | Where-Object { $k = $_.TrimEnd('\').ToLower(); if ($seen.ContainsKey($k)) { $false } else { $seen[$k] = 1; $true } })
}

function Get-TargetSize($Target) {
  switch ($Target.Id) {
    'recycle-bin' {
      $t = 0; foreach ($d in (Get-FixedDrives)) { $rb = "$($d)\`$Recycle.Bin"; if (Test-Path -LiteralPath $rb) { $t += Get-PathSize $rb } }; return $t }
    'hibernation' {
      $h = Get-ChildItem -Path "$env:SystemDrive\" -Force -Filter 'hiberfil.sys' -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($h) { return [double]$h.Length } else { return [double]0 } }
    'component-store' { return [double]-1 }
  }
  $t = 0
  foreach ($p in (Resolve-TargetPaths $Target)) { if ($Target.Sparse) { $t += Get-OnDiskSize $p } else { $t += Get-PathSize $p } }
  $t
}

function Get-RunningProcs($Target) {
  if (-not $Target.Procs -or $Target.Procs.Count -eq 0) { return @() }
  @(Get-Process -Name $Target.Procs -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name -Unique)
}

function Get-FixedDrives {
  # Local fixed disks with data, e.g. 'C:','D:'
  @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue | Where-Object { $_.Size -gt 0 } | ForEach-Object { $_.DeviceID })
}

function Test-IsAdmin {
  ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Format-GB([double]$b) { if ($b -lt 0) { '?' } else { '{0:N2}' -f ($b / 1GB) } }

# ---------- relocations (caches moved to another drive with a junction) ----------
function Get-Relocations {
  $f = Join-Path $script:FusState 'relocations.json'
  if (Test-Path -LiteralPath $f) { @(Get-Content -LiteralPath $f -Raw | ConvertFrom-Json) } else { @() }
}
function Save-Relocations($list) {
  New-Item -ItemType Directory -Force -Path $script:FusState | Out-Null
  ConvertTo-Json -InputObject @($list) -Depth 3 | Out-File -Encoding utf8 (Join-Path $script:FusState 'relocations.json')
}

# ---------- installed games (for "which game could I uninstall?") ----------
function Get-InstalledGames {
  $games = @()
  foreach ($lib in (Get-SteamLibraries)) {
    foreach ($m in (Get-ChildItem -LiteralPath "$lib\steamapps" -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue)) {
      $t = Get-Content -LiteralPath $m.FullName -Raw -Encoding UTF8
      $name = if ($t -match '"name"\s+"([^"]+)"') { $matches[1] } else { $m.BaseName }
      $dir  = if ($t -match '"installdir"\s+"([^"]+)"') { "$lib\steamapps\common\$($matches[1])" } else { $null }
      $id   = if ($t -match '"appid"\s+"(\d+)"') { $matches[1] } else { '' }
      $lp   = if ($t -match '"LastPlayed"\s+"(\d+)"' -and [int64]$matches[1] -gt 0) { [DateTimeOffset]::FromUnixTimeSeconds([int64]$matches[1]).LocalDateTime } else { $null }
      $flags = if ($t -match '"StateFlags"\s+"(\d+)"') { [int]$matches[1] } else { 4 }
      $staged = if ($id) { Get-PathSize "$lib\steamapps\downloading\$id" } else { 0 }
      if ($name -match '^(Steamworks Common Redistributables|Proton|Steam Linux Runtime)') { continue }
      $games += [pscustomobject]@{ Launcher = 'Steam'; Name = $name; Path = $dir; Bytes = (Get-PathSize $dir); LastPlayed = $lp
        UpdatePending = ($flags -ne 4); StagedBytes = $staged }
    }
  }
  $epic = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
  foreach ($m in (Get-ChildItem -LiteralPath $epic -Filter '*.item' -ErrorAction SilentlyContinue)) {
    $j = Get-Content -LiteralPath $m.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $j.InstallLocation -or -not (Test-Path -LiteralPath $j.InstallLocation)) { continue }
    if ($j.AppCategories -and ($j.AppCategories -notcontains 'games')) { continue }
    $games += [pscustomobject]@{ Launcher = 'Epic'; Name = $j.DisplayName; Path = $j.InstallLocation; Bytes = (Get-PathSize $j.InstallLocation)
      LastPlayed = $null; UpdatePending = $false; StagedBytes = 0 }
  }
  $games
}

# ---------- classify big files found by discovery ----------
function Get-FileKind([string]$ext) {
  switch -regex ($ext.ToLower()) {
    '^\.(iso|img)$'                          { 'disk image'; break }
    '^\.(vdi|vhd|vhdx|vmdk|qcow2|avhdx)$'     { 'virtual machine disk'; break }
    '^\.(zip|7z|rar|tgz|gz|tar|xz|bz2|zst)$'  { 'archive'; break }
    '^\.(exe|msi|msix|msixbundle|appx)$'      { 'installer'; break }
    '^\.(bin|cab|pak)$'                       { 'data / installer part'; break }
    '^\.(mp4|mkv|avi|mov|wmv|m4v|webm|ts|flv)$' { 'video'; break }
    '^\.(gguf|safetensors|ckpt|pt|pth|onnx)$' { 'AI model'; break }
    '^\.(bak|old|tmp|dmp|log|etl)$'           { 'leftover (backup/dump/log)'; break }
    default                                   { 'other' }
  }
}

function Find-ExtractedTwin([IO.FileInfo]$f) {
  # For an archive, find a sibling folder that looks like its extracted copy (same name or long shared prefix).
  $base = $f.Name -replace '(?i)\.(tar\.gz|tar\.xz|tar\.bz2|tgz|zip|7z|rar|gz|xz|bz2|zst)$', ''
  $exact = Join-Path $f.DirectoryName $base
  if (Test-Path -LiteralPath $exact -PathType Container) { return $exact }
  $need = [math]::Min(25, [int]($base.Length * 0.6))
  if ($need -lt 8) { return $null }
  foreach ($d in (Get-ChildItem -LiteralPath $f.DirectoryName -Directory -Force -ErrorAction SilentlyContinue)) {
    $n = 0; $max = [math]::Min($d.Name.Length, $base.Length)
    while ($n -lt $max -and [char]::ToLower($d.Name[$n]) -eq [char]::ToLower($base[$n])) { $n++ }
    if ($n -ge $need) { return $d.FullName }
  }
  $null
}

function Get-QuickHash([string]$Path, [long]$Length) {
  # Hash of first + middle + last 4 MB: fast, and good enough to group duplicate candidates of equal size.
  $fs = [IO.File]::OpenRead($Path)
  try {
    $sha = [Security.Cryptography.SHA256]::Create(); $buf = New-Object byte[] (4MB)
    foreach ($pos in @(0, [long]([math]::Max(0, $Length / 2 - 2MB)), [long]([math]::Max(0, $Length - 4MB)))) {
      [void]$fs.Seek($pos, 'Begin'); $n = $fs.Read($buf, 0, $buf.Length); [void]$sha.TransformBlock($buf, 0, $n, $null, 0)
    }
    [void]$sha.TransformFinalBlock($buf, 0, 0)
    [BitConverter]::ToString($sha.Hash) -replace '-', ''
  } finally { $fs.Dispose() }
}
