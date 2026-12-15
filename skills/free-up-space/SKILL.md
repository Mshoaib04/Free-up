---
name: free-up-space
description: Find out what is filling up a computer's disks and free space safely, on Windows, macOS or Linux. Use when the user says their disk, drive, C: drive, Mac or laptop storage is full or low, asks what is taking up space, wants to clear caches (streaming apps, GPU shader caches, games and launchers, browsers, chat apps, Xcode, Homebrew, developer and AI model caches, temp files, Windows Update, package manager caches, logs), wants to find leftover installers, disk images, VM disks, duplicate files or games they no longer play, wants to move a growing cache to another disk, or types /free-up-space (optionally with a drive or folder, e.g. "/free-up-space d drive"). Scans read-only first, explains every item, asks before deleting anything, and sets up prevention so the disk doesn't fill up again.
---

# Free up space

Works on **Windows 10/11**, **macOS** and **Linux**. Claude has to run on the computer being cleaned and be able to use a shell (Claude Code: desktop app or CLI). In a cloud sandbox such as claude.ai chat, the scripts can't see the user's disks. There, don't run them: say so, and give the manual steps at the end of this file instead.

## 1. Pick the scripts for this OS
Check the platform from your environment, or run `uname -s`; on Windows that command fails or prints MINGW/MSYS.

| OS | Scan (read-only) | Clean |
|---|---|---|
| Windows | `powershell -NoProfile -ExecutionPolicy Bypass -File "<skill dir>/scripts/windows/scan.ps1"` | `... scripts/windows/clean.ps1 -Ids a,b` |
| macOS / Linux | `bash "<skill dir>/scripts/unix/scan.sh"` | `bash "<skill dir>/scripts/unix/clean.sh" --ids a,b` |

`<skill dir>` is this skill's base directory. Both versions have the same features; only the flag spelling differs:

| What | Windows | macOS / Linux |
|---|---|---|
| Only some drives or folders | `-Drives C,D` | `--root DIR` (repeatable), `--all-volumes` |
| Fast check (catalog + health checks) | `-Quick` | `--quick` |
| Duplicate files | `-Duplicates` | `--duplicates` |
| Big-file threshold / hide small items | `-BigFileGB 2` / `-MinMB 200` | `--big-gb 2` / `--min-mb 200` |
| Clear catalog targets | `-Ids a,b` | `--ids a,b` |
| Delete specific items the user confirmed | `-Path "x","y"` | `--path x --path y` |
| Preview without changing anything | `-DryRun` | `--dry-run` |
| Move a growing cache to another disk | `-Relocate <id> -To <dir> [-KeepContents]` | `--relocate <id> --to <dir> [--keep-contents]` |
| Undo a move | `-Restore <id>` | `--restore <id>` |

A full scan can take 1–15 minutes, depending on the size of the disks. Use a long timeout, or run the scan in the background.

The catalogs (`scripts/windows/catalog.ps1` and `scripts/unix/catalog.sh`) list the known space hogs for each OS. Each entry has:
- **Id**
- **Safety**: `safe`, `regen`, `review` or `admin`
- **the apps that must be closed** before it is cleaned
- **Why**: what it is
- **Prevent**: how to stop it growing back

The scripts also find Steam libraries and browser profiles on their own.

## 2. Workflow
1. **Scan.** Tell the user in one line that you're scanning, read-only. If they named a drive or folder, pass it to the scan. Read the whole output.
2. **Lead with what matters:**
   - any disk marked `LOW`
   - any `[WARN]` or `[warn]` line: security protection off, threats found, a relocation that was lost
   - the biggest wins
3. **Report** in one table, biggest first, with columns for size, what it is, whether it's safe, and what happens if it's removed. Group the rows like this:
   - **Safe** (`safe`): pure cache. Nothing is lost.
   - **Rebuilds itself** (`regen`): say what the user will notice, e.g. "games stutter on first launch" or "Xcode rebuilds the next time you build".
   - **Your call** (`review`): explain the trade-off for each one (developer caches, AI models, Trash or Recycle Bin, device backups, stuck Steam updates, hibernation).
   - **Needs admin** (`admin`):
     - On Windows, a UAC prompt appears and the user clicks Yes.
     - On macOS and Linux, the script never runs sudo. It prints the exact command, and the user runs it in their own terminal. Never ask the user for their password.
   - **Games:** the size and the last-played date, so the user can decide to uninstall a game *from its launcher*. Point out stuck or partial updates: they should be resumed or cancelled in the launcher, not deleted.
   - **Leftovers found by the scan:**
     - installer packages and installers left in Downloads
     - archives that already have an extracted copy next to them
     - disk images and VM disks
     - duplicate files
   - **Your files:** big personal files and old Downloads. List these only. Suggest moving them to another disk. Never offer to delete them in bulk.
