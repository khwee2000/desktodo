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

# 아이콘: Resources/AppIcon.png(1024×1024)가 있으면 그걸로, 없으면 코드로 그린다
if [[ ! -f build/AppIcon.icns || ( -f Resources/AppIcon.png && Resources/AppIcon.png -nt build/AppIcon.icns ) ]]; then
  rm -rf build/AppIcon.iconset
  if [[ -f Resources/AppIcon.png ]]; then
    mkdir -p build/AppIcon.iconset
    for s in 16 32 128 256 512; do
      sips -z $s $s Resources/AppIcon.png --out build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
      sips -z $((s*2)) $((s*2)) Resources/AppIcon.png --out build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
    done
  else
    swift Scripts/make_icon.swift build/AppIcon.iconset
  fi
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
