# Free-up — a Claude skill that frees up disk space safely

**Free-up** is a [Claude Code](https://claude.com/claude-code) skill that finds what's filling up your disk on **Windows, macOS or Linux**, explains each item in plain language, and deletes only what you approve. It also helps keep the space from filling up again.

```
You:    /free-up-space
Claude: Scanning your drives (read-only)...
        C: has 13.7 GB free. The biggest problem is a 55 GB video cache from a streaming app,
        plus 15 GB of NVIDIA shader cache. Defender is on, no threats.
        | Size    | What it is                | Safe?            | If removed...        |
        | 55.5 GB | Streaming app video cache | ✅ Safe          | nothing lost         |
        | 15.5 GB | NVIDIA shader cache       | ✅ Rebuilds      | brief game stutter   |
        | 60 GB   | Stuck Witcher 3 update    | ⚠️ Your call     | resume it in Steam   |
        ...
        Clear the safe ones? I can also move the streaming cache to your D: drive so it
        never fills C: again.
```

On the PC it was built on, it took **C: from 13.7 GB free to 113 GB free** and freed 72 GB on a second drive.

## What it finds

| Category | Examples |
|---|---|
| Streaming apps | Torrent-style video caches (Nuvio, Stremio, Popcorn Time), Plex, Kodi |
| GPU | NVIDIA / AMD / Intel / DirectX / Mesa shader caches, old driver installers |
| Games | Stuck or partial Steam updates (all libraries, all drives), installed games with last-played dates, launcher caches (Steam, Epic, EA, Battle.net, Ubisoft), Fortnite and Roblox caches, old Roblox versions |
| Apps | Discord, Spotify, Telegram, WhatsApp, Slack, Teams, Zoom, VS Code, Office cache |
| Browsers | Chrome, Edge, Brave, Firefox, Opera, Vivaldi, Safari: **caches only** (never logins or history) |
| Developers | npm, Yarn, pnpm, pip, conda, Gradle, Maven, NuGet, Cargo, Go, Playwright, JetBrains, Android Studio, **Xcode DerivedData, device support files, simulators**, Homebrew, CocoaPods |
| AI | Hugging Face, Ollama and LM Studio models |
| Creative | Adobe media cache, Unity |
| System | Temp files, crash dumps, Windows Update downloads, Delivery Optimization, Windows.old, hibernation file, Recycle Bin/Trash, Time Machine local snapshots, systemd journal, apt/dnf/pacman/zypper caches, old snap revisions, unused Flatpak runtimes, Docker/WSL disks |
| Leftovers | Installer folders, **archives that were already extracted** (the same content stored twice), ISOs/DMGs, VM disks, duplicate files, old Downloads |
| Health checks | Low-disk warnings, Windows Defender / macOS Gatekeeper status, login items, Storage Sense, caches you moved whose link was lost |

Around 60 known space hogs per OS are listed in plain catalog files, and anything else over 1 GB is reported for Claude to investigate.

## Safety

- **The scan is read-only.** Nothing is deleted until you say yes to each item.
- **It skips an app's cache while that app is open.** It tells you what to close, and never kills apps.
- **It never follows links.** Deleting a cache can't wipe a linked folder somewhere else.
- **It refuses to touch your home, Documents, Desktop, Downloads, cloud-sync folders, system folders, Program Files or `/Applications`, or installed game folders.** Games are uninstalled through their launcher.
- **Admin items never run silently.** On Windows, you approve a UAC prompt. On macOS and Linux, Claude never uses sudo: it prints the command for you to run yourself.
- **Dry-run mode** shows exactly what would happen.

## So it doesn't fill up again

- **Move growing caches to another disk.** Some apps have no cache-size setting, such as a streaming app that keeps every video you watched, or AI models. Free-up can move their cache to another disk with a junction (Windows) or symlink (macOS/Linux), so the app keeps working. Each move is recorded, and the next scan warns you if an app update broke the link, with the exact command to fix it.
- **Tips for each item:** for example, capping the NVIDIA shader cache, Spotify and Telegram storage limits, `brew cleanup`, journald limits, `HF_HOME` and `OLLAMA_MODELS`.

## Install

### Option 1: Claude Code plugin (recommended)
In Claude Code (desktop app or terminal), run:
```
/plugin marketplace add Mshoaib04/Free-up
/plugin install free-up@free-up-marketplace
```
Then type `/free-up:free-up-space`, or just tell Claude *"my disk is full"*.

### Option 2: Copy the skill folder
```bash
git clone https://github.com/Mshoaib04/Free-up.git
mkdir -p ~/.claude/skills && cp -r Free-up/skills/free-up-space ~/.claude/skills/
```
On Windows (PowerShell):
```powershell
git clone https://github.com/Mshoaib04/Free-up.git; New-Item -ItemType Directory -Force "$HOME\.claude\skills" | Out-Null; Copy-Item -Recurse Free-up\skills\free-up-space "$HOME\.claude\skills\"
```
Start a new Claude Code session and type `/free-up-space`. (A manually copied skill has the short name; the plugin version is `/free-up:free-up-space`.)

### Option 3: claude.ai
Zip the `skills/free-up-space` folder (the zip must contain the `free-up-space/` folder, not loose files) and upload it under **Settings → Capabilities → Skills**. Note that claude.ai runs in a cloud sandbox and can't see your computer's disks, so there the skill only gives manual cleanup steps. For the real scan and clean, use Claude Code.

## Usage

| Say or type | What happens |
|---|---|
| `/free-up-space` (or `/free-up:free-up-space` via the plugin) | Full scan of all drives, then a report and questions |
| `/free-up-space d drive` | Scans only that drive or folder |
| "what's taking space on my Mac?" | Same, triggered by plain words |
| "move the Ollama models to my external disk" | Moves the cache to another disk with a link |
| "find duplicate files" | Scan with duplicate detection |

You can also run the scripts yourself, without Claude:
```bash
# macOS / Linux
bash skills/free-up-space/scripts/unix/scan.sh            # read-only report
bash skills/free-up-space/scripts/unix/clean.sh --ids chrome-cache,xcode-derived --dry-run
```
```powershell
# Windows
powershell -ExecutionPolicy Bypass -File skills\free-up-space\scripts\windows\scan.ps1
powershell -ExecutionPolicy Bypass -File skills\free-up-space\scripts\windows\clean.ps1 -Ids chrome-cache -DryRun
```

## How it works

```
skills/free-up-space/
├── SKILL.md                 # instructions Claude follows: scan → explain → ask → clean → prevent
└── scripts/
    ├── windows/             # PowerShell 5.1+
    │   ├── catalog.ps1      # known space hogs: paths, safety level, apps to close, why, prevention tip
    │   ├── common.ps1       # sizes (real on-disk size for sparse files), file walker, games, duplicates
    │   ├── scan.ps1         # read-only report
    │   └── clean.ps1        # guarded delete / relocate / restore
    └── unix/                # bash 3.2+ (macOS default) and Linux
        ├── catalog.sh  common.sh  scan.sh  clean.sh
```
Claude does the explaining and the judgment calls. The scripts do the measuring and the guarded deleting.

## Contributing

Found an app that hogs space? Add it to `scripts/windows/catalog.ps1` or `scripts/unix/catalog.sh`. Each entry is one line: Id, name, paths, safety, apps to close, why, and a prevention tip. Pull requests and testing reports, especially from macOS and different Linux distributions, are very welcome.

**Testing status:**
- Windows 11: used on a real PC.
- macOS and Linux: tested on a simulated home folder (Linux and macOS layouts, links, a Steam library, archives, duplicates). They haven't been run on a real Mac or Linux machine yet, so reports are welcome.

## License

[MIT](LICENSE)
