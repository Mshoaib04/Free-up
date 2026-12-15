#!/usr/bin/env bash
# Catalog of known space hogs on macOS and Linux. Sourced by scan.sh and clean.sh (bash 3.2+ compatible).
# Every path is built from $HOME / XDG variables or discovered; paths that don't exist are ignored.
#
# fus_catalog prints one record per line, fields separated by \037 (unit separator):
#   id  name  group  kind  safety  procs  paths  why  prevent  flags
#   kind    contents (delete what is inside, keep folder) | dir (delete folder) | files (each path is a file glob)
#           special (custom handler in clean.sh) | report (scan only, never deleted by the script)
#   safety  safe | regen (app rebuilds/re-downloads it) | review (ask user) | admin (needs sudo/root)
#   procs   comma-separated process names that must not be running while cleaning
#   paths   '|'-separated paths, globs allowed
#   flags   relocatable (first path can be moved to another disk with clean.sh --relocate)

fus_os() {
  if [ -n "$FUS_OS" ]; then echo "$FUS_OS"; return; fi
  case "$(uname -s)" in Darwin) echo macos ;; Linux) echo linux ;; *) echo unknown ;; esac
}

FUS_OSNAME="$(fus_os)"
H="$HOME"
if [ "$FUS_OSNAME" = macos ]; then
  LIB="$H/Library"; CACHES="$LIB/Caches"; AS="$LIB/Application Support"; LOGS="$LIB/Logs"
  CFG="$AS"; DATA="$AS"; CACHE="$CACHES"
else
  CACHE="${XDG_CACHE_HOME:-$H/.cache}"; CFG="${XDG_CONFIG_HOME:-$H/.config}"; DATA="${XDG_DATA_HOME:-$H/.local/share}"
fi

fus_steam_libraries() {
  local roots root vdf p
  if [ "$FUS_OSNAME" = macos ]; then roots="$AS/Steam"
  else roots="$DATA/Steam|$H/.steam/steam|$H/.var/app/com.valvesoftware.Steam/.local/share/Steam"; fi
  {
    local IFS='|'
    for root in $roots; do
      [ -d "$root/steamapps" ] || continue
      echo "$root"
      vdf="$root/steamapps/libraryfolders.vdf"
      [ -f "$vdf" ] && sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)".*/\1/p' "$vdf"
    done
  } | while IFS= read -r p; do
    [ -d "$p/steamapps" ] && (cd "$p" 2>/dev/null && pwd -P)
  done | awk '!seen[$0]++'
}

_t() { # id name group kind safety procs paths why prevent flags
  printf '%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\n' "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "${10}"
}

