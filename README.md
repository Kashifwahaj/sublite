# SubLite

A lightweight, fast native macOS code editor built with Swift and AppKit.

## Features

- **Native AppKit UI** with the popular **One Dark Pro** color scheme
- **Syntax Highlighting** for HTML (including embedded `<style>` CSS and `<script>` JS), CSS/SCSS/LESS, JavaScript, TypeScript, JSON, Java, and Plain Text
- **Manual Language Selection** via the language picker in the bottom status bar
- **Font Zoom** (`⌘+` / `⌘=`, `⌘-`, `⌘0`)
- **Folder Explorer Sidebar** for browsing opened folders (`⌘⇧O` to open folder, `⌘B` to toggle)
- **Integrated PTY Terminal** (`⌘J` or status bar `Terminal` button) with ANSI color support and interactive shell (`zsh`)
- **Line Number Gutter** with `O(log N)` line-offset caching for smooth scrolling on large files
- **Find & Replace** (`⌘F` / `⌥⌘F`, `⌘G` / `⇧⌘G`) with match highlighting and case sensitivity toggle
- **Drag & Drop / CLI / Finder Integration** for opening files and folders directly

## Build & Run

```bash
chmod +x build.sh
./build.sh
```

Open the app, a specific file, or a folder:

```bash
open SubLite.app
open -a ./SubLite.app SyntaxHighlighter.swift
open -a ./SubLite.app .
./SubLite.app/Contents/MacOS/SubLite SyntaxHighlighter.swift
```

Install to `/Applications`:

```bash
cp -R SubLite.app /Applications/
```

## Create a `.dmg` to Share

```bash
mkdir -p dmg_stage
cp -R SubLite.app dmg_stage/
ln -s /Applications dmg_stage/Applications
hdiutil create -volname "SubLite" -srcfolder dmg_stage -ov -format UDZO SubLite.dmg
rm -rf dmg_stage
```
