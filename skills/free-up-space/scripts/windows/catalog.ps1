# Catalog of known space hogs on Windows. Dot-sourced by scan.ps1 and clean.ps1.
# Nothing here is specific to one PC: every path is built from environment variables or discovered
# (Steam libraries, browser profiles, Roblox versions). Paths that don't exist are ignored.
#
# Each target:
#   Id          stable name used by clean.ps1 -Ids / -Relocate
#   Name        human label
#   Group       streaming | gpu | games | apps | browsers | dev | ai | creative | system
#   Paths       folders (wildcards allowed). Kind 'contents': delete what is inside, keep the folder.
#               Kind 'dir': delete the folder itself. Kind 'files': each path is a file glob.
#   Kind        contents | dir | files | special
#   Safety      safe   = pure cache, nothing lost
#               regen  = safe, but the app re-downloads / rebuilds it (slower first launch)
#               review = ask the user about this one specifically
#               admin  = needs elevation (Windows shows a UAC prompt)
#   Procs       process names that must not be running while cleaning (target is skipped if they are)
#   Exclude     child names never deleted inside a 'contents' folder
#   Relocatable the first path can be moved to another drive with clean.ps1 -Relocate (junction)
#   Sparse      files are sparse (torrent-style); scan measures real on-disk size, not listed size
#   Why         one line: what it is
#   Prevent     one line: how to stop it growing back

$L    = $env:LOCALAPPDATA
$R    = $env:APPDATA
$U    = $env:USERPROFILE
$LL   = Join-Path $env:USERPROFILE 'AppData\LocalLow'
$PD   = $env:ProgramData
$PF   = $env:ProgramFiles
$PF86 = ${env:ProgramFiles(x86)}

function New-Target {
  param($Id, $Name, $Group, [string[]]$Paths, $Kind = 'contents', $Safety = 'safe', [string[]]$Procs = @(),
        [string[]]$Exclude = @(), [switch]$Relocatable, [switch]$Sparse, $Why = '', $Prevent = '')
  [pscustomobject]@{ Id = $Id; Name = $Name; Group = $Group; Paths = @($Paths | Where-Object { $_ }); Kind = $Kind; Safety = $Safety
    Procs = $Procs; Exclude = $Exclude; Relocatable = [bool]$Relocatable; Sparse = [bool]$Sparse; Why = $Why; Prevent = $Prevent }
}

