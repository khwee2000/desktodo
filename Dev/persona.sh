#!/bin/zsh
# 가상 사용자용 조작기. 사람마다 데이터·설정·창을 따로 둔다(실제 위젯·데이터·클립보드와 안 섞임).
#   Dev/persona.sh start <이름> [--seed 목록.md|todos.json] [--defaults 설정.plist] [--set 키=값 ...]
#   Dev/persona.sh do <이름> '명령'        여러 줄이면 차례로 하고 마지막에 화면을 찍는다 → 결과 글 + png 경로
#   Dev/persona.sh restart <이름>          데이터·설정은 그대로 두고 앱만 다시 켜기
#   Dev/persona.sh stop <이름>
#   Dev/persona.sh help                    명령 목록
set -euo pipefail
export TZ=${TZ:-Asia/Seoul}
cd "${0:A:h}/.."
ROOT=$PWD
D=build/Driver.app

help() {
  cat <<'TXT'
명령(한 줄에 하나, 여러 줄 가능). 좌표는 마지막 화면(png) 기준 포인트 = 픽셀 ÷ 2.
  look                     지금 화면만 찍기
  els                      화면의 버튼·글자·입력칸 목록과 좌표
  click "글자" [n]         그 글자가 붙은 버튼/글을 누르기 (같은 게 여럿이면 n번째, 0부터)
  click x y                좌표 누르기          doubleclick / rightclick 도 같은 형식
  hover "글자" | x y       마우스 올리기(올렸을 때만 나오는 버튼 보기)
  type "글"                커서가 있는 입력칸에 글 적기(한글 그대로)
  paste "1줄\n2줄"         클립보드에 넣고 ⌘V (\n = 줄바꿈)
  key return|esc|tab|space|backspace|up|down|1|2|3|0|cmd+z|cmd+shift+z|cmd+n|cmd+f|cmd+1..4|cmd+,|cmd+w|cmd+backspace
  choose "항목"            열린 메뉴에서 고르기 (하위 메뉴: "크기 > 가로")
  scroll ["글자"|x y] dy   스크롤(+는 아래로)
  resize 너비 높이         창 가장자리를 끌어 크기 바꾸기
  blur                     다른 앱을 눌러 위젯에서 벗어나기
  enter                    마우스를 다시 위젯 위로
  quickadd                 ⌃⌥T (다른 앱 쓰다가 바로 적기)
  togglewidget             ⌃⌥D (위젯 숨기기/보이기)
  state                    저장된 할 일 전부(제목·날짜·우선순위·반복·태그·메모) 글로 보기
  wait 초
못 하는 것: 끌어서 놓기(순서 바꾸기·날짜로 끌기), 메뉴 막대 아이콘, 알림 센터, 진짜 캘린더 연동.
TXT
}

build() {
  # 여러 사람이 동시에 켜도 한 번만 빌드
  while ! mkdir build/driver-build.lock 2>/dev/null; do sleep 0.5; done
  trap 'rmdir build/driver-build.lock 2>/dev/null || true' EXIT
  if [[ ! -x $D/Contents/MacOS/Driver ]] || [[ -n "$(find Sources Dev/Driver.swift Resources -newer $D/Contents/MacOS/Driver -type f | head -1)" ]]; then
    rm -rf $D; mkdir -p $D/Contents/MacOS $D/Contents/Resources build/driver-src
    cp -R Resources/Fonts $D/Contents/Resources/
    cp Dev/Driver.swift build/driver-src/main.swift
    swiftc -swift-version 5 -target arm64-apple-macosx15.0 -o $D/Contents/MacOS/Driver $(ls Sources/*.swift | grep -v main.swift) build/driver-src/main.swift
  fi
  rmdir build/driver-build.lock 2>/dev/null || true
  trap - EXIT
}

dirs() {
  P=$ROOT/build/personas/$1
  APP=$P/Driver.app
  DOMAIN=com.khwee2000.desktodo.persona.$1
}

running() { [[ -f $P/pid ]] && kill -0 "$(cat $P/pid)" 2>/dev/null }

stop() {
  if running; then kill "$(cat $P/pid)" 2>/dev/null || true; for _ in {1..30}; do running || break; sleep 0.1; done; fi
  rm -f $P/pid
}

launch() {
  rm -rf $P/io; mkdir -p $P/io $P/data
  echo 1 > $P/io/next
  # 사람마다 번들 id를 달리해 설정(defaults)이 섞이지 않게
  rm -rf $APP; cp -R $D $APP
  sed "s/com.khwee2000.desktodo/$DOMAIN/; s/<string>DeskTodo<\/string>/<string>Driver<\/string>/g" Info.plist > $APP/Contents/Info.plist
  codesign --force -s - $APP >/dev/null 2>&1
  DESKTODO_HARNESS=1 DESKTODO_DATA_DIR=$P/data DRIVER_DIR=$P/io nohup $APP/Contents/MacOS/Driver > $P/app.log 2>&1 &
  echo $! > $P/pid
  for _ in {1..100}; do [[ -f $P/io/ready ]] && break; sleep 0.1; done
  [[ -f $P/io/ready ]] || { echo "앱이 켜지지 않았어요"; tail -5 $P/app.log; exit 1; }
}

send() {
  local n=$(cat $P/io/next)
  print -r -- "$1" > $P/io/.cmd-$n.txt && mv $P/io/.cmd-$n.txt $P/io/cmd-$n.txt
  echo $((n + 1)) > $P/io/next
  for _ in {1..300}; do [[ -f $P/io/out-$n.txt ]] && break; running || { echo "앱이 꺼졌어요"; tail -5 $P/app.log; exit 1; }; sleep 0.1; done
  [[ -f $P/io/out-$n.txt ]] && cat $P/io/out-$n.txt || echo "30초 동안 응답이 없어요(앱이 멈췄을 수 있어요)"
}

cmd=${1:-help}; shift || true
case $cmd in
  help) help ;;
  start)
    name=$1; shift; dirs $name
    build
    stop
    rm -rf $P/data; mkdir -p $P
    defaults delete $DOMAIN >/dev/null 2>&1 || true
    # 기본: 바탕화면에 붙이기(사용자 화면의 다른 창을 가리지 않게)
    defaults write $DOMAIN pinMode desktop
    while (( $# )); do
      case $1 in
        --seed)
          mkdir -p $P/data
          if [[ $2 == *.md ]]; then $D/Contents/MacOS/Driver --seed-md $2 $P/data/todos.json; else cp $2 $P/data/todos.json; fi
          shift 2 ;;
        --defaults) defaults import $DOMAIN $2; shift 2 ;;
        --set)
          k=${2%%=*}; v=${2#*=}
          if [[ $v == true || $v == false ]]; then defaults write $DOMAIN $k -bool $v; else defaults write $DOMAIN $k "$v"; fi
          shift 2 ;;
        *) echo "모르는 옵션 $1"; exit 1 ;;
      esac
    done
    launch
    send look ;;
  restart) dirs $1; stop; launch; send look ;;
  do) dirs $1; running || { echo "먼저 start 하세요"; exit 1; }; send "$2" ;;
  stop) dirs $1; stop; echo "껐어요" ;;
  *) help ;;
esac
