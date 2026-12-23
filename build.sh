#!/bin/bash
# Release-сборка LinkShift.app и ZIP-архива в dist/.
# Требуются macOS и Xcode Command Line Tools; внешние зависимости не нужны.
set -euo pipefail
cd "$(dirname "$0")"

APP="dist/LinkShift.app"
BIN="$APP/Contents/MacOS/LinkShift"
ARCH="$(uname -m)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
MIN_MACOS_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)"
ARCHIVE_NAME="LinkShift-${VERSION}-macOS-${ARCH}.zip"
ARCHIVE="dist/$ARCHIVE_NAME"
CACHE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/linkswitch-module-cache.XXXXXX")"
trap 'rm -rf "$CACHE_DIR"' EXIT

case "$ARCH" in
    arm64|x86_64) ;;
    *) echo "неподдерживаемая архитектура сборки: $ARCH" >&2; exit 1 ;;
esac

# Иконка: по умолчанию тёмная. APPICON=light ./build.sh - светлая.
# В одном .icns macOS не хранит обе версии, вариант оформления требует
# Icon Composer (.icon), которого на машине нет.
case "${APPICON:-dark}" in
    dark|AppIcon) ICON="AppIcon" ;;
    light|AppIcon-light) ICON="AppIcon-light" ;;
    *) echo "неизвестный вариант иконки: ${APPICON}" >&2; exit 1 ;;
esac
if [ ! -f "Resources/$ICON.icns" ]; then
    echo "нет Resources/$ICON.icns" >&2
    exit 1
fi

echo "== сборка бинаря"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -target "${ARCH}-apple-macosx${MIN_MACOS_VERSION}" -module-cache-path "$CACHE_DIR" -parse-as-library -o "$BIN" Sources/*.swift

echo "== Info.plist"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "Resources/$ICON.icns" "$APP/Contents/Resources/AppIcon.icns"
cp Resources/MenuBarTemplate.png Resources/MenuBarTemplate@2x.png "$APP/Contents/Resources/"
echo "иконка: $ICON"
for localization in Resources/*.lproj; do
    cp -R "$localization" "$APP/Contents/Resources/"
done
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "== подпись (ad-hoc)"
codesign --force --sign - --timestamp=none "$APP" >/dev/null
codesign --verify --verbose=1 "$APP"

echo "== проверка Info.plist"
plutil -lint "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist"
BUNDLE_EXECUTABLE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"
if [ ! -x "$APP/Contents/MacOS/$BUNDLE_EXECUTABLE" ]; then
    echo "CFBundleExecutable «$BUNDLE_EXECUTABLE» не совпадает с собранным бинарником" >&2
    exit 1
fi

echo "== ZIP release-артефакт"
rm -f "$ARCHIVE" "$ARCHIVE.sha256"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ARCHIVE"
(cd dist && shasum -a 256 "$ARCHIVE_NAME" > "$ARCHIVE_NAME.sha256")

echo "готово: $APP"
echo "архив: $ARCHIVE"
echo "SHA-256: $ARCHIVE.sha256"
echo "подпись: ad-hoc (без Developer ID и нотарификации)"