4. **Ask** which items to clear. Offer "everything Safe + Rebuilds itself" as the default choice. Ask about each **Your call** item and each discovered path separately. Deleting is permanent, so get a clear yes for each.
5. **Clean** with the Ids and paths the user approved.
   - If a target is skipped because its app is running, tell the user which app to close (including from the menu bar or system tray), then re-run that target alone. Never kill the user's apps.
6. **Confirm:** report the space freed per item, and the "actually freed on this disk" line. Sparse and preallocated files (torrent streaming caches, Steam's staged updates) can make the per-item estimate differ from the real gain. Explain this if it happens.
7. **Prevent** (see the next section). Offer to relocate any relocatable cache that was large, and pass on each cleared item's *Prevent* tip.

## 3. Preventing it from coming back
- **Relocate growing caches** marked `relocatable`, such as streaming app video caches, game content caches or AI models:
  - Suggest a folder on the disk with the most free space, and confirm the destination with the user:
    - Windows: `E:\Relocated\<id>`
    - macOS: `/Volumes/<Disk>/relocated/<id>`
    - Linux: `/mnt/<disk>/relocated/<id>`
  - Close the app, then relocate. It uses a junction on Windows and a symlink on macOS/Linux.
  - Relocations are recorded. If an app update replaces the link, later scans warn about it and show the exact command to fix it.
- **GPU shader caches (Windows):** the user has to cap these themselves; you can't change the setting.
  - NVIDIA: NVIDIA Control Panel → Manage 3D settings → Shader Cache Size = 5 or 10 GB.
  - AMD: Adrenalin → Gaming → Graphics → Reset Shader Cache.
  - Never suggest "Disabled". It causes stutter.
- **App settings:**
  - Stremio: caching size setting.
  - Spotify: Settings → Storage.
  - Telegram: storage limit setting.
  - Premiere: Media Cache auto-delete.
  - Developer and AI tools: their own clean commands and environment variables, in the catalog's *Prevent* notes (`brew cleanup`, `npm cache clean --force`, `conda clean --all`, `HF_HOME`, `OLLAMA_MODELS`, `GRADLE_USER_HOME`).
- **The OS's own tools:**
  - Windows: Storage Sense.
  - macOS: System Settings → General → Storage (Optimize Storage, Empty Trash Automatically).
  - Linux: a journald size limit, `paccache.timer`, `snap set system refresh.retain=2`.
- **Schedule a check:** if the user wants, offer a monthly reminder or scheduled task that runs the scan with `--quick` / `-Quick` and reports. It should never delete on its own.

## 4. Investigating unknown folders
For each item under "NOT IN CATALOG" or "BIGGEST FOLDERS":
- Look inside, one or two levels down: `Get-PathSize` on Windows (dot-source `scripts/windows/common.ps1`), `du -sh <dir>/*` on macOS and Linux.
- Work out which app owns it, and classify the contents:
  - deletable: cache, logs, old versions, downloads, crash dumps
  - not deletable: user data, saves, settings, databases, mail, photo libraries
- Delete only after the user agrees, using the path option on the specific subfolders you identified.
- If it's a cache that will grow back, add it to that OS's catalog file. That way the skill improves for everyone who uses it.

**Never delete:**
- game saves or config folders
- a browser's profile folder (only its cache subfolders)
- `LocalStorage` or `IndexedDB`
- `.git` folders
- Documents, Desktop or Pictures
- cloud-sync folders such as OneDrive, iCloud Drive and Dropbox
- the Photos or Music libraries
- `~/Library/Mail`, `~/Library/Messages` (on macOS, the user removes those from inside the apps)
- system folders: `Windows`, `System32`, `WinSxS`, `/System`, `/usr`, `/etc`, `/var/lib`
- the pagefile, swap files or `hiberfil.sys`
- installed game folders (uninstall through the launcher)
- anything in Program Files or `/Applications` (use the app's uninstaller, or drag it to the Trash)

## 5. Viruses and junk
- **Windows:** the scan checks Microsoft Defender (real-time protection, how old its signatures are, active threats).
- **macOS:** the scan checks that Gatekeeper is on, and lists the user's login agents for them to review.
- **Linux:** suggest ClamAV only if the user asks.

Raise any `WARN` first. Report anything unsigned, unfamiliar or oddly placed, such as executables in temp folders or unknown login items. Don't delete it: recommend the OS's own malware scan.

## 6. Manual steps (no Claude needed)
- **Windows:**
  - Settings → System → Storage → Cleanup recommendations.
  - Press Win+R and run `cleanmgr`, then click "Clean up system files".
  - To clear an app's cache folder, close the app and delete the folder's contents.
- **macOS:**
  - Apple menu → System Settings → General → Storage.
  - Empty the Trash.
  - In Finder, use Go → Go to Folder `~/Library/Caches` and delete the folders of apps that aren't open.
- **Linux:**
  - Use the desktop's disk usage analyzer (Baobab, Filelight).
  - Run `sudo journalctl --vacuum-time=2weeks` and your package manager's clean command.
- **All systems:** uninstall games from their launcher.
