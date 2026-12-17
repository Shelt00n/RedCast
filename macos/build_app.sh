#!/bin/bash
# Сборка RedCast.app. Нужен Mac с Apple Silicon, macOS 14+ и Xcode 16+ (или Command Line Tools).
set -euo pipefail
cd "$(dirname "$0")"

flags=(-debug-info-format none --cache-path "$PWD/.build/cache")
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang"
if [[ "${REDCAST_NESTED_BUILD:-0}" == "1" ]]; then flags+=(--disable-sandbox); fi
echo "▸ Сборка (первый раз скачиваются зависимости, 1–3 минуты)…"
swift build -c release --arch arm64 "${flags[@]}"

BIN_DIR="$(swift build -c release --arch arm64 "${flags[@]}" --show-bin-path)"
APP="build/RedCast.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/RedCast" "$APP/Contents/MacOS/RedCast"
cp Resources/account_bridge.py "$APP/Contents/Resources/"
cp -R Resources/Math "$APP/Contents/Resources/"
cp ../LICENSE "$APP/Contents/Resources/LICENSE-RedCast"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# SwiftPM resource bundles (если есть)
find "$BIN_DIR" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$APP/Contents/Resources/" \;

echo "▸ Подпись (ad-hoc)…"
codesign --force --deep --sign - "$APP"

echo "✓ Готово: $(pwd)/$APP"
echo "  Установить:  cp -R \"$APP\" /Applications/  &&  open \"/Applications/RedCast.app\""
