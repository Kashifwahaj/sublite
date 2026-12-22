#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

resolve_developer_dir() {
    if [ -n "${DEVELOPER_DIR:-}" ] && [ -d "$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks/XCTest.framework" ]; then
        echo "$DEVELOPER_DIR"
        return 0
    fi

    if selected="$(xcode-select -p 2>/dev/null)" && [ -d "$selected/Platforms/MacOSX.platform/Developer/Library/Frameworks/XCTest.framework" ]; then
        echo "$selected"
        return 0
    fi

    for candidate in /Applications/Xcode.app/Contents/Developer /Applications/Xcode*.app/Contents/Developer; do
        if [ -d "$candidate/Platforms/MacOSX.platform/Developer/Library/Frameworks/XCTest.framework" ]; then
            echo "$candidate"
            return 0
        fi
    done

    echo "Error: Could not find Xcode Developer directory containing XCTest.framework." >&2
    return 1
}

DEV_DIR="$(resolve_developer_dir)"
export DEVELOPER_DIR="$DEV_DIR"

SWIFTC="$DEV_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
if [ ! -x "$SWIFTC" ]; then
    SWIFTC="$(command -v swiftc)"
fi

XCTEST_BIN="$DEV_DIR/usr/bin/xctest"
if [ ! -x "$XCTEST_BIN" ]; then
    XCTEST_BIN="$(xcrun --find xctest)"
fi

SDK_PATH="$DEV_DIR/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
PLAT_FW="$DEV_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks"
PLAT_LIB="$DEV_DIR/Platforms/MacOSX.platform/Developer/usr/lib"

BUILD_DIR="$ROOT_DIR/.build/tests"
MODULE_DIR="$BUILD_DIR/modules"
CACHE_DIR="$BUILD_DIR/ModuleCache"
BUNDLE_DIR="$BUILD_DIR/SubLiteTests.xctest"
MACOS_DIR="$BUNDLE_DIR/Contents/MacOS"
RESOURCES_DIR="$BUNDLE_DIR/Contents/Resources"

rm -rf "$BUILD_DIR"
mkdir -p "$MODULE_DIR" "$CACHE_DIR" "$MACOS_DIR" "$RESOURCES_DIR"

export CLANG_MODULE_CACHE_PATH="$CACHE_DIR"
export DARWIN_USER_CACHE_DIR="$CACHE_DIR"

APP_SOURCES=(
    "SyntaxHighlighter.swift"
    "LineNumberRulerView.swift"
    "FileTreeController.swift"
    "FindReplaceBar.swift"
    "MarkdownPreviewView.swift"
    "QuickOpenPanel.swift"
    "GlobalSearchPanel.swift"
    "ProjectTint.swift"
    "RecentProjects.swift"
    "EditorSettings.swift"
    "AppUpdater.swift"
    "TerminalView.swift"
    "WebViewPane.swift"
    "EditorWindowController.swift"
)

TEST_SOURCES=()
while IFS= read -r file; do
    TEST_SOURCES+=("$file")
done < <(find "$ROOT_DIR/Tests/SubLiteTests" -maxdepth 2 -type f -name '*.swift' ! -name '._*' | sort)

if [ "${#TEST_SOURCES[@]}" -eq 0 ]; then
    echo "Error: No test files found in Tests/SubLiteTests." >&2
    exit 1
fi

echo "Building SubLiteCore for testing..."
"$SWIFTC" -swift-version 5 -enable-testing \
    -sdk "$SDK_PATH" \
    -module-cache-path "$CACHE_DIR" \
    -emit-module -emit-library \
    -module-name SubLiteCore \
    -emit-module-path "$MODULE_DIR/SubLiteCore.swiftmodule" \
    -Xlinker -install_name -Xlinker "@rpath/libSubLiteCore.dylib" \
    "${APP_SOURCES[@]}" \
    -framework AppKit \
    -framework WebKit \
    -o "$MACOS_DIR/libSubLiteCore.dylib"

cat > "$BUNDLE_DIR/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>SubLiteTests</string>
    <key>CFBundleExecutable</key>
    <string>SubLiteTests</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.sublite.tests</string>
    <key>CFBundlePackageType</key>
    <string>BNDL</string>
</dict>
</plist>
EOF

echo "Building SubLiteTests.xctest (${#TEST_SOURCES[@]} test files)..."
"$SWIFTC" -swift-version 5 \
    -sdk "$SDK_PATH" \
    -module-cache-path "$CACHE_DIR" \
    -I "$MODULE_DIR" \
    -I "$PLAT_LIB" \
    -F "$PLAT_FW" \
    -Xlinker -bundle \
    -L "$MACOS_DIR" \
    -L "$PLAT_LIB" \
    -lSubLiteCore \
    -Xlinker -rpath -Xlinker "@loader_path" \
    -Xlinker -rpath -Xlinker "$PLAT_FW" \
    -Xlinker -rpath -Xlinker "$PLAT_LIB" \
    "${TEST_SOURCES[@]}" \
    -framework XCTest \
    -framework AppKit \
    -framework WebKit \
    -o "$MACOS_DIR/SubLiteTests"

echo "Running tests..."
if [ "${#}" -gt 0 ]; then
    "$XCTEST_BIN" -XCTest "SubLiteTests.$1" "$BUNDLE_DIR"
else
    "$XCTEST_BIN" "$BUNDLE_DIR"
fi
