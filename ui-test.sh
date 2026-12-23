#!/bin/bash
# Интерактивный smoke-тест настоящих AppKit-экранов и снимки для визуальной проверки.
# Не управляет другими приложениями и работает с временными правилами.
set -euo pipefail
cd "$(dirname "$0")"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/linkshift-ui-tests.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT
OUTPUT="${LINK_SHIFT_SNAPSHOT_DIR:-$TMP_DIR/snapshots}"
mkdir -p "$OUTPUT"

TEST_APP="$TMP_DIR/LinkShiftUITests.app"
BIN="$TEST_APP/Contents/MacOS/LinkShiftUITests"
mkdir -p "$TEST_APP/Contents/MacOS" "$TEST_APP/Contents/Resources"
cp -R Resources/ru.lproj Resources/en.lproj "$TEST_APP/Contents/Resources/"
cp Resources/MenuBarTemplate.png Resources/MenuBarTemplate@2x.png "$TEST_APP/Contents/Resources/"
cat > "$TEST_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.nevermindby.LinkShift.UITests</string>
<key>CFBundleName</key><string>Link Shift UI Tests</string>
<key>CFBundleExecutable</key><string>LinkShiftUITests</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST

SOURCES=()
for file in Sources/*.swift; do
    [ "$file" = "Sources/App.swift" ] && continue
    SOURCES+=("$file")
done

echo "== компиляция UI-теста"
swiftc -O -parse-as-library -module-cache-path "$TMP_DIR/modules" \
    "${SOURCES[@]}" tests/ui-smoke-tests.swift -o "$BIN"

echo "== запуск и снимки: $OUTPUT"
LINK_SHIFT_SNAPSHOT_DIR="$OUTPUT" "$BIN"
