#!/usr/bin/env bash
# free-up-space scanner for macOS and Linux. READ-ONLY: never deletes, moves or changes anything.
# Usage: bash scan.sh [--quick] [--duplicates] [--min-mb 50] [--big-gb 1] [--root DIR]... [--all-volumes]
#   --quick        known caches + checks only (skips games, discovery and the big-file sweep)
#   --duplicates   also look for duplicate big files (>= 200 MB)
#   --min-mb N     hide known caches smaller than N MB (default 50)
#   --big-gb N     list personal files at least N GB (default 1)
#   --root DIR     folder to sweep for big files (repeatable; default: your home folder)
#   --all-volumes  also sweep mounted external/secondary volumes

DIR="$(cd "$(dirname "$0")" && pwd)"
. "$DIR/catalog.sh"
. "$DIR/common.sh"

QUICK=0; DUPES=0; MINMB=50; BIGGB=1; ROOTS=""; ALLVOL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --quick) QUICK=1 ;; --duplicates) DUPES=1 ;; --all-volumes) ALLVOL=1 ;;
    --min-mb) MINMB="$2"; shift ;; --big-gb) BIGGB="$2"; shift ;; --root) ROOTS="$ROOTS|$2"; shift ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done
[ "$FUS_OSNAME" = unknown ] && { echo "Unsupported OS: use scripts/windows/scan.ps1 on Windows."; exit 1; }
ROOTS="${ROOTS#|}"; [ -n "$ROOTS" ] || ROOTS="$HOME"
if [ "$ALLVOL" = 1 ]; then
  while IFS= read -r v; do case "$v" in /|/System/Volumes/Data|"$HOME"*) ;; *) ROOTS="$ROOTS|$v" ;; esac; done <<EOF
$(fus_volumes)
EOF
fi
mkdir -p "$FUS_STATE"
TMP="$(mktemp -d 2>/dev/null || mktemp -d -t fus)"; trap 'rm -rf "$TMP"' EXIT

special_kb() { # size for special/report targets; -1 = unknown
  case "$1" in
    tm-snapshots)    command -v tmutil >/dev/null 2>&1 && echo -1 || echo 0 ;;
    sim-unavailable) command -v xcrun >/dev/null 2>&1 && echo -1 || echo 0 ;;
    flatpak-unused)  command -v flatpak >/dev/null 2>&1 && echo -1 || echo 0 ;;
    journal-logs)
      journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[KMGT]' | head -n1 |
        awk '{n=$0+0; u=substr($0,length($0)); m=(u=="K")?1:(u=="M")?1024:(u=="G")?1048576:1073741824; printf "%d\n", n*m}' | grep . || { command -v journalctl >/dev/null 2>&1 && echo -1 || echo 0; } ;;
    snap-old)
      if command -v snap >/dev/null 2>&1; then
        t=0; for f in $(snap list --all 2>/dev/null | awk '/disabled/{print $1"_"$3".snap"}'); do k="$(fus_kb "/var/lib/snapd/snaps/$f")"; t=$((t + k)); done; echo "$t"
      else echo 0; fi ;;
    *) fus_paths_kb "$2" ;;
  esac
}

