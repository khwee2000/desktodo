#!/bin/zsh
# 빌드해서 ~/Applications/DeskTodo.app 으로 설치하고 다시 띄운다.
set -euo pipefail
cd "${0:A:h}"

APP=build/DeskTodo.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target arm64-apple-macosx15.0 \
  -o "$APP/Contents/MacOS/DeskTodo" Sources/*.swift
cp Info.plist "$APP/Contents/Info.plist"

if [[ ! -f build/AppIcon.icns ]]; then
  swift Scripts/make_icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Resources/Fonts "$APP/Contents/Resources/Fonts"
# Finder · 알림에 보이는 이름(마이챙김). 파일 이름은 DeskTodo.app 그대로
cp -R Resources/*.lproj "$APP/Contents/Resources/"

codesign --force --sign - "$APP"

[[ "${1:-}" == "--no-install" ]] && exit 0

pkill -x DeskTodo || true
# 이전 앱이 다 꺼진 뒤에 연다(바로 열면 -600으로 실패하고 위젯이 꺼진 채 남는다)
for _ in {1..50}; do pgrep -x DeskTodo >/dev/null || break; sleep 0.1; done
rm -rf ~/Applications/DeskTodo.app
cp -R "$APP" ~/Applications/
open ~/Applications/DeskTodo.app
