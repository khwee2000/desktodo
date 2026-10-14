#!/bin/zsh
# 시험용 앱을 빌드해서 장면 하나를 찍는다. 데이터는 build/harness-data에 따로 둔다(실제 데이터와 안 섞임).
# 예시 데이터: HARNESS_SEED=Dev/seed-qa.json 처럼 주면 그 파일로 시작한다.
set -euo pipefail
export TZ=${TZ:-Asia/Seoul}  # 실제 앱과 같은 시간대로 그린다
cd "${0:A:h}/.."
H=build/Harness.app
# 폴더 시각이 아니라 파일 하나하나를 비교한다(내용만 고쳐도 다시 빌드되게).
if [[ ! -x $H/Contents/MacOS/Harness ]] || [[ -n "$(find Sources Dev/Harness.swift Resources -newer $H/Contents/MacOS/Harness -type f | head -1)" ]]; then
  rm -rf $H; mkdir -p $H/Contents/MacOS $H/Contents/Resources
  sed 's/com.khwee2000.desktodo/com.khwee2000.desktodo.harness/; s/<string>DeskTodo<\/string>/<string>Harness<\/string>/g' Info.plist > $H/Contents/Info.plist
  cp -R Resources/Fonts $H/Contents/Resources/
  mkdir -p build/harness-src && cp Dev/Harness.swift build/harness-src/main.swift  # 최상위 코드는 main.swift에서만
  swiftc -swift-version 5 -target arm64-apple-macosx15.0 -o $H/Contents/MacOS/Harness $(ls Sources/*.swift | grep -v main.swift) build/harness-src/main.swift
  codesign --force -s - $H >/dev/null 2>&1
fi
DATA=build/harness-data; rm -rf $DATA; mkdir -p $DATA
[[ -n "${HARNESS_SEED:-}" ]] && cp "$HARNESS_SEED" $DATA/todos.json
DESKTODO_DATA_DIR=$PWD/$DATA $H/Contents/MacOS/Harness "$@" 2>&1 | grep -vE "setRowHeight|IMKCF" || true
