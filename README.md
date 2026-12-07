# SubLite

A lightweight, fast, native macOS code editor built in pure Swift and AppKit with an integrated PTY terminal, global folder search, Quick Open, and live Markdown preview.

---

## Important Points Behind Making This Project

SubLite was built around a few core principles:

1. **Native macOS Performance Without Electron Overhead**  
   Modern editors often ship an entire Chromium + Node.js runtime just to edit text. SubLite is written directly against `AppKit`, `WebKit`, and POSIX PTYs (`forkpty`) in pure Swift—resulting in near-instant startup, low memory usage, native vibrancy/titlebar integration, and responsive scrolling.
2. **Zero External Dependencies**  
   There are no CocoaPods, Carthage, or SwiftPM packages to fetch or maintain. Everything compiles directly with `swiftc` via a single [`build.sh`](build.sh) script using only system frameworks (`AppKit` and `WebKit`).
3. **Built for Terminal & AI-CLI Workflows**  
   SubLite pairs a focused editor with an interactive `zsh` PTY terminal (`⌘J`), ANSI color rendering, a dockable terminal pane, a customizable terminal header shortcut toolbar (Play/Run, AI CLI, Live Voice, Voice Dictate `⇧⌘V`, Mute toggle, and Stop Voice—each right-click editable), and a guided **Command Setup** onboarding screen.
4. **Keyboard-First Speed**  
   Subsequence fuzzy Quick Open (`⌘P`), Global Text Search across the open folder (`⇧⌘F`), inline Find & Replace (`⌘F` / `⌥⌘F`), Project Manager (`⌥⌘P`), and independent font zooming let you navigate and edit without reaching for the mouse.
5. **Small, Hackable, Self-Contained Codebase**  
   Each capability lives in a focused Swift file (`SyntaxHighlighter.swift`, `FileTreeController.swift`, `GlobalSearchPanel.swift`, `QuickOpenPanel.swift`, `TerminalView.swift`, etc.). You can modify SubLite inside SubLite itself and hit **Reload App** (`⇧⌘R`)—which automatically restores your open projects and files.

---

## Features

- **Native AppKit UI** with transparent titlebar vibrancy and the **One Dark Pro** color scheme
- **Syntax Highlighting** for Swift, Rust, Go, JavaScript, TypeScript, HTML/XML/SVG (including embedded `<style>` and `<script>`), CSS/SCSS/LESS, JSON, Java, Markdown, and Plain Text, with manual language switching in the status bar
- **Global Search (`⇧⌘F`)** across all text files in the open folder (with Match Case toggle, highlighted line previews, and jump-to-line/match)
- **Quick Open (`⌘P`)** with subsequence fuzzy matching and recent-file prioritization
- **Explorer Sidebar (`⌘B`)** with dotfile/dotfolder visibility, folder refresh, file icons, drag-and-drop support, header shortcuts, and a right-click context menu (**Open in Finder**, **Open in Terminal**)
- **Project Manager (`⌥⌘P`)** with Recent Projects persistence, macOS Dock menu integration, and a **Command Setup** onboarding/configuration screen (**Commands…**)
- **Integrated PTY Terminal (`⌘J`)** running `zsh` with ANSI color support, dock repositioning, multiple terminal sessions, and a customizable header shortcut toolbar (Play/Run, AI CLI, Live Voice, Voice Dictation `⇧⌘V`, Voice Mute toggle, and Stop Voice—right-click any icon to configure its command)
- **Live Markdown Preview** powered by `WebKit`
- **Line Number Gutter** with `O(log N)` line-offset caching for smooth scrolling on large files
- **Find & Replace (`⌘F` / `⌥⌘F`)** with match highlighting and case-sensitivity toggle
- **Auto-Save**, **Word Wrap (`⌥Z`)**, **Independent Font Zoom** (`⌘+`, `⌘-`, `⌘0`), and **Session-Preserving Reload (`⇧⌘R`)**

---

## Requirements

- **macOS 12.0** or later
- **Xcode Command Line Tools** (`xcode-select --install`) for `swiftc` and `codesign`

---

## Build & Run

Clone the repository and build `SubLite.app`:

```bash
git clone https://github.com/Kashifwahaj/sublite.git
cd sublite
chmod +x build.sh
./build.sh
```

Open the app, a specific file, or a folder:

```bash
open SubLite.app
open -a ./SubLite.app EditorWindowController.swift
open -a ./SubLite.app .
./SubLite.app/Contents/MacOS/SubLite EditorWindowController.swift
```

Install to `/Applications`:

```bash
cp -R SubLite.app /Applications/
```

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
| `⇧⌘V` | Voice Dictate into Terminal |
| `⌥Z` | Toggle Word Wrap |
| `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Reset Zoom |
| `⇧⌘O` | Open Folder |
| `⇧⌘N` | New Window |
| `⇧⌘R` | Reload App (reopens active projects) |

---

## Project Structure

```text
.
├── main.swift                   # App entry point, menus, Dock menu, window & reload lifecycle
├── EditorWindowController.swift # Main window, split views, editor, status bar, shortcuts
├── FileTreeController.swift     # Explorer sidebar & file tree model
├── GlobalSearchPanel.swift      # Folder-wide text search overlay
├── QuickOpenPanel.swift         # Fuzzy file finder overlay
├── FindReplaceBar.swift         # Inline find & replace bar
├── LineNumberRulerView.swift    # Line number gutter with cached offsets
├── SyntaxHighlighter.swift      # Language detection & regex-based highlighting
├── MarkdownPreviewView.swift    # WebKit-based Markdown preview
├── TerminalView.swift           # POSIX PTY (forkpty) terminal & ANSI parser
├── RecentProjects.swift         # Recent projects store, Project Manager & Command Setup UI
├── build.sh                     # Compiles & ad-hoc signs SubLite.app
├── ship.sh                      # Packages SubLite.dmg and SubLite.zip
└── info.plist                   # Bundle metadata & document type associations
```

---

## Create a `.dmg` & `.zip` to Share

Run the packaging script to build `SubLite.app` and generate `SubLite.dmg` and `SubLite.zip`:

```bash
chmod +x ship.sh
./ship.sh
```

---

## Contributing

Contributions, bug reports, and pull requests are welcome! Feel free to open an issue or submit a PR.

---

## License

This project is licensed under the [MIT License](LICENSE).