main() {
  echo "=== DISKS ($FUS_OSNAME) ==="
  { echo "/"; fus_volumes; } | awk '!seen[$0]++' | while IFS= read -r v; do
    df -Pk "$v" 2>/dev/null | awk -v v="$v" 'NR==2 && $2>0 { pct=100*$4/$2; low=(pct<10 || $4<15728640)?"  <-- LOW":"";
      printf "%-28s %8.1f GB free of %8.1f GB (%2.0f%% free)%s\n", v, $4/1048576, $2/1048576, pct, low }'
  done | awk '!seen[$0]++'

  # ---------- 1. known caches ----------
  : > "$TMP/rows"; : > "$TMP/covered"
  fus_catalog > "$TMP/catalog"
  while IFS=$'\037' read -r id name group kind safety procs paths why prevent flags; do
    if [ "$kind" = special ] || [ "$kind" = report ]; then kb="$(special_kb "$id" "$paths")"; else kb="$(fus_paths_kb "$paths")"; fi
    fus_expand "$paths" | while IFS= read -r p; do printf '%s\t%s\n' "$(fus_kb "$p")" "$p"; done >> "$TMP/covered"
    first="${paths%%|*}"; note=""
    if [ -L "$first" ]; then note="moved to $(cd "$first" 2>/dev/null && pwd -P)"; elif [ "$flags" = relocatable ]; then note="relocatable"; fi
    [ "$kind" = report ] && note="report only${note:+, $note}"
    running="$(fus_running "$procs")"
    printf '%s\037%s\037%s\037%s\037%s\037%s\037%s\n' "$kb" "$id" "$safety" "$group" "$running" "$note" "$name" >> "$TMP/rows"
  done < "$TMP/catalog"
  echo
  echo "=== KNOWN CACHES (Id is what clean.sh --ids takes) ==="
  printf '%8s  %-20s %-7s %-10s %-14s %-26s %s\n' GB Id Safety Group Running Notes Name
  sort -t$'\037' -k1,1nr "$TMP/rows" | awk -F'\037' -v min="$((MINMB * 1024))" '$1 < 0 || $1 >= min' |
    while IFS=$'\037' read -r kb id safety group running note name; do
      printf '%8s  %-20s %-7s %-10s %-14s %-26s %s\n' "$(fus_gb "$kb")" "$id" "$safety" "$group" "$running" "$note" "$name"
    done
  awk -F'\037' -v min="$((MINMB * 1024))" '($3=="safe"||$3=="regen") && $1>=min {t+=$1} END{printf "Safe + regen total: %.2f GB\n", t/1048576}' "$TMP/rows"

  # ---------- 2. checks ----------
  echo
  echo "=== CHECKS ==="
  # relocations: register symlinks made by hand, then verify all
  while IFS=$'\037' read -r id name group kind safety procs paths why prevent flags; do
    first="${paths%%|*}"
    if [ -L "$first" ] && ! fus_reloc_list | awk -F'\t' -v id="$id" '$1==id{f=1} END{exit !f}'; then
      fus_reloc_save "$id" "$first" "$(cd "$first" 2>/dev/null && pwd -P || readlink "$first")"
    fi
  done < "$TMP/catalog"
  fus_reloc_list | while IFS=$'\t' read -r id link target; do
    if [ -L "$link" ]; then
      if [ -d "$link/" ]; then echo "[ok]   $id is relocated: $link -> $target"
      else echo "[warn] $id: link points to $target, which is missing (disk unplugged?)"; fi
    elif [ -e "$link" ]; then echo "[warn] $id: relocation lost (an app update replaced the link). Fix: clean.sh --relocate $id --to \"$target\""; fi
  done
  if [ "$FUS_OSNAME" = macos ]; then
    n="$(tmutil listlocalsnapshots / 2>/dev/null | grep -c 'com.apple')"
    [ "${n:-0}" -gt 0 ] && echo "[info] Time Machine local snapshots: $n (macOS frees them automatically when space runs low; Id: tm-snapshots)"
    command -v spctl >/dev/null 2>&1 && { spctl --status 2>/dev/null | grep -q enabled && echo "[ok]   Gatekeeper is on" || echo "[WARN] Gatekeeper is off: apps from unknown developers can run"; }
    la="$(ls "$HOME/Library/LaunchAgents" 2>/dev/null | grep -v '^com\.apple\.' | tr '\n' ' ')"
    [ -n "$la" ] && echo "[info] Your login agents (things that start automatically; check you recognise them): $la"
    echo "[tip]  Apple menu > System Settings > General > Storage shows Apple's own recommendations (e.g. Optimize Storage, iCloud Drive)"
  else
    command -v journalctl >/dev/null 2>&1 && echo "[info] systemd journal: $(fus_gb "$(special_kb journal-logs)") GB (Id: journal-logs, needs sudo)"
    for m in apt-get dnf pacman zypper; do command -v $m >/dev/null 2>&1 && { echo "[info] package manager: $m"; break; }; done
  fi
  df -Pk "$HOME" | awk 'NR==2 && $2>0 && 100*$4/$2 < 10 {print "[WARN] Less than 10% free on the disk holding your home folder"}'

  [ "$QUICK" = 1 ] && return

  # ---------- 3. games ----------
  echo
  echo "=== INSTALLED STEAM GAMES (uninstall from Steam, never by deleting folders) ==="
  fus_steam_games > "$TMP/games"
  if [ -s "$TMP/games" ]; then
    printf '%8s  %-10s %-28s %s\n' GB LastPlayed Update Name
    sort -t$'\t' -k1,1nr "$TMP/games" | while IFS=$'\t' read -r kb lp staged upd name path; do
      u=""; [ "$staged" -gt 102400 ] && u="stuck/partial: $(fus_gb "$staged") GB staged"; [ -z "$u" ] && [ "$upd" = yes ] && u="pending"
      printf '%8s  %-10s %-28s %s\n' "$(fus_gb "$kb")" "$lp" "$u" "$name"
    done
  else echo "(none found)"; fi

  # ---------- 4. big app folders not in the catalog ----------
  echo
  echo "=== NOT IN CATALOG: big app folders (investigate before deciding) ==="
  if [ "$FUS_OSNAME" = macos ]; then aroots="$AS|$CACHES|$LIB/Containers|$LIB/Group Containers|$HOME/.cache|$LIB/Messages|$LIB/Mail"
  else aroots="$CACHE|$CFG|$DATA|$HOME/.var/app"; fi
  found=0
  OIFS="$IFS"; IFS='|'
  for r in $aroots; do
    IFS="$OIFS"
    [ -d "$r" ] || continue
    for d in "$r"/*/; do
      d="${d%/}"; [ -d "$d" ] && [ ! -L "$d" ] || continue
      kb="$(fus_kb "$d")"; [ "$kb" -ge 1048576 ] || continue
      cov="$(awk -F'\t' -v d="$d" 'index($2, d"/")==1 || $2==d {t+=$1} END{print t+0}' "$TMP/covered")"
      rest=$((kb - cov)); [ "$rest" -ge 1048576 ] || continue
      inside="$(for s in "$d"/*/; do s="${s%/}"; [ -d "$s" ] && printf '%s\t%s\n' "$(fus_kb "$s")" "$(basename "$s")"; done | sort -rn | head -n 3 | awk -F'\t' '{printf "%s%s %.2f", (NR>1?" | ":""), $2, $1/1048576}')"
      printf '%8s  %s   [%s]\n' "$(fus_gb "$rest")" "$d" "$inside"; found=1
    done
    IFS='|'
  done
  IFS="$OIFS"
  [ "$found" = 1 ] || echo "(none over 1 GB)"

  # ---------- 5. biggest folders in home ----------
  echo
  echo "=== BIGGEST FOLDERS IN YOUR HOME (app data and caches are covered above) ==="
  for d in "$HOME"/* "$HOME"/.[!.]*; do
    [ -d "$d" ] && [ ! -L "$d" ] || continue
    case "$(basename "$d")" in Library|.cache|.local|.config|.Trash|.var) continue ;; esac
    printf '%s\t%s\n' "$(fus_kb "$d")" "$d"
  done | sort -rn | head -n 15 | while IFS=$'\t' read -r kb d; do printf '%8s  %s\n' "$(fus_gb "$kb")" "$d"; done

  # ---------- 6. big files sweep ----------
  : > "$TMP/files"
  prune=""
  for x in "$HOME/Library" "$HOME/.cache" "$HOME/.local/share/Steam" "$HOME/.local/share/Trash" "$HOME/.Trash" "$HOME/.var" "$HOME/.steam"; do prune="$prune|$x"; done
  while IFS= read -r s; do [ -n "$s" ] && prune="$prune|$s/steamapps"; done <<EOF
$(fus_steam_libraries)
EOF
  OIFS="$IFS"; IFS='|'
  for r in $ROOTS; do
    IFS="$OIFS"
    [ -d "$r" ] || continue
    set -- ; IFS='|'; for x in ${prune#|}; do set -- "$@" -path "$x" -prune -o; done; IFS="$OIFS"
    find "$r" -xdev "$@" -type f -size +100M -print 2>/dev/null | while IFS= read -r f; do printf '%s\t%s\n' "$(fus_size_bytes "$f")" "$f"; done >> "$TMP/files"
    IFS='|'
  done
  IFS="$OIFS"

  echo
  echo "=== ARCHIVES ALREADY EXTRACTED (same content stored twice) ==="
  n=0
  while IFS=$'\t' read -r b f; do
    [ "$(fus_file_kind "$f")" = archive ] || continue
    t="$(fus_extracted_twin "$f")"; [ -n "$t" ] || continue
    printf '%8s  %s\n          extracted copy: %s\n' "$(fus_gb $((b / 1024)))" "$f" "$t"; n=1
  done < "$TMP/files"
  [ "$n" = 1 ] || echo "(none)"

  echo
  echo "=== INSTALLERS & DISK IMAGES IN Downloads/Desktop (usually removable once installed) ==="
  for x in "$HOME/Downloads" "$HOME/Desktop"; do
    [ -d "$x" ] && find "$x" -maxdepth 3 -type f \( -iname '*.dmg' -o -iname '*.pkg' -o -iname '*.iso' -o -iname '*.appimage' -o -iname '*.deb' -o -iname '*.rpm' -o -iname '*.exe' -o -iname '*.msi' \) -size +50M 2>/dev/null
  done | while IFS= read -r f; do printf '%8s  %s\n' "$(fus_gb $(( $(fus_size_bytes "$f") / 1024 )))" "$f"; done | sort -rn | head -n 20 | grep . || echo "(none)"

  echo
  echo "=== BIG FILES (user decides: disk images, VM disks, archives, videos, models) ==="
  minb="$(awk -v g="$BIGGB" 'BEGIN{printf "%d", g*1073741824}')"
  sort -t$'\t' -k1,1nr "$TMP/files" | while IFS=$'\t' read -r b f; do
    k="$(fus_file_kind "$f")"
    if [ "$b" -ge "$minb" ] || { [ "$b" -ge 314572800 ] && case "$k" in "disk image"|"virtual machine disk"|archive|installer) true ;; *) false ;; esac; }; then
      printf '%8s  %-22s %s\n' "$(fus_gb $((b / 1024)))" "$k" "$f"
    fi
  done | head -n 30 | grep . || echo "(none)"

  if [ "$DUPES" = 1 ]; then
    echo
    echo "=== DUPLICATE BIG FILES (same size + same sampled content; keep one) ==="
    awk -F'\t' '$1 >= 209715200 {c[$1]++; l[$1]=l[$1] $2 "\n"} END{for (s in c) if (c[s]>1) printf "%s", l[s]}' "$TMP/files" |
      while IFS= read -r f; do [ -n "$f" ] && printf '%s\t%s\t%s\n' "$(fus_size_bytes "$f")" "$(fus_quick_hash "$f")" "$f"; done |
      sort | awk -F'\t' '{k=$1"\t"$2; c[k]++; l[k]=l[k] "      " $3 "\n"} END{n=0; for (k in c) if (c[k]>1) {split(k,a,"\t"); printf "  %.2f GB x %d copies:\n%s", a[1]/1073741824, c[k], l[k]; n=1} if(!n) print "(none)"}'
  fi

  if [ -d "$HOME/Downloads" ]; then
    echo
    find "$HOME/Downloads" -type f -mtime +90 -exec du -k {} + 2>/dev/null | awk '{n++; t+=$1} END{printf "Downloads: %d files older than 90 days, %.2f GB (user files: list them, never bulk-delete)\n", n, t/1048576}'
  fi
}

main 2>/dev/null | tee "$FUS_STATE/last-scan.txt"
echo
echo "Saved: $FUS_STATE/last-scan.txt"
