#!/bin/bash
set -e

APP_NAME="SubLite"
APP_BUNDLE="${APP_NAME}.app"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp Info.plist "$APP_BUNDLE/Contents/Info.plist"

swiftc -O -swift-version 5 \
    SyntaxHighlighter.swift \
    LineNumberRulerView.swift \
    FileTreeController.swift \
    FindReplaceBar.swift \
    TerminalView.swift \
    EditorWindowController.swift \
    main.swift \
    -framework AppKit \
    -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Ad-hoc sign so macOS LaunchServices registers Dock drag-and-drop cleanly
codesign --force --deep --sign - "$APP_BUNDLE"