fus_catalog() {
  local steam s steamdl="" steamsh="" steamhtml
  steam="$(fus_steam_libraries)"
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    steamdl="$steamdl|$s/steamapps/downloading|$s/steamapps/temp"
    steamsh="$steamsh|$s/steamapps/shadercache"
  done <<EOF
$steam
EOF
  steamdl="${steamdl#|}"; steamsh="${steamsh#|}"

  if [ "$FUS_OSNAME" = macos ]; then
    steamhtml="$AS/Steam/config/htmlcache"
    # ---------- streaming ----------
    _t nuvio-cache   "Nuvio video cache"        streaming contents safe  "Nuvio"   "$AS/Nuvio/Cache|$CACHES/Nuvio" "Copies of every video streamed in Nuvio" "No size setting: relocate it and clear it every few months" relocatable
    _t stremio-cache "Stremio streaming cache"  streaming contents safe  "stremio,Stremio" "$AS/stremio-server/stremio-cache|$AS/stremio/stremio-server/stremio-cache" "Video chunks from streams" "Stremio Settings > Streaming > Caching size" relocatable
    _t popcorn-cache "Popcorn Time cache"       streaming contents safe  "Popcorn-Time" "$TMPDIR/Popcorn-Time|$CACHES/Popcorn-Time" "Video chunks from streams" "" ""
    # ---------- games ----------
    _t minecraft-logs "Minecraft logs and crash reports" games contents safe "java" "$AS/minecraft/logs|$AS/minecraft/crash-reports" "Old logs (worlds untouched)" "" ""
    _t roblox-logs   "Roblox logs"              games contents safe  "RobloxPlayer,RobloxStudio" "$LOGS/Roblox" "Old logs" "" ""
    # ---------- apps ----------
    _t discord-cache "Discord cache"            apps contents safe "Discord" "$AS/discord/Cache|$AS/discord/Code Cache|$AS/discord/GPUCache" "Media Discord already showed you" "" ""
    _t spotify-cache "Spotify cache"            apps contents safe "Spotify" "$CACHES/com.spotify.client|$AS/Spotify/PersistentCache" "Streamed song cache (offline downloads are separate)" "Spotify Settings > Storage: lower the cache limit" ""
    _t slack-cache   "Slack cache"              apps contents safe "Slack" "$AS/Slack/Cache|$AS/Slack/Code Cache|$AS/Slack/Service Worker/CacheStorage|$LIB/Containers/com.tinyspeck.slackmacgap/Data/Library/Application Support/Slack/Cache" "Web cache" "" ""
    _t teams-cache   "Microsoft Teams cache"    apps contents safe "MSTeams,Microsoft Teams" "$LIB/Containers/com.microsoft.teams2/Data/Library/Caches|$AS/Microsoft/Teams/Cache" "Web cache" "" ""
    _t zoom-logs     "Zoom logs"                apps contents safe "zoom.us" "$LOGS/zoom.us|$AS/zoom.us/logs" "Meeting app logs" "" ""
    _t vscode-cache  "VS Code caches and logs"  apps contents safe "Code,Electron" "$AS/Code/Cache|$AS/Code/CachedData|$AS/Code/CachedExtensionVSIXs|$AS/Code/Code Cache|$AS/Code/logs" "Old extension packages and editor caches" "" ""
    # ---------- browsers (cache only) ----------
    _t chrome-cache  "Chrome cache"   browsers contents safe "Google Chrome" "$CACHES/Google/Chrome" "Web page cache only" "" ""
    _t brave-cache   "Brave cache"    browsers contents safe "Brave Browser" "$CACHES/BraveSoftware" "Web page cache only" "" ""
    _t edge-cache    "Edge cache"     browsers contents safe "Microsoft Edge" "$CACHES/Microsoft Edge" "Web page cache only" "" ""
    _t firefox-cache "Firefox cache"  browsers contents safe "firefox" "$CACHES/Firefox/Profiles/*/cache2" "Web page cache only" "" ""
    _t safari-cache  "Safari cache"   browsers contents safe "Safari" "$CACHES/com.apple.Safari" "Web page cache only (may need Full Disk Access)" "" ""
    # ---------- developer ----------
    _t xcode-derived "Xcode DerivedData"            dev contents regen  "Xcode" "$LIB/Developer/Xcode/DerivedData" "Build products; Xcode rebuilds them" "" ""
    _t xcode-devsup  "Xcode device support files"   dev contents regen  "Xcode" "$LIB/Developer/Xcode/iOS DeviceSupport|$LIB/Developer/Xcode/watchOS DeviceSupport|$LIB/Developer/Xcode/tvOS DeviceSupport" "Symbols per iOS version; re-copied when a device connects" "" ""
    _t xcode-archives "Xcode archives"              dev contents review "Xcode" "$LIB/Developer/Xcode/Archives" "Old app builds; keep ones you may need to re-submit or symbolicate" "" ""
    _t sim-caches    "Simulator caches"             dev contents regen  "Simulator" "$LIB/Developer/CoreSimulator/Caches" "Simulator dyld caches" "" ""
    _t sim-unavailable "Unavailable simulators"     dev special  review "Simulator" "" "Simulators for SDKs that are no longer installed (xcrun simctl delete unavailable)" "" ""
    _t homebrew-cache "Homebrew download cache"     dev contents safe   "brew" "$CACHES/Homebrew" "Downloaded bottles" "Run brew cleanup now and then" ""
    _t cocoapods-cache "CocoaPods cache"            dev contents review "pod" "$CACHES/CocoaPods" "Downloaded pods" "" ""
    _t npm-cache     "npm cache"        dev contents review "node" "$H/.npm/_cacache" "Downloaded npm packages" "npm cache clean --force" ""
    _t yarn-pnpm     "Yarn / pnpm stores" dev contents review "node" "$CACHES/Yarn|$LIB/pnpm/store" "Downloaded JS packages" "" ""
    _t pip-cache     "pip cache"        dev contents review "" "$CACHES/pip" "Downloaded Python packages" "pip cache purge" ""
    _t go-cache      "Go build/module cache" dev contents review "go" "$CACHES/go-build|$H/go/pkg/mod/cache/download" "Build cache and downloaded modules" "go clean -cache -modcache" ""
    _t playwright    "Playwright browsers" dev contents review "" "$CACHES/ms-playwright" "Test browsers; reinstall with playwright install" "" ""
    _t jetbrains-cache "JetBrains IDE caches" dev contents regen "idea,pycharm,webstorm,goland,clion,rider" "$CACHES/JetBrains" "Index caches; rebuilt on next open" "" ""
    # ---------- creative ----------
    _t adobe-media-cache "Adobe media cache" creative contents regen "Adobe Premiere Pro,After Effects,Adobe Media Encoder" "$AS/Adobe/Common/Media Cache Files|$AS/Adobe/Common/Media Cache|$AS/Adobe/Common/Peak Files" "Conformed audio/video previews" "Premiere > Settings > Media Cache: enable auto-delete" ""
    # ---------- system ----------
    _t user-logs     "Your app logs"          system contents safe   "" "$LOGS" "Log files and crash reports apps keep forever" "" ""
    _t mail-downloads "Mail attachments cache" system contents review "Mail" "$LIB/Containers/com.apple.mail/Data/Library/Mail Downloads" "Attachments you opened from Mail (still in the emails)" "" ""
    _t ios-backups   "iPhone/iPad backups"    system contents review "Finder,iTunes" "$AS/MobileSync/Backup" "Old device backups: keep the latest of each device; manage in Finder > device > Manage Backups" "" ""
    _t macos-installers "Old macOS installers" system dir review "" "/Applications/Install macOS*.app" "Full OS installers (12+ GB each) left after upgrading" "" ""
    _t trash         "Trash"                  system special review  "" "$H/.Trash" "Files you deleted earlier" "" ""
    _t tm-snapshots  "Time Machine local snapshots" system special admin "" "" "Hourly snapshots kept on the internal disk; macOS removes them when space is needed" "" ""
    _t docker-data   "Docker disk image"      system report review "Docker,com.docker.backend" "$LIB/Containers/com.docker.docker/Data/vms/0/data/Docker.raw" "Docker's VM disk; shrink with docker system prune (removes stopped containers/unused images)" "" ""
  else
    steamhtml="$DATA/Steam/config/htmlcache"
    _t nuvio-cache   "Nuvio video cache"        streaming contents safe  "Nuvio,nuvio" "$DATA/Nuvio/Cache|$CACHE/Nuvio" "Copies of every video streamed in Nuvio" "No size setting: relocate it and clear it every few months" relocatable
    _t stremio-cache "Stremio streaming cache"  streaming contents safe  "stremio" "$H/.stremio-server/stremio-cache|$H/.var/app/com.stremio.Stremio/.stremio-server/stremio-cache" "Video chunks from streams" "Stremio Settings > Streaming > Caching size" relocatable
    _t popcorn-cache "Popcorn Time cache"       streaming contents safe  "Popcorn-Time" "/tmp/Popcorn-Time|$CACHE/Popcorn-Time" "Video chunks from streams" "" ""
    # ---------- GPU ----------
    _t nvidia-shader "NVIDIA shader cache"      gpu contents regen "" "$CACHE/nvidia/GLCache|$H/.nv/GLCache|$H/.nv/ComputeCache" "Compiled shaders; rebuilt on next launch (brief stutter)" "" ""
    _t mesa-shader   "Mesa (AMD/Intel) shader cache" gpu contents regen "" "$CACHE/mesa_shader_cache|$CACHE/mesa_shader_cache_db|$CACHE/radv_builtin_shaders64" "Compiled shaders; rebuilt on next launch" "" ""
    # ---------- games ----------
    _t minecraft-logs "Minecraft logs and crash reports" games contents safe "java" "$H/.minecraft/logs|$H/.minecraft/crash-reports" "Old logs (worlds untouched)" "" ""
    _t lutris-cache  "Lutris / Heroic caches"   games contents safe "lutris,heroic" "$CACHE/lutris|$CFG/heroic/logs|$CFG/heroic/Cache" "Installer downloads and logs" "" ""
    # ---------- apps ----------
    _t discord-cache "Discord cache"            apps contents safe "Discord,discord" "$CFG/discord/Cache|$CFG/discord/Code Cache|$CFG/discord/GPUCache|$H/.var/app/com.discordapp.Discord/config/discord/Cache" "Media Discord already showed you" "" ""
    _t spotify-cache "Spotify cache"            apps contents safe "spotify" "$CACHE/spotify|$H/.var/app/com.spotify.Client/cache/spotify" "Streamed song cache" "Spotify Settings > Storage: lower the cache limit" ""
    _t telegram-cache "Telegram media cache"    apps contents regen "telegram-desktop,Telegram" "$DATA/TelegramDesktop/tdata/user_data|$H/.var/app/org.telegram.desktop/data/TelegramDesktop/tdata/user_data" "Downloaded media; re-downloads when you open a chat" "Telegram Settings > Advanced > storage limit" ""
    _t slack-cache   "Slack cache"              apps contents safe "slack" "$CFG/Slack/Cache|$CFG/Slack/Code Cache|$CFG/Slack/Service Worker/CacheStorage" "Web cache" "" ""
    _t zoom-logs     "Zoom logs"                apps contents safe "zoom" "$H/.zoom/logs" "Meeting app logs" "" ""
    _t vscode-cache  "VS Code caches and logs"  apps contents safe "code" "$CFG/Code/Cache|$CFG/Code/CachedData|$CFG/Code/CachedExtensionVSIXs|$CFG/Code/Code Cache|$CFG/Code/logs" "Old extension packages and editor caches" "" ""
    # ---------- browsers ----------
    _t chrome-cache  "Chrome / Chromium cache"  browsers contents safe "chrome,chromium" "$CACHE/google-chrome|$CACHE/chromium" "Web page cache only" "" ""
    _t brave-cache   "Brave cache"              browsers contents safe "brave" "$CACHE/BraveSoftware" "Web page cache only" "" ""
    _t edge-cache    "Edge cache"               browsers contents safe "msedge" "$CACHE/microsoft-edge" "Web page cache only" "" ""
    _t firefox-cache "Firefox cache"            browsers contents safe "firefox" "$CACHE/mozilla/firefox/*/cache2|$H/.var/app/org.mozilla.firefox/cache/mozilla/firefox/*/cache2" "Web page cache only" "" ""
    # ---------- developer ----------
    _t npm-cache     "npm cache"            dev contents review "node" "$H/.npm/_cacache" "Downloaded npm packages" "npm cache clean --force" ""
    _t yarn-pnpm     "Yarn / pnpm stores"   dev contents review "node" "$CACHE/yarn|$DATA/pnpm/store" "Downloaded JS packages" "" ""
    _t pip-cache     "pip cache"            dev contents review "" "$CACHE/pip" "Downloaded Python packages" "pip cache purge" ""
    _t go-cache      "Go build/module cache" dev contents review "go" "$CACHE/go-build|$H/go/pkg/mod/cache/download" "Build cache and downloaded modules" "go clean -cache -modcache" ""
    _t playwright    "Playwright browsers"  dev contents review "" "$CACHE/ms-playwright" "Test browsers; reinstall with playwright install" "" ""
    _t jetbrains-cache "JetBrains IDE caches" dev contents regen "idea,pycharm,webstorm,goland,clion,rider" "$CACHE/JetBrains" "Index caches; rebuilt on next open" "" ""
    _t homebrew-cache "Homebrew (Linuxbrew) cache" dev contents safe "brew" "$CACHE/Homebrew" "Downloaded bottles" "brew cleanup" ""
    # ---------- system ----------
    _t thumbnails    "Thumbnail cache"      system contents regen "" "$CACHE/thumbnails" "File manager previews; rebuilt when needed" "" ""
    _t trash         "Trash"                system special review "" "$DATA/Trash/files|$DATA/Trash/info" "Files you deleted earlier" "" ""
    _t journal-logs  "systemd journal logs" system special admin "" "" "System logs; keep the last 2 weeks" "sudo journalctl --vacuum-time=2weeks (or set SystemMaxUse= in journald.conf)" ""
    _t pkg-cache     "Package manager cache (apt/dnf/pacman/zypper)" system special admin "" "/var/cache/apt/archives|/var/cache/pacman/pkg|/var/cache/dnf|/var/cache/zypp/packages" "Downloaded package files already installed" "pacman: install pacman-contrib and enable paccache.timer" ""
    _t snap-old      "Old snap revisions"   system special admin "" "/var/lib/snapd/snaps" "Disabled previous snap versions" "sudo snap set system refresh.retain=2" ""
    _t flatpak-unused "Unused Flatpak runtimes" system special review "" "" "Runtimes no app uses any more (flatpak uninstall --unused)" "" ""
    _t docker-data   "Docker data"          system report review "dockerd" "/var/lib/docker" "Images/containers/volumes; shrink with docker system prune (removes stopped containers/unused images)" "" ""
  fi

  # ---------- shared (same layout on both) ----------
  _t steam-downloading "Steam unfinished downloads/updates" games contents review "steam,steam_osx" "$steamdl" "Staged updates. If Steam isn't downloading they are stuck: resume or cancel in Steam > Downloads first; deleting restarts the update" "" ""
  _t steam-shader  "Steam shader pre-cache" games contents regen "steam,steam_osx" "$steamsh" "Per-game shader downloads" "" ""
  _t steam-htmlcache "Steam web cache"    games contents safe "steam,steam_osx,steamwebhelper" "$steamhtml" "Steam store/browser cache" "" ""
  _t gradle-cache  "Gradle cache"         dev contents review "java" "$H/.gradle/caches" "Downloaded Gradle dependencies" "Set GRADLE_USER_HOME to another disk" ""
  _t maven-repo    "Maven local repository" dev contents review "java" "$H/.m2/repository" "Downloaded Maven dependencies" "" ""
  _t cargo-cache   "Rust cargo cache"     dev contents review "cargo" "$H/.cargo/registry/cache|$H/.cargo/git/db" "Downloaded crates" "" ""
  _t conda-pkgs    "Conda package cache"  dev contents review "conda,python" "$H/anaconda3/pkgs|$H/miniconda3/pkgs|$H/miniforge3/pkgs" "Downloaded conda packages" "conda clean --all" ""
  _t hf-cache      "Hugging Face model cache" ai contents review "" "$H/.cache/huggingface/hub" "Downloaded AI models; re-downloaded when used" "Set HF_HOME to another disk" relocatable
  _t ollama-models "Ollama models"        ai contents review "ollama" "$H/.ollama/models" "Local AI models (ollama rm <model> removes one)" "Set OLLAMA_MODELS to another disk" relocatable
  _t lmstudio-models "LM Studio models"   ai contents review "LM Studio,lm-studio" "$H/.lmstudio/models|$H/.cache/lm-studio/models" "Local AI models" "" ""
}

# One record by id: sets T_ID T_NAME T_GROUP T_KIND T_SAFETY T_PROCS T_PATHS T_WHY T_PREVENT T_FLAGS. Returns 1 if unknown.
fus_target() {
  local line
  line="$(fus_catalog | awk -F'\037' -v id="$1" '$1==id' | head -n 1)"
  [ -n "$line" ] || return 1
  IFS=$'\037' read -r T_ID T_NAME T_GROUP T_KIND T_SAFETY T_PROCS T_PATHS T_WHY T_PREVENT T_FLAGS <<EOF
$line
EOF
}