function Get-SteamLibraries {
  # All Steam library folders on all drives, from libraryfolders.vdf.
  $steamRoots = @("$PF86\Steam", "$PF\Steam")
  $reg = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
  if ($reg) { $steamRoots += ($reg -replace '/', '\') }
  $libs = @()
  foreach ($root in ($steamRoots | Select-Object -Unique)) {
    if (-not (Test-Path -LiteralPath "$root\steamapps")) { continue }
    $libs += $root
    $vdf = "$root\steamapps\libraryfolders.vdf"
    if (Test-Path -LiteralPath $vdf) {
      foreach ($m in [regex]::Matches((Get-Content -LiteralPath $vdf -Raw -Encoding UTF8), '"path"\s+"([^"]+)"')) { $libs += ($m.Groups[1].Value -replace '\\\\', '\') }
    }
  }
  $seen = @{}   # Windows paths are case-insensitive: dedupe on lower case, keep first spelling
  $libs | Where-Object { Test-Path -LiteralPath "$_\steamapps" } | ForEach-Object { (Resolve-Path -LiteralPath $_).Path.TrimEnd('\') } |
    Where-Object { $k = $_.ToLower(); if ($seen.ContainsKey($k)) { $false } else { $seen[$k] = 1; $true } }
}

function Get-RobloxOldVersions {
  # Roblox keeps old player/studio copies after updates. Keep the ones the registry launches.
  $root = Join-Path $L 'Roblox\Versions'
  if (-not (Test-Path -LiteralPath $root)) { return @() }
  $inUse = @()
  foreach ($k in 'HKCU:\Software\Classes\roblox-player\shell\open\command', 'HKCU:\Software\Classes\roblox-studio\shell\open\command', 'HKCU:\Software\Classes\roblox\shell\open\command') {
    $v = (Get-ItemProperty -LiteralPath $k -ErrorAction SilentlyContinue).'(default)'
    if ($v -match 'Versions\\(version-[0-9a-f]+)') { $inUse += $matches[1] }
  }
  if ($inUse.Count -eq 0) { return @() }   # can't tell which one is current: touch nothing
  Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Where-Object { $inUse -notcontains $_.Name } | ForEach-Object { $_.FullName }
}

function Get-OldAppVersions([string]$Root, [string]$Pattern) {
  # Squirrel-style apps (Discord, Slack, Teams classic...) keep app-x.y.z folders; keep only the newest.
  if (-not (Test-Path -LiteralPath $Root)) { return @() }
  $v = @(Get-ChildItem -LiteralPath $Root -Directory -Filter $Pattern -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
  if ($v.Count -le 1) { return @() }
  $v | Select-Object -Skip 1 | ForEach-Object { $_.FullName }
}

function Get-Catalog {
  $steam = @(Get-SteamLibraries)
  @(
    # ---------- streaming apps: torrent-style players keep every video you watched ----------
    New-Target 'nuvio-cache' 'Nuvio video cache' 'streaming' @("$L\Nuvio\Cache") -Procs 'Nuvio' -Relocatable -Sparse -Why 'Copies of every movie/episode streamed in Nuvio' -Prevent 'No size setting: relocate it to a roomier drive and clear it every few months'
    New-Target 'stremio-cache' 'Stremio streaming cache' 'streaming' @("$L\Stremio\stremio-cache", "$R\stremio\stremio-server\stremio-cache") -Procs 'stremio', 'stremio-runtime', 'stremio-shell-ng' -Relocatable -Sparse -Why 'Video chunks from streams' -Prevent 'Stremio Settings > Streaming > Caching: pick a small size or no caching'
    New-Target 'popcorn-cache' 'Popcorn Time cache' 'streaming' @("$env:TEMP\Popcorn-Time", "$L\Popcorn-Time\Cache") -Procs 'Popcorn-Time' -Sparse -Why 'Video chunks from streams'
    New-Target 'plex-cache' 'Plex app cache' 'streaming' @("$L\Plex\cache", "$L\Plex Media Server\Cache") -Procs 'Plex', 'Plex Media Server' -Why 'Thumbnails and transcoder cache'
    New-Target 'kodi-thumbs' 'Kodi thumbnails' 'streaming' @("$R\Kodi\userdata\Thumbnails") -Procs 'kodi' -Why 'Artwork cache; Kodi re-downloads it'
    New-Target 'bittorrent-webview' 'BitTorrent / uTorrent web UI cache' 'streaming' @("$LL\BitTorrent.WebView2", "$LL\uTorrent.WebView2") -Procs 'BitTorrent', 'uTorrent' -Why 'Browser cache of the client UI (not your downloads)'
    New-Target 'nuvio-updates' 'Nuvio downloaded update installers' 'streaming' @("$R\Nuvio\updates\*.msi") -Kind files -Safety review -Procs 'Nuvio' -Why 'May be a pending update not yet installed; the app re-downloads it if removed'

    # ---------- GPU shader caches: grow with every game and every driver update ----------
    New-Target 'nvidia-shader' 'NVIDIA shader cache' 'gpu' @("$L\NVIDIA\DXCache", "$L\NVIDIA\GLCache", "$LL\NVIDIA\PerDriverVersion\DXCache", "$LL\NVIDIA\PerDriverVersion\GLCache") -Safety regen -Why 'Compiled game shaders; games rebuild them (brief stutter on first launch)' -Prevent 'NVIDIA Control Panel > Manage 3D settings > Shader Cache Size = 5 or 10 GB (not Disabled)'
    New-Target 'amd-shader' 'AMD shader cache' 'gpu' @("$L\AMD\DxCache", "$L\AMD\DxcCache", "$L\AMD\VkCache", "$L\AMD\GLCache") -Safety regen -Why 'Compiled game shaders' -Prevent 'AMD Software > Gaming > Graphics > Reset Shader Cache when it gets large'
    New-Target 'intel-shader' 'Intel shader cache' 'gpu' @("$L\Intel\ShaderCache", "$LL\Intel\ShaderCache") -Safety regen -Why 'Compiled game shaders'
    New-Target 'd3d-shader' 'DirectX shader cache' 'gpu' @("$L\D3DSCache") -Safety regen -Why 'Windows DirectX shader cache'
    New-Target 'gpu-installers' 'Old GPU driver installers' 'gpu' @("$PD\NVIDIA Corporation\Downloader", "$PD\NVIDIA Corporation\NVIDIA app\UpdateFramework\ota-artifacts\grd", "C:\AMD", "C:\NVIDIA", "C:\Intel\*Driver*") -Why 'Driver installers and unpacked files for drivers already installed' -Prevent 'Re-check after each driver update'
    New-Target 'steam-shader' 'Steam shader pre-cache' 'gpu' @($steam | ForEach-Object { "$_\steamapps\shadercache" }) -Safety regen -Procs 'steam' -Why 'Per-game shader downloads from Steam'

    # ---------- games and launchers ----------
    New-Target 'steam-downloading' 'Steam unfinished downloads/updates' 'games' @($steam | ForEach-Object { "$_\steamapps\downloading", "$_\steamapps\temp" }) -Safety review -Procs 'steam' -Why 'Staged game updates. If Steam is not downloading, they are stuck: resume or cancel them in Steam > Downloads first; deleting restarts the update'
    New-Target 'steam-htmlcache' 'Steam web cache' 'games' @("$L\Steam\htmlcache") -Procs 'steam', 'steamwebhelper' -Why 'Steam store/browser cache'
    New-Target 'epic-webcache' 'Epic launcher web cache and logs' 'games' @("$L\EpicGamesLauncher\Saved\webcache*", "$L\EpicGamesLauncher\Saved\Logs") -Procs 'EpicGamesLauncher' -Why 'Launcher browser cache and logs'
    New-Target 'ea-cache' 'EA app cache' 'games' @("$L\Electronic Arts\EA Desktop\CEF\BrowserCache", "$PD\EA Desktop\Logs") -Procs 'EADesktop' -Why 'Launcher browser cache and logs'
    New-Target 'battlenet-cache' 'Battle.net cache' 'games' @("$PD\Battle.net\Cache", "$PD\Blizzard Entertainment\Battle.net\Cache") -Procs 'Battle.net', 'Agent' -Why 'Launcher cache'
    New-Target 'ubisoft-patch' 'Ubisoft Connect leftover patches' 'games' @("$PD\Ubisoft\Ubisoft Game Launcher\patch", "$PD\Ubisoft\Ubisoft Game Launcher\cache") -Procs 'upc', 'UbisoftConnect' -Why 'Patch downloads that were never cleaned up'
    New-Target 'fortnite-cache' 'Fortnite content cache and logs' 'games' @("$L\FortniteGame\Saved\PersistentDownloadDir", "$L\FortniteGame\Saved\Logs", "$L\FortniteGame\Saved\Crashes") -Safety regen -Procs 'FortniteClient-Win64-Shipping', 'FortniteLauncher', 'EpicGamesLauncher' -Relocatable -Why 'Streamed game content; Fortnite re-downloads what it needs'
    New-Target 'roblox-cache' 'Roblox asset cache and downloads' 'games' @("$L\Roblox\rbx-storage", "$L\Roblox\Downloads", "$L\Roblox\logs") -Safety regen -Procs 'RobloxPlayerBeta', 'RobloxStudioBeta' -Why 'Downloaded game assets; refills as you play'
    New-Target 'roblox-old' 'Roblox old app versions' 'games' @(Get-RobloxOldVersions) -Kind dir -Procs 'RobloxPlayerBeta', 'RobloxStudioBeta' -Why 'Old Roblox Player/Studio copies that are no longer launched'
    New-Target 'minecraft-logs' 'Minecraft logs and crash reports' 'games' @("$R\.minecraft\logs", "$R\.minecraft\crash-reports") -Procs 'javaw', 'Minecraft' -Why 'Old logs (worlds and saves are not touched)'
    New-Target 'game-crashes' 'Unreal/Unity game crash dumps' 'games' @("$L\*\Saved\Crashes", "$LL\*\*\Crashes") -Why 'Crash reports games keep forever'

    # ---------- everyday apps ----------
    New-Target 'discord-cache' 'Discord cache' 'apps' @("$R\discord\Cache", "$R\discord\Code Cache", "$R\discord\GPUCache") -Procs 'Discord' -Why 'Images/media Discord already showed you'
    New-Target 'discord-old' 'Discord old app versions' 'apps' @(Get-OldAppVersions "$L\Discord" 'app-*') -Kind dir -Procs 'Discord' -Why 'Previous Discord versions kept after updates'
    New-Target 'spotify-cache' 'Spotify cache' 'apps' @("$L\Spotify\Storage", "$L\Spotify\Data") -Procs 'Spotify' -Why 'Streamed song cache (offline downloads are separate)' -Prevent 'Spotify Settings > Storage: lower the cache limit'
    New-Target 'telegram-cache' 'Telegram media cache' 'apps' @("$R\Telegram Desktop\tdata\user_data", "$R\Telegram Desktop\tdata\emoji") -Safety regen -Procs 'Telegram' -Why 'Downloaded media; re-downloads when you open a chat' -Prevent 'Telegram Settings > Advanced > Manage local storage: set a limit'
    New-Target 'whatsapp-cache' 'WhatsApp media cache' 'apps' @("$L\Packages\5319275A.WhatsAppDesktop_*\LocalCache") -Safety review -Procs 'WhatsApp' -Why 'Cached media; check nothing important is only stored there'
    New-Target 'slack-cache' 'Slack cache' 'apps' @("$R\Slack\Cache", "$R\Slack\Code Cache", "$R\Slack\Service Worker\CacheStorage") -Procs 'slack' -Why 'Web cache'
    New-Target 'teams-cache' 'Microsoft Teams cache' 'apps' @("$R\Microsoft\Teams\Cache", "$R\Microsoft\Teams\Service Worker\CacheStorage", "$L\Packages\MSTeams_*\LocalCache\Microsoft\MSTeams\EBWebView\Default\Cache") -Procs 'Teams', 'ms-teams' -Why 'Web cache'
    New-Target 'zoom-logs' 'Zoom logs' 'apps' @("$R\Zoom\logs") -Procs 'Zoom' -Why 'Meeting app logs'
    New-Target 'vscode-cache' 'VS Code caches and logs' 'apps' @("$R\Code\Cache", "$R\Code\CachedData", "$R\Code\CachedExtensionVSIXs", "$R\Code\Code Cache", "$R\Code\logs") -Procs 'Code' -Why 'Old extension packages and editor caches'
    New-Target 'office-cache' 'Office document cache' 'apps' @("$L\Microsoft\Office\16.0\OfficeFileCache") -Safety review -Procs 'WINWORD', 'EXCEL', 'POWERPNT', 'OUTLOOK', 'OneDrive' -Why 'Upload cache for cloud files; make sure OneDrive/SharePoint uploads are finished'

    # ---------- browsers: cache only, never logins, history, cookies or extensions ----------
    New-Target 'chrome-cache' 'Chrome cache' 'browsers' @("$L\Google\Chrome\User Data\*\Cache", "$L\Google\Chrome\User Data\*\Code Cache") -Procs 'chrome' -Why 'Web page cache only'
    New-Target 'edge-cache' 'Edge cache' 'browsers' @("$L\Microsoft\Edge\User Data\*\Cache", "$L\Microsoft\Edge\User Data\*\Code Cache") -Procs 'msedge' -Why 'Web page cache only'
    New-Target 'brave-cache' 'Brave cache' 'browsers' @("$L\BraveSoftware\Brave-Browser\User Data\*\Cache", "$L\BraveSoftware\Brave-Browser\User Data\*\Code Cache") -Procs 'brave' -Why 'Web page cache only'
    New-Target 'vivaldi-cache' 'Vivaldi cache' 'browsers' @("$L\Vivaldi\User Data\*\Cache", "$L\Vivaldi\User Data\*\Code Cache") -Procs 'vivaldi' -Why 'Web page cache only'
    New-Target 'opera-cache' 'Opera / Opera GX cache' 'browsers' @("$L\Opera Software\*\Cache", "$L\Opera Software\*\Code Cache") -Procs 'opera' -Why 'Web page cache only'
    New-Target 'firefox-cache' 'Firefox cache' 'browsers' @("$L\Mozilla\Firefox\Profiles\*\cache2") -Procs 'firefox' -Why 'Web page cache only'

    # ---------- developer caches: next build re-downloads everything ----------
    New-Target 'npm-cache' 'npm cache' 'dev' @("$L\npm-cache") -Safety review -Procs 'node' -Why 'Downloaded npm packages' -Prevent 'npm cache clean --force, or npm config set cache <other drive>'
    New-Target 'yarn-pnpm' 'Yarn / pnpm stores' 'dev' @("$L\Yarn\Cache", "$L\pnpm\store", "$L\pnpm-cache") -Safety review -Procs 'node' -Why 'Downloaded JS packages'
    New-Target 'pip-cache' 'pip cache' 'dev' @("$L\pip\cache") -Safety review -Why 'Downloaded Python packages' -Prevent 'pip cache purge'
    New-Target 'conda-pkgs' 'Conda package cache' 'dev' @("$U\anaconda3\pkgs", "$U\miniconda3\pkgs", "$PD\anaconda3\pkgs") -Safety review -Procs 'python', 'conda' -Why 'Downloaded conda packages' -Prevent 'conda clean --all'
    New-Target 'gradle-cache' 'Gradle cache' 'dev' @("$U\.gradle\caches") -Safety review -Procs 'java' -Why 'Downloaded Gradle dependencies' -Prevent 'Set GRADLE_USER_HOME to another drive'
    New-Target 'maven-repo' 'Maven local repository' 'dev' @("$U\.m2\repository") -Safety review -Procs 'java' -Why 'Downloaded Maven dependencies'
    New-Target 'nuget-cache' 'NuGet package cache' 'dev' @("$U\.nuget\packages") -Safety review -Procs 'devenv', 'dotnet' -Why 'Downloaded .NET packages' -Prevent 'dotnet nuget locals all --clear'
    New-Target 'cargo-go' 'Rust / Go download caches' 'dev' @("$U\.cargo\registry\cache", "$U\go\pkg\mod\cache\download", "$L\go-build") -Safety review -Procs 'cargo', 'go' -Why 'Downloaded crates/modules and build cache'
    New-Target 'playwright' 'Playwright / Puppeteer browsers' 'dev' @("$L\ms-playwright", "$U\.cache\puppeteer") -Safety review -Why 'Test browsers; reinstalled with playwright install'
    New-Target 'android-sdk-tmp' 'Android Studio caches' 'dev' @("$L\Google\AndroidStudio*\caches", "$L\Google\AndroidStudio*\log", "$U\.android\cache") -Safety regen -Procs 'studio64' -Why 'IDE caches and logs'
    New-Target 'jetbrains-cache' 'JetBrains IDE caches' 'dev' @("$L\JetBrains\*\caches", "$L\JetBrains\*\log") -Safety regen -Procs 'idea64', 'pycharm64', 'webstorm64', 'rider64', 'clion64' -Why 'Index caches; rebuilt on next open'

    # ---------- AI tools: models are huge, always ask ----------
    New-Target 'hf-cache' 'Hugging Face model cache' 'ai' @("$U\.cache\huggingface\hub") -Safety review -Relocatable -Why 'Downloaded AI models; re-downloaded when used' -Prevent 'Set HF_HOME to another drive'
    New-Target 'ollama-models' 'Ollama models' 'ai' @("$U\.ollama\models") -Safety review -Procs 'ollama', 'ollama app' -Relocatable -Why 'Local AI models (ollama rm <model> removes one)' -Prevent 'Set OLLAMA_MODELS to another drive'
    New-Target 'lmstudio-models' 'LM Studio models' 'ai' @("$U\.lmstudio\models", "$U\.cache\lm-studio\models") -Safety review -Procs 'LM Studio' -Why 'Local AI models; LM Studio can change the models folder'

    # ---------- creative apps ----------
    New-Target 'adobe-media-cache' 'Adobe media cache' 'creative' @("$R\Adobe\Common\Media Cache Files", "$R\Adobe\Common\Media Cache", "$R\Adobe\Common\Peak Files") -Safety regen -Procs 'Adobe Premiere Pro', 'AfterFX', 'Adobe Media Encoder', 'Audition' -Why 'Conformed audio/video previews' -Prevent 'Premiere > Preferences > Media Cache: enable auto-delete'
    New-Target 'unity-cache' 'Unity download cache' 'creative' @("$R\Unity\Asset Store-5.x", "$L\Unity\cache") -Safety review -Procs 'Unity', 'Unity Hub' -Why 'Downloaded packages and assets'

    # ---------- Windows ----------
    New-Target 'user-temp' 'Your temp folder' 'system' @("$env:TEMP") -Exclude 'claude' -Why 'Temporary files apps forgot to delete (files in use are skipped)'
    New-Target 'crash-dumps' 'Crash dumps and error reports' 'system' @("$L\CrashDumps", "$L\Microsoft\Windows\WER\ReportArchive", "$L\Microsoft\Windows\WER\ReportQueue") -Why 'Memory dumps from crashed apps'
    New-Target 'thumbnails' 'Thumbnail cache' 'system' @("$L\Microsoft\Windows\Explorer\thumbcache_*.db", "$L\Microsoft\Windows\Explorer\iconcache_*.db") -Kind files -Safety regen -Why 'Explorer previews; files in use are skipped and rebuilt'
    New-Target 'recycle-bin' 'Recycle Bin (all drives)' 'system' @() -Kind special -Safety review -Why 'Files you deleted earlier'
    New-Target 'windows-temp' 'Windows temp folder' 'system' @("$env:windir\Temp") -Safety admin -Why 'System temporary files'
    New-Target 'wu-download' 'Downloaded Windows Update files' 'system' @("$env:windir\SoftwareDistribution\Download") -Kind special -Safety admin -Why 'Update installers already applied'
    New-Target 'delivery-opt' 'Delivery Optimization cache' 'system' @("$env:windir\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache") -Kind special -Safety admin -Why 'Update pieces shared with other PCs'
    New-Target 'system-logs' 'Old Windows setup and CBS logs' 'system' @("$env:windir\Logs\CBS\*.cab", "$env:windir\Panther\*.log", "$env:windir\Logs\WindowsUpdate\*.etl") -Kind files -Safety admin -Why 'Old installation logs'
    New-Target 'windows-old' 'Previous Windows installation (Windows.old)' 'system' @("$env:SystemDrive\Windows.old") -Kind special -Safety admin -Why 'Lets you roll back a big Windows update; usually 10-30 GB. Removing it means no rollback'
    New-Target 'hibernation' 'Hibernation file (hiberfil.sys)' 'system' @() -Kind special -Safety review -Why 'Only needed for Hibernate and Fast Startup; turning it off removes it (powercfg -h on restores)'
    New-Target 'component-store' 'Windows component store cleanup (DISM)' 'system' @() -Kind special -Safety admin -Why 'Superseded Windows components; takes several minutes'
  )
}
