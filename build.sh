#!/bin/zsh
# Збирає TextGrab.app поруч із цим скриптом.
# ARCHS="arm64 x86_64" ./build.sh — універсальна збірка; без змінної — лише для цього Mac.
set -euo pipefail
cd "$(dirname "$0")"

# Номер версії: з файлу VERSION або зі змінної середовища (для перевірки оновлень).
VERSION="${VERSION:-$(cat VERSION)}"
APP=TextGrab.app
WORK="$(mktemp -d)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

# Код верхнього рівня має лежати у файлі main.swift, тому збираємо з тимчасової копії.
cp TextGrab.swift "$WORK/main.swift"
BINARIES=()
for ARCH in ${=ARCHS:-$(uname -m)}; do
  swiftc -O -swift-version 5 -target "$ARCH-apple-macos13.0" "$WORK/main.swift" Updater.swift -o "$WORK/bin-$ARCH"
  BINARIES+=("$WORK/bin-$ARCH")
done
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/TextGrab"
rm -rf "$WORK"

# Іконка: готовий AppIcon.icns лежить у репозиторії (перемалювати — ./make-icon.sh).
mkdir -p "$APP/Contents/Resources"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.textgrab</string>
    <key>CFBundleName</key><string>TextGrab</string>
    <key>CFBundleExecutable</key><string>TextGrab</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

# Постійний сертифікат (якщо є) зберігає дозволи macOS між збірками й оновленнями; інакше тимчасовий підпис.
IDENTITY="$(security find-identity -v -p codesigning | awk '/^ *1\)/{print $2}')"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Готово: $PWD/$APP"
