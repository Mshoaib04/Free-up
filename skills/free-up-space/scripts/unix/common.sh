#!/usr/bin/env bash
# Shared helpers for scan.sh and clean.sh (macOS bash 3.2 and Linux bash compatible).

if [ "$FUS_OSNAME" = macos ]; then FUS_STATE="$HOME/Library/Application Support/free-up-space"
else FUS_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/free-up-space"; fi
FUS_RELOC="$FUS_STATE/relocations.tsv"

# Disk usage in KB of a path (real allocated blocks, so sparse torrent files count correctly).
# -H follows a symlink given on the command line (a relocated cache), but never symlinks inside it.
fus_kb() {
  [ -e "$1" ] || [ -L "$1" ] || { echo 0; return; }
  local v; v="$(du -skH "$1" 2>/dev/null | awk 'NR==1{print $1+0}')"; echo "${v:-0}"
}

fus_gb() { awk -v k="${1:-0}" 'BEGIN{ if (k < 0) print "?"; else printf "%.2f", k/1048576 }'; }

# Expand a '|'-separated path list (globs allowed) into existing paths, one per line, no duplicates.
fus_expand() {
  local list="$1" p m
  local IFS='|'
  for p in $list; do
    [ -n "$p" ] || continue
    case "$p" in
      *'*'*|*'?'*) IFS=$'\n'; for m in $(compgen -G "$p" 2>/dev/null); do [ -e "$m" ] && echo "$m"; done; IFS='|' ;;
      *) { [ -e "$p" ] || [ -L "$p" ]; } && echo "$p" ;;
    esac
  done | awk '!seen[$0]++'
}

fus_paths_kb() { # total KB of a '|' list
  local t=0 p k
  while IFS= read -r p; do [ -n "$p" ] || continue; k="$(fus_kb "$p")"; t=$((t + k)); done <<EOF
$(fus_expand "$1")
EOF
  echo "$t"
}

# Which of a comma-separated list of process names are running (prints them, comma-separated).
fus_running() {
  local names="$1" n out=""
  [ -n "$names" ] || return 0
  local IFS=','
  for n in $names; do
    [ -n "$n" ] || continue
    if command -v pgrep >/dev/null 2>&1; then
      pgrep -ix "$n" >/dev/null 2>&1 && out="$out,$n"
    else
      ps -A -o comm= 2>/dev/null | awk -F/ '{print $NF}' | grep -qix "$n" && out="$out,$n"
    fi
  done
  echo "${out#,}"
}

fus_is_root() { [ "$(id -u)" = 0 ]; }

fus_lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# Paths that must never be deleted as a whole.
fus_protected() {
  local p="${1%/}" x
  [ -z "$p" ] && return 0
  for x in / "$HOME" /System /usr /bin /sbin /etc /var /opt /Library /Applications /private /Users /home /root /boot /dev /proc /sys \
           "$HOME/Documents" "$HOME/Desktop" "$HOME/Downloads" "$HOME/Pictures" "$HOME/Movies" "$HOME/Music" "$HOME/Videos" \
           "$HOME/Public" "$HOME/Library" "$HOME/.config" "$HOME/.local" "$HOME/.local/share" "$HOME/.cache" "$HOME/.ssh" \
           "$HOME/Library/Application Support" "$HOME/Library/Caches"; do
    [ "$p" = "${x%/}" ] && return 0
  done
  return 1
}

