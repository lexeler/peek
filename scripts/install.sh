#!/bin/zsh
# Installs (or updates) Peek from the latest GitHub release:
#
#   curl -fsSL https://raw.githubusercontent.com/lexeler/peek/main/scripts/install.sh | zsh
#
# Downloads Peek.zip, checks it, puts Peek into Applications and starts it. No sudo, nothing else is touched.

set -euo pipefail

URL="https://github.com/lexeler/peek/releases/latest/download/Peek.zip"
AGENT="com.lexeler.Peek.agent"

fail() { print -u2 -P "%F{red}✗%f $1"; exit 1; }
step() { print -P "%F{cyan}▸%f $1"; }

# A function, so that a download cut short never runs half a script.
main() {
  [[ "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]] || fail "Нужен Mac с процессором Apple (M1 или новее)."
  local system="$(sw_vers -productVersion)"
  (( ${system%%.*} >= 26 )) || fail "Нужна macOS 26 Tahoe или новее, а здесь $system."

  local folder="/Applications"
  [[ -w "$folder" ]] || { folder="$HOME/Applications"; mkdir -p "$folder"; }
  local app="$folder/Peek.app"

  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT

  step "Скачиваю Peek"
  curl -fsSL "$URL" -o "$TMP/Peek.zip" || fail "Не получилось скачать. Проверь интернет и попробуй ещё раз."
  ditto -x -k "$TMP/Peek.zip" "$TMP/new" || fail "Архив повреждён. Попробуй ещё раз."
  codesign --verify --strict --deep "$TMP/new/Peek.app" 2>/dev/null || fail "Файлы повреждены. Попробуй ещё раз."

  step "Ставлю в $folder"
  launchctl bootout "gui/$(id -u)/$AGENT" 2>/dev/null || true
  pkill -x Peek 2>/dev/null || true
  for _ in {1..20}; do pgrep -x Peek >/dev/null || break; sleep 0.1; done
  rm -rf "$app"
  ditto "$TMP/new/Peek.app" "$app"
  open "$app"

  print -P "%F{green}✓%f Готово. Наведи мышку на чёлку (на мониторе без чёлки: на чёрную плашку сверху)."
  print "  Mac спросит про Bluetooth: нажми «Разрешить», это нужно для наушников."
}

main
