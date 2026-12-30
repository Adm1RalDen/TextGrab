#!/bin/zsh
# Створює установник dist/TextGrab-<версія>.dmg з універсальною збіркою (Apple Silicon + Intel).
# Після цього поруч лишається універсальна TextGrab.app.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(cat VERSION)"
STAGE="$(mktemp -d)"
mkdir -p dist

ARCHS="arm64 x86_64" ./build.sh >/dev/null
ditto TextGrab.app "$STAGE/TextGrab.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "TextGrab" -srcfolder "$STAGE" -ov -format UDZO "dist/TextGrab-$VERSION.dmg" >/dev/null
rm -rf "$STAGE"
echo "Готово: dist/TextGrab-$VERSION.dmg"
