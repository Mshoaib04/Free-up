#!/usr/bin/env bash
# free-up-space cleaner for macOS and Linux. Changes only what it is explicitly told to.
# Usage:
#   bash clean.sh --ids chrome-cache,xcode-derived           clear catalog targets
#   bash clean.sh --ids chrome-cache --dry-run                show what would be cleared, change nothing
#   bash clean.sh --path "/Users/me/Downloads/old.dmg" --path "/Volumes/Ext/vm.vdi"
#                                                             delete specific items found by the scan (user-confirmed)
#   bash clean.sh --relocate ollama-models --to "/Volumes/Ext/relocated/ollama-models" [--keep-contents]
#                                                             move a relocatable cache to another disk (symlink)
#   bash clean.sh --restore ollama-models                     undo a relocation (folder recreated empty)
# Safety:
#   - skips a target while its app is running (never kills apps)
#   - never follows symlinks while deleting (rm -rf removes a link, not what it points to)
#   - refuses /, home, system folders and top-level personal folders; refuses installed Steam game folders
#   - targets that need root are NOT run with sudo: the exact command is printed for the user to run themselves

DIR="$(cd "$(dirname "$0")" && pwd)"
. "$DIR/catalog.sh"
. "$DIR/common.sh"

IDS=""; DRY=0; RELOC=""; TO=""; KEEP=0; RESTORE=""; NPATHS=0
PATHS_FILE="$(mktemp 2>/dev/null || mktemp -t fus)"; trap 'rm -f "$PATHS_FILE"' EXIT
while [ $# -gt 0 ]; do
  case "$1" in
    --ids) IDS="$IDS,$2"; shift ;; --path) printf '%s\n' "$2" >> "$PATHS_FILE"; NPATHS=$((NPATHS + 1)); shift ;;
    --dry-run) DRY=1 ;; --relocate) RELOC="$2"; shift ;; --to) TO="$2"; shift ;; --keep-contents) KEEP=1 ;;
    --restore) RESTORE="$2"; shift ;; -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done
[ "$FUS_OSNAME" = unknown ] && { echo "Unsupported OS: use scripts/windows/clean.ps1 on Windows."; exit 1; }

# remember free space per volume touched, to report what was really freed
FREE_BEFORE_HOME="$(fus_free_kb "$HOME")"
TOTAL=0
say() { if [ "$DRY" = 1 ]; then echo "[dry-run] $*"; else echo "[done] $*"; fi; }

rm_entry() { # delete one file/dir/link; never follows links
  [ "$DRY" = 1 ] && return 0
  rm -rf -- "$1" 2>/dev/null
}

