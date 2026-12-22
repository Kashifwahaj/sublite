#!/bin/bash
set -e

APP_NAME="SubLite"
APP_BUNDLE="${APP_NAME}.app"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp info.plist "$APP_BUNDLE/Contents/Info.plist"
cp AppIcon.icns "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp mermaid.min.js "$APP_BUNDLE/Contents/Resources/mermaid.min.js"

swiftc -O -swift-version 5 \
    SyntaxHighlighter.swift \
    LineNumberRulerView.swift \
    FileTreeController.swift \
    FindReplaceBar.swift \
    MarkdownPreviewView.swift \
    QuickOpenPanel.swift \
    GlobalSearchPanel.swift \
    ProjectTint.swift \
    RecentProjects.swift \
    EditorSettings.swift \
    AppUpdater.swift \
    TerminalView.swift \
    WebViewPane.swift \
    EditorWindowController.swift \
    main.swift \
    -framework AppKit \
    -framework WebKit \
    -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Ad-hoc sign so macOS LaunchServices registers Dock drag-and-drop cleanly
codesign --force --deep --sign - "$APP_BUNDLE"
