# SubLite

A lightweight, fast native macOS code editor built with Swift and AppKit.

## Features

- **Native AppKit UI** with dark Monokai-inspired theme
- **Syntax Highlighting** for HTML, CSS/SCSS/LESS, JavaScript, TypeScript, JSON, Java, and Plain Text
- **Manual Language Selection** via the language picker in the bottom status bar
- **File Tree Sidebar** for browsing opened folders (`⌘B` to toggle)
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