# Mounted volumes worth showing (internal + external), one mount point per line.
fus_volumes() {
  if [ "$FUS_OSNAME" = macos ]; then
    echo /System/Volumes/Data; for v in /Volumes/*; do [ -d "$v" ] && echo "$v"; done
  else
    df -P -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | awk 'NR>1 && $6 !~ /^\/(boot|snap|run|dev|sys|proc)/ {print $6}'
  fi
}

fus_free_kb() { df -Pk "$1" 2>/dev/null | awk 'NR==2{print $4}'; }

fus_file_kind() {
  case "$(fus_lower "$1")" in
    *.dmg|*.iso|*.img)                     echo "disk image" ;;
    *.vdi|*.vmdk|*.vhd|*.vhdx|*.qcow2|*.utm|*.hdd|*.raw) echo "virtual machine disk" ;;
    *.zip|*.7z|*.rar|*.tar|*.tgz|*.tar.gz|*.gz|*.xz|*.bz2|*.zst) echo "archive" ;;
    *.pkg|*.appimage|*.deb|*.rpm|*.exe|*.msi|*.flatpakref) echo "installer" ;;
    *.mp4|*.mkv|*.avi|*.mov|*.m4v|*.webm|*.wmv|*.ts) echo "video" ;;
    *.gguf|*.safetensors|*.ckpt|*.pt|*.pth|*.onnx|*.bin) echo "model / data" ;;
    *.log|*.tmp|*.bak|*.old|*.dmp|*.core) echo "leftover (log/backup/dump)" ;;
    *) echo "other" ;;
  esac
}

fus_extracted_twin() { # archive path -> sibling folder that looks like its extracted copy
  local f="$1" dir base d n need lb ext
  dir="$(dirname "$f")"; base="$(basename "$f")"; lb="$(fus_lower "$base")"
  for ext in .tar.gz .tar.xz .tar.bz2 .tgz .zip .7z .rar .gz .xz .bz2 .zst .dmg; do
    case "$lb" in *"$ext") base="${base:0:$((${#base} - ${#ext}))}"; break ;; esac
  done
  [ -d "$dir/$base" ] && { echo "$dir/$base"; return; }
  need=${#base}; need=$((need * 6 / 10)); [ "$need" -gt 25 ] && need=25; [ "$need" -lt 8 ] && return
  for d in "$dir"/*/; do
    d="${d%/}"; [ -d "$d" ] || continue
    n="$(basename "$d")"
    [ "$(fus_lower "${n:0:$need}")" = "$(fus_lower "${base:0:$need}")" ] && { echo "$d"; return; }
  done
}

fus_size_bytes() { stat -f%z "$1" 2>/dev/null || stat -c%s "$1" 2>/dev/null || wc -c < "$1"; }

fus_quick_hash() { # first + last 4 MB
  { head -c 4194304 "$1"; tail -c 4194304 "$1"; } 2>/dev/null | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1
}

fus_reloc_list() { [ -f "$FUS_RELOC" ] && cat "$FUS_RELOC"; }
fus_reloc_save() { # id link target  (replaces any record for id)
  mkdir -p "$FUS_STATE"
  { fus_reloc_list | awk -F'\t' -v id="$1" '$1!=id'; printf '%s\t%s\t%s\n' "$1" "$2" "$3"; } > "$FUS_RELOC.tmp" && mv "$FUS_RELOC.tmp" "$FUS_RELOC"
}
fus_reloc_remove() { mkdir -p "$FUS_STATE"; fus_reloc_list | awk -F'\t' -v id="$1" '$1!=id' > "$FUS_RELOC.tmp"; mv "$FUS_RELOC.tmp" "$FUS_RELOC"; }

# Installed Steam games: prints "kb<TAB>lastplayed<TAB>stagedkb<TAB>needsupdate<TAB>name<TAB>path"
fus_steam_games() {
  local lib m name dir id lp flags staged
  while IFS= read -r lib; do
    [ -n "$lib" ] || continue
    for m in "$lib"/steamapps/appmanifest_*.acf; do
      [ -f "$m" ] || continue
      name="$(sed -n 's/^[[:space:]]*"name"[[:space:]]*"\(.*\)".*/\1/p' "$m" | head -n1)"
      dir="$(sed -n 's/^[[:space:]]*"installdir"[[:space:]]*"\(.*\)".*/\1/p' "$m" | head -n1)"
      id="$(sed -n 's/^[[:space:]]*"appid"[[:space:]]*"\([0-9]*\)".*/\1/p' "$m" | head -n1)"
      lp="$(sed -n 's/^[[:space:]]*"LastPlayed"[[:space:]]*"\([0-9]*\)".*/\1/p' "$m" | head -n1)"
      flags="$(sed -n 's/^[[:space:]]*"StateFlags"[[:space:]]*"\([0-9]*\)".*/\1/p' "$m" | head -n1)"
      case "$name" in Steamworks*|Proton*|"Steam Linux Runtime"*) continue ;; esac
      if [ -n "$lp" ] && [ "$lp" != 0 ]; then
        lp="$(date -r "$lp" +%Y-%m-%d 2>/dev/null || date -d "@$lp" +%Y-%m-%d 2>/dev/null)"
      else lp="?"; fi
      staged=0; [ -n "$id" ] && staged="$(fus_kb "$lib/steamapps/downloading/$id")"
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(fus_kb "$lib/steamapps/common/$dir")" "$lp" "$staged" "$([ "${flags:-4}" = 4 ] && echo no || echo yes)" "$name" "$lib/steamapps/common/$dir"
    done
  done <<EOF
$(fus_steam_libraries)
EOF
}
