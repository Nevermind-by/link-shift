#!/bin/bash
# Универсальная ad-hoc сборка LinkShift.app и ZIP-архива в dist/.
# Требуются macOS и Xcode Command Line Tools; внешние зависимости не нужны.
set -euo pipefail
cd "$(dirname "$0")"

APP="dist/LinkShift.app"
BIN="$APP/Contents/MacOS/LinkShift"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
MIN_MACOS_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/linkswitch-build.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
MODULE_CACHE="$WORK_DIR/modules"
THIN_DIR="$WORK_DIR/thin"
mkdir -p "$THIN_DIR"

# По умолчанию собираем оба среза. ARCHS=arm64 или ARCHS=x86_64 оставляет
# один срез для быстрой локальной проверки.
ARCHS="${ARCHS:-arm64 x86_64}"
UNIQUE_ARCHS=""
for arch in $ARCHS; do
    case "$arch" in
        arm64|x86_64) ;;
        *) echo "неподдерживаемая архитектура сборки: $arch" >&2; exit 1 ;;
    esac
    case " $UNIQUE_ARCHS " in
        *" $arch "*) echo "архитектура указана повторно: $arch" >&2; exit 1 ;;
    esac
    UNIQUE_ARCHS="$UNIQUE_ARCHS $arch"
done
UNIQUE_ARCHS="${UNIQUE_ARCHS# }"
if [ -z "$UNIQUE_ARCHS" ]; then
    echo 'не указана ни одна архитектура сборки' >&2
    exit 1
fi
if [ "$UNIQUE_ARCHS" = "arm64 x86_64" ] || [ "$UNIQUE_ARCHS" = "x86_64 arm64" ]; then
    PACKAGE_ARCH="universal"
else
    PACKAGE_ARCH="$UNIQUE_ARCHS"
fi
ARCHIVE_NAME="LinkShift-${VERSION}-macOS-${PACKAGE_ARCH}.zip"
ARCHIVE="dist/$ARCHIVE_NAME"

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

echo "== сборка бинарей: $UNIQUE_ARCHS"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
THIN_BINARIES=()
for arch in $UNIQUE_ARCHS; do
    THIN="$THIN_DIR/LinkShift-$arch"
    swiftc -O -target "${arch}-apple-macosx${MIN_MACOS_VERSION}" -module-cache-path "$MODULE_CACHE" -parse-as-library -o "$THIN" Sources/*.swift
    THIN_BINARIES+=("$THIN")
done
if [ "${#THIN_BINARIES[@]}" -eq 1 ]; then
    cp "${THIN_BINARIES[0]}" "$BIN"
else
    lipo -create "${THIN_BINARIES[@]}" -output "$BIN"
fi
echo "== проверка архитектур"
ACTUAL_ARCHS="$(lipo -archs "$BIN")"
echo "$ACTUAL_ARCHS"
for arch in $UNIQUE_ARCHS; do
    case " $ACTUAL_ARCHS " in
        *" $arch "*) ;;
        *) echo "в сборке нет архитектуры: $arch" >&2; exit 1 ;;
    esac
done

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