clear_contents() { # delete everything inside a folder (folder itself stays)
  local p="$1" c
  for c in "$p"/* "$p"/.[!.]* "$p"/..?*; do
    { [ -e "$c" ] || [ -L "$c" ]; } || continue
    fus_protected "$c" && { echo "[skip] protected: $c"; continue; }
    rm_entry "$c"
  done
}

special() { # id -> run or print the command for special targets
  case "$1" in
    trash)
      if [ "$FUS_OSNAME" = macos ]; then clear_contents "$HOME/.Trash"
      else clear_contents "${XDG_DATA_HOME:-$HOME/.local/share}/Trash/files"; clear_contents "${XDG_DATA_HOME:-$HOME/.local/share}/Trash/info"; fi ;;
    sim-unavailable) [ "$DRY" = 1 ] || xcrun simctl delete unavailable 2>/dev/null ;;
    flatpak-unused)  [ "$DRY" = 1 ] || flatpak uninstall --unused --user -y --noninteractive 2>/dev/null ;;
    tm-snapshots)    echo "  run yourself:  sudo tmutil thinlocalsnapshots / 999999999999 4" ; return 3 ;;
    journal-logs)    echo "  run yourself:  sudo journalctl --vacuum-time=2weeks" ; return 3 ;;
    snap-old)        echo "  run yourself:  snap list --all | awk '/disabled/{print \$1, \$3}' | while read n r; do sudo snap remove \"\$n\" --revision=\"\$r\"; done" ; return 3 ;;
    pkg-cache)
      if command -v apt-get >/dev/null 2>&1; then c="sudo apt-get clean"
      elif command -v dnf >/dev/null 2>&1; then c="sudo dnf clean packages"
      elif command -v pacman >/dev/null 2>&1; then c="sudo paccache -rk2   (or: sudo pacman -Sc)"
      elif command -v zypper >/dev/null 2>&1; then c="sudo zypper clean"
      else c="(no known package manager found)"; fi
      echo "  run yourself:  $c"; return 3 ;;
  esac
}

# ================= relocate =================
if [ -n "$RELOC" ]; then
  fus_target "$RELOC" || { echo "Unknown id '$RELOC'"; exit 1; }
  [ "$T_FLAGS" = relocatable ] || { echo "$T_NAME is not marked relocatable (moving it could break the app)."; exit 1; }
  link="${T_PATHS%%|*}"
  r="$(fus_running "$T_PROCS")"; [ -n "$r" ] && { echo "Close $r first, then run again."; exit 1; }
  [ -L "$link" ] && { echo "Already relocated: $link -> $(readlink "$link")"; exit 0; }
  if [ -z "$TO" ]; then
    ex="/mnt/data/relocated/$RELOC"; [ "$FUS_OSNAME" = macos ] && ex="/Volumes/External/relocated/$RELOC"
    echo "Give a destination with --to, on another disk, e.g. --to \"$ex\""; exit 1
  fi
  mkdir -p "$TO" 2>/dev/null || { echo "Cannot create $TO"; exit 1; }
  TO="$(cd "$TO" && pwd -P)"
  pdev="$(df -P "$(dirname "$link")" 2>/dev/null | awk 'NR==2{print $1}')"; tdev="$(df -P "$TO" | awk 'NR==2{print $1}')"
  [ "$pdev" = "$tdev" ] && { echo "Destination is on the same disk as $link: pick another disk."; [ -z "$(ls -A "$TO")" ] && rmdir "$TO"; exit 1; }
  cur="$(fus_kb "$link")"
  if [ "$DRY" = 1 ]; then echo "Would $([ $KEEP = 1 ] && echo move || echo delete) $(fus_gb "$cur") GB in $link, then link $link -> $TO"; exit 0; fi
  if [ -e "$link" ]; then
    [ "$KEEP" = 1 ] && { cp -R "$link"/. "$TO"/ 2>/dev/null || { echo "Copy failed; nothing changed."; exit 1; }; }
    rm -rf -- "$link"
  else mkdir -p "$(dirname "$link")"; fi
  ln -s "$TO" "$link" && [ -L "$link" ] || { echo "FAILED to create the link."; exit 1; }
  fus_reloc_save "$RELOC" "$link" "$TO"
  echo "Relocated $T_NAME: $link -> $TO ($(fus_gb "$cur") GB $([ $KEEP = 1 ] && echo moved || echo cleared))"
  [ -z "$IDS" ] && [ "$NPATHS" = 0 ] && exit 0
fi

# ================= restore =================
if [ -n "$RESTORE" ]; then
  link="$(fus_reloc_list | awk -F'\t' -v id="$RESTORE" '$1==id{print $2}' | head -n1)"
  [ -z "$link" ] && fus_target "$RESTORE" && link="${T_PATHS%%|*}"
  [ -n "$link" ] || { echo "Unknown id '$RESTORE'"; exit 1; }
  [ -L "$link" ] || { echo "$link is not relocated."; exit 0; }
  target="$(readlink "$link")"
  if [ "$DRY" = 1 ]; then echo "Would unlink $link (data stays in $target) and recreate an empty folder."; exit 0; fi
  rm -f -- "$link" && mkdir -p "$link"
  fus_reloc_remove "$RESTORE"
  echo "Restored $link as a normal folder. The old cache is still in $target - delete it if you don't need it."
  [ -z "$IDS" ] && [ "$NPATHS" = 0 ] && exit 0
fi

# ================= specific paths =================
STEAMLIBS="$(fus_steam_libraries)"
while IFS= read -r p; do
  [ -n "$p" ] || continue
  case "$p" in /*) ;; *) p="$PWD/$p" ;; esac
  p="${p%/}"
  { [ -e "$p" ] || [ -L "$p" ]; } || { echo "[skip] not found: $p"; continue; }
  fus_protected "$p" && { echo "[skip] protected path: $p"; continue; }
  case "$p" in /System/*|/usr/*|/bin/*|/sbin/*|/etc/*|/Library/*|/private/*|/boot/*|/var/lib/*|/opt/*|/Applications/*)
    echo "[skip] $p is a system/app location: uninstall the app properly instead"; continue ;; esac
  isgame=0
  while IFS= read -r s; do [ -n "$s" ] || continue; case "$p/" in "$s/steamapps/"*) isgame=1 ;; esac; done <<EOF
$STEAMLIBS
EOF
  [ "$isgame" = 1 ] && { echo "[skip] $p belongs to Steam: uninstall/clean it from Steam"; continue; }
  kb="$(fus_kb "$p")"
  if [ -L "$p" ]; then rm_entry "$p"; else rm_entry "$p"; fi
  if [ "$DRY" = 0 ] && { [ -e "$p" ] || [ -L "$p" ]; }; then echo "[partial] $p (some files could not be removed)"; else say "$p: $(fus_gb "$kb") GB"; fi
  TOTAL=$((TOTAL + kb))
done < "$PATHS_FILE"

# ================= catalog targets =================
OIFS="$IFS"; IFS=','
for id in ${IDS#,}; do
  IFS="$OIFS"
  id="$(echo "$id" | tr -d ' ')"; [ -n "$id" ] || { IFS=','; continue; }
  if ! fus_target "$id"; then echo "[skip] unknown id '$id'"; IFS=','; continue; fi
  r="$(fus_running "$T_PROCS")"
  if [ -n "$r" ]; then echo "[skip] $T_NAME: close $r first"; IFS=','; continue; fi
  if [ "$T_KIND" = report ]; then echo "[skip] $T_NAME is report-only: $T_WHY"; IFS=','; continue; fi
  before="$(fus_paths_kb "$T_PATHS")"
  if [ "$T_KIND" = special ]; then
    special "$id"; rc=$?
    if [ "$rc" = 3 ]; then echo "[needs you] $T_NAME needs administrator rights (command above)"; IFS=','; continue; fi
  else
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      case "$T_KIND" in
        contents) clear_contents "$p" ;;
        dir|files) fus_protected "$p" && { echo "[skip] protected: $p"; continue; }; rm_entry "$p" ;;
      esac
    done <<EOF
$(fus_expand "$T_PATHS")
EOF
  fi
  after="$before"; [ "$DRY" = 0 ] && after="$(fus_paths_kb "$T_PATHS")"
  freed=$((before - after)); [ "$DRY" = 1 ] && freed="$before"; [ "$freed" -lt 0 ] && freed=0
  extra=""; [ "$DRY" = 0 ] && [ "$after" -gt 51200 ] && extra=" ($(fus_gb "$after") GB left - files in use or protected)"
  first="${T_PATHS%%|*}"; [ -L "$first" ] && extra="$extra (on $(readlink "$first"))"
  say "$T_NAME: $(fus_gb "$freed") GB$extra"
  TOTAL=$((TOTAL + freed))
  IFS=','
done
IFS="$OIFS"

if [ -n "$IDS" ] || [ "$NPATHS" -gt 0 ]; then
  echo
  echo "$([ "$DRY" = 1 ] && echo 'Would free' || echo 'Freed') $(fus_gb "$TOTAL") GB"
  now="$(fus_free_kb "$HOME")"
  [ -n "$FREE_BEFORE_HOME" ] && [ -n "$now" ] && awk -v a="$FREE_BEFORE_HOME" -v b="$now" 'BEGIN{d=b-a; printf "Home disk: %.1f GB free", b/1048576; if (d>51200||d<-51200) printf " (%+.1f GB actually freed)", d/1048576; print ""}'
fi
