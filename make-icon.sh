#!/bin/zsh
# Перемальовує іконку з icon.swift і збирає AppIcon.icns. Запускати після змін в icon.swift.
set -euo pipefail
cd "$(dirname "$0")"
WORK="$(mktemp -d)"
swift icon.swift "$WORK/icon.png"
mkdir "$WORK/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$WORK/icon.png" --out "$WORK/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$WORK/icon.png" --out "$WORK/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$WORK/AppIcon.iconset" -o AppIcon.icns
rm -rf "$WORK"
echo "Готово: AppIcon.icns"
