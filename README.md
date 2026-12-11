# SubLite

**Native macOS code editor without the Electron tax.**

Built directly on `AppKit`, `WebKit`, and POSIX PTYs (`forkpty`) in pure Swift. Near-instant startup, One Dark Pro syntax highlighting across 12 formats, live Markdown & Mermaid diagram preview, guided onboarding for Claude & Antigravity, and a dockable multi-agent terminal sidepanel.

[Download SubLite.dmg (v1.1.0)](https://github.com/Kashifwahaj/sublite/releases/latest/download/SubLite.dmg) · [Download SubLite.zip](https://github.com/Kashifwahaj/sublite/releases/latest/download/SubLite.zip) · [GitHub Releases](https://github.com/Kashifwahaj/sublite/releases) · [Launch Page](index.html) · [MIT License](LICENSE)

| Architecture | Terminal | Dependencies | Minimum OS |
| :--- | :--- | :--- | :--- |
| Pure Swift · `AppKit` · `WebKit` | POSIX `forkpty` (`zsh`) · Multi-Agent | Zero external packages | macOS 12.0+ |

---

## Why SubLite

- **Native AppKit Performance** — No Chromium or Node.js runtime. Direct `AppKit`, `WebKit`, and `forkpty` integration delivers near-instant launch, low memory usage, native titlebar vibrancy, and smooth scrolling.
- **Multi-Agent Terminal & Onboarding** — Dockable terminal sidepanel (`⌘J`) for running multiple `claude`, `agy`, or shell sessions side-by-side, paired with guided **Command Setup** onboarding.
- **Zero Dependencies & Self-Hosting** — Compiles with `swiftc` via [`build.sh`](build.sh) using only system frameworks. Edit SubLite inside itself and hit **Reload App** (`⇧⌘R`) with open projects intact.

---

## Multi-Agent Terminal & Onboarding

- **Dockable Sidepanel (`⌘J`)** — Toggle or reposition the integrated `zsh` PTY between the bottom dock and right-hand sidepanel, with multiple tabs, parallel split panes, `⌘A` visible buffer selection, and `⇧Return` newline insertion for multi-line prompts.
- **Liquid Glass Controls** — Circular icon-only toolbar buttons for **Run**, **AI CLI**, **Live Voice**, **Voice Dictate** (`⇧⌘V`), **Mute**, and **Stop**—right-click any icon to edit its command, with confirmation before closing active sessions.
- **Command Setup (`⌥⌘P`)** — Guided onboarding configures `claude`, `agy init`, Run/Build commands, and voice shortcuts on first launch or anytime via **Project Manager → Commands…**.

---

## Features

- **One Dark Pro & Vibrancy** — Native `AppKit` UI with transparent titlebar vibrancy and Liquid Glass floating controls.
- **12-Format Syntax Highlighting** — Swift, Rust, Go, JavaScript, TypeScript, HTML/XML/SVG (dedicated scanner with embedded `<style>`/`<script>`), CSS/SCSS/LESS (with hex color swatches), JSON, Java, Markdown, Mermaid, and Plain Text, with manual switching in the status bar.
- **Large-File Scroll Highlighting** — Viewport-aware syntax highlighting for large files (`>100K` chars) paired with an `O(log N)` cached line-number gutter.
- **Live Markdown & Mermaid Preview** — Side-by-side `WebKit` preview with scroll-preserving live updates, tables, task lists, strikethrough, multi-line blockquotes, clickable external links, and offline Mermaid diagram rendering for fenced ```` ```mermaid ```` blocks and `.mmd`/`.mermaid` files.
- **Live Git Branch Indicator** — Resolves `.git/HEAD` (including standard repositories, worktrees, and detached HEAD short SHAs) from the open project or file and watches `.git` changes and window focus to show the active branch in the bottom status bar.
- **Global Search (`⇧⌘F`) & Quick Open (`⌘P`)** — Folder-wide text search with Match Case and highlighted previews, plus subsequence fuzzy Quick Open with recent-file prioritization.
- **Per-Project Titlebar & Sidebar Tint** — Assign each project a custom translucent tint color and blend intensity (`4%–35%`) across the titlebar and Explorer sidebar via the bottom bar palette button, **View → Project Tint Color…**, or sidebar context menu—choose from 8 presets or the macOS color panel, with matching tint indicators in Recent Projects and Project Manager.
- **Explorer Sidebar (`⌘B`) & Project Manager (`⌥⌘P`)** — Create **New File…** and **New Folder…** (including nested relative paths with auto-reveal and Quick Open re-indexing), dotfile visibility, drag-and-drop, **Open in Finder** / **Open in Terminal** / **Project Tint Color…** context menu, Recent Projects persistence, and Dock menu integration.
- **Find & Replace (`⌘F` / `⌥⌘F`)** — Inline bar with match highlighting and case-sensitivity toggle.
- **Auto-Save, Persisted Word Wrap (`⌥Z`), Zoom & Reload (`⇧⌘R`)** — Independent editor/terminal/sidebar font zoom (`⌘+` / `⌘-` / `⌘0`), persisted Word Wrap synced with the **View** menu, and session-preserving app reload.
- **One-Click Auto-Updates** — Checks GitHub Releases automatically after launch (or manually via **SubLite → Check for Updates…**), downloads the latest `.dmg`/`.zip`, replaces `SubLite.app`, and restarts with your open projects and files intact.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘P` | Quick Open file by name |
| `⇧⌘F` | Global Search in open folder |
| `⌥⌘P` | Toggle Project Manager |
| `⌘F` / `⌥⌘F` | Find / Find & Replace in current file |
| `⌘G` / `⇧⌘G` | Find Next / Find Previous |
| `⌘B` | Toggle Explorer Sidebar |
| `⌥⌘B` | Toggle Bottom Status Bar |
| `⌘J` | Toggle Integrated Terminal |
| `⌘A` | Select All in Editor or Visible Terminal |
| `⇧Return` | Insert Newline in Integrated Terminal |
| `⇧⌘V` | Voice Dictate into Terminal |
| `⌥Z` | Toggle Word Wrap (persisted) |
| `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Reset Zoom |
| `⇧⌘O` | Open Folder |
| `⇧⌘N` | New Window |
| `⇧⌘R` | Reload App (reopens active projects) |

---

## Build & Run

Requires **macOS 12.0+** and **Xcode Command Line Tools** (`xcode-select --install`).

```bash
git clone https://github.com/Kashifwahaj/sublite.git
cd sublite
chmod +x build.sh
./build.sh
open SubLite.app
```

Open a specific file, folder, or install to `/Applications`:

```bash
open -a ./SubLite.app EditorWindowController.swift
open -a ./SubLite.app .
cp -R SubLite.app /Applications/
```

Package `SubLite.dmg` and `SubLite.zip`:

```bash
chmod +x ship.sh
./ship.sh
```

---

## Project Structure

```text
.
├── main.swift                   # App entry point, menus, Dock menu, window & reload lifecycle
├── EditorWindowController.swift # Main window, split views, editor, status bar, Git branch watcher, shortcuts
├── FileTreeController.swift     # Explorer sidebar & file tree model
├── GlobalSearchPanel.swift      # Folder-wide text search overlay
├── QuickOpenPanel.swift         # Fuzzy file finder overlay
├── FindReplaceBar.swift         # Inline find & replace bar
├── LineNumberRulerView.swift    # Line number gutter with cached offsets
├── SyntaxHighlighter.swift      # Language detection & syntax highlighting (12 formats)
├── MarkdownPreviewView.swift    # WebKit-based live Markdown & Mermaid diagram preview
├── TerminalView.swift           # POSIX PTY (forkpty) terminal & ANSI parser
├── ProjectTint.swift            # Per-project titlebar/sidebar tint store & popover picker
├── RecentProjects.swift         # Recent projects store, Project Manager & Command Setup UI
├── AppUpdater.swift             # GitHub Releases auto-updater (DMG/ZIP download, swap & relaunch)
├── mermaid.min.js               # Bundled Mermaid runtime for offline diagram preview
├── build.sh                     # Compiles & ad-hoc signs SubLite.app
├── ship.sh                      # Packages SubLite.dmg and SubLite.zip
├── info.plist                   # Bundle metadata & document type associations
└── index.html                   # Project launch page
```

---

## Contributing & License

Issues and pull requests are welcome. Licensed under the [MIT License](LICENSE).
