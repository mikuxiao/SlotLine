#!/usr/bin/env bash
# 出包装手机：本工程路径含中文，AGP 在配置阶段直接抛错（overridePathCheck 不解），
# 所以把源码镜像到纯 ASCII 目录再构建。改完代码重复跑这一个脚本即可。
# 用法: bash tool/phone_build.sh [--no-install]
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DST=/f/work/calendar_build/app
# sqlite3 3.x 通过 pubspec.yaml 的 hook 镜像下载原生库，并校验固定 SHA-256。
# 下载结果落在 $DST/.dart_tool/hooks_runner/shared，会被下面的 rm -rf 一起抹掉，
# 所以先存到镜像目录外，pub get 后放回；缓存仅用于加速，缺失时由 hook 下载。
CACHE=/f/work/calendar_build/hooks_shared
# 工具链实体在 F:\work\poop开发（中文），而 Gradle 与 SDK 内的 flutter 插件都按 Latin-1 读
# local.properties 的 flutter.sdk，路径必须纯 ASCII → 走目录联接（mklink /J，首次自动建）。
# 必须调 flutter.bat：git-bash 版 bin/flutter 会 readlink 解开联接，又写回中文真实路径。
TOOLS=/f/work/calendar_build/tools
REAL_TOOLS='F:\work\poop开发\kuailebianbian_work\tools'
[[ -d "$TOOLS/flutter/bin" ]] || { mkdir -p "$TOOLS"; cmd //c "mklink /J $(cygpath -w "$TOOLS")\\flutter $REAL_TOOLS\\flutter\\flutter" >/dev/null; }
[[ -d "$TOOLS/jdk21/bin" ]] || { mkdir -p "$TOOLS"; cmd //c "mklink /J $(cygpath -w "$TOOLS")\\jdk21 $REAL_TOOLS\\jdk21" >/dev/null; }
flutter() { "$TOOLS/flutter/bin/flutter.bat" "$@"; }
JAVA=$TOOLS/jdk21
ADB=/f/dev/android-sdk/platform-tools/adb.exe

export JAVA_HOME="$(cygpath -w "$JAVA")"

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
