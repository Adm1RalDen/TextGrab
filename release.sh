#!/bin/zsh
# Публікує випуск на GitHub під тегом v<версія з файлу VERSION>.
# Програма сама знаходить новий випуск і пропонує оновитись.
# Потрібен інструмент gh: brew install gh && gh auth login
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(cat VERSION)"
command -v gh >/dev/null || { echo "Немає gh. Встановіть: brew install gh && gh auth login"; exit 1; }
git diff --quiet && git diff --cached --quiet || { echo "Є незакомічені зміни — спершу зробіть коміт."; exit 1; }
./make-installer.sh
git push
gh release create "v$VERSION" "dist/TextGrab-$VERSION.dmg" --title "TextGrab $VERSION" --generate-notes
echo "Випуск v$VERSION опубліковано."
