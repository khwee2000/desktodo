#!/bin/zsh
# 배포용 zip을 만든다: 애플 실리콘·인텔 둘 다 돌아가는 앱(유니버설), 서명은 ad-hoc(공증 없음).
#   Scripts/release.sh  →  build/release/MyChaenggim-<버전>.zip (안에는 DeskTodo.app, Finder에선 마이챙김)
set -euo pipefail
cd "${0:A:h}/.."
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
./build.sh --no-install
APP=build/DeskTodo.app
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macosx15.0 -o build/DeskTodo-$arch Sources/*.swift
done
lipo -create -output $APP/Contents/MacOS/DeskTodo build/DeskTodo-arm64 build/DeskTodo-x86_64
codesign --force --sign - $APP
mkdir -p build/release
rm -f build/release/MyChaenggim-$VERSION.zip
ditto -c -k --keepParent $APP build/release/MyChaenggim-$VERSION.zip
lipo -archs $APP/Contents/MacOS/DeskTodo
ls -lh build/release/MyChaenggim-$VERSION.zip
