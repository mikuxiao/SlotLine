#!/usr/bin/env bash
# 出包装手机：本工程路径含中文，AGP 在配置阶段直接抛错（overridePathCheck 不解），
# 所以把源码镜像到纯 ASCII 目录再构建。改完代码重复跑这一个脚本即可。
# 用法: bash tool/phone_build.sh [--no-install]
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DST=/f/work/calendar_build/app
# sqlite3 3.7 的 build hook 每次要向 github 取 libsqlite3.so，本机直连超时；
# 下载结果落在 $DST/.dart_tool/hooks_runner/shared，会被下面的 rm -rf 一起抹掉，
# 所以先存到镜像目录外，pub get 后放回。首次搭建需手工填一次该缓存（见 §十九）。
CACHE=/f/work/calendar_build/hooks_shared
FLUTTER=/f/work/poop/kuailebianbian_work/tools/flutter/flutter/bin
JAVA=/f/work/poop/kuailebianbian_work/tools/jdk21
ADB=/f/dev/android-sdk/platform-tools/adb.exe

export PATH="$FLUTTER:$PATH" JAVA_HOME="$JAVA"

restore_hooks() {
  [[ -d "$CACHE/sqlite3" ]] || return 0
  mkdir -p "$DST/.dart_tool/hooks_runner/shared"
  rm -rf "$DST/.dart_tool/hooks_runner/shared/sqlite3"
  cp -a "$CACHE/sqlite3" "$DST/.dart_tool/hooks_runner/shared/"
}

if [[ -d "$DST/.dart_tool/hooks_runner/shared/sqlite3" ]]; then
  mkdir -p "$CACHE"
  rm -rf "$CACHE/sqlite3"
  cp -a "$DST/.dart_tool/hooks_runner/shared/sqlite3" "$CACHE/"
fi

rm -rf "$DST"
mkdir -p "$DST"
cp -a "$SRC"/lib "$SRC"/test "$SRC"/tool "$SRC"/web "$SRC"/android "$DST"/
cp -a "$SRC"/pubspec.yaml "$SRC"/pubspec.lock "$SRC"/analysis_options.yaml "$SRC"/.metadata "$DST"/
rm -rf "$DST"/android/.gradle "$DST"/android/app/build "$DST"/android/build
restore_hooks

cd "$DST"
flutter pub get
restore_hooks
[[ -d "$DST/.dart_tool/hooks_runner/shared/sqlite3/build" ]] || {
  echo "!! 缺 sqlite3 原生库缓存（$CACHE/sqlite3），构建会去 github 下载并超时" >&2
  exit 1
}
# 分 ABI 出包：手机 arm64、模拟器 x86_64，各装各的那份，包体也小一截
flutter build apk --release --split-per-abi

OUT="$DST/build/app/outputs/flutter-apk"
ls -lh "$OUT"/*.apk

[[ "${1:-}" == --no-install ]] && exit 0

# 每台设备按自己的 abi 装对应包
for serial in $("$ADB" devices | awk 'NR>1 && $2=="device" {print $1}'); do
  abi=$("$ADB" -s "$serial" shell getprop ro.product.cpu.abi | tr -d '\r')
  apk="$OUT/app-$abi-release.apk"
  if [[ -f "$apk" ]]; then
    echo ">> $serial ($abi)"
    "$ADB" -s "$serial" install -r "$apk"
  else
    echo "!! $serial 的 abi=$abi 没有对应 apk，跳过"
  fi
done
