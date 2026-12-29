#!/usr/bin/env bash
# 出包装手机：本工程路径含中文，AGP 在配置阶段直接抛错（overridePathCheck 不解），
# 所以把源码镜像到纯 ASCII 目录再构建。改完代码重复跑这一个脚本即可。
# 用法: bash tool/phone_build.sh [--no-install] [--no-cloud] [--arm64-only]
# 可通过环境变量 CLOUD_APK_DIR 覆盖云端归档目录（默认: /g/我的云端硬盘/日程APK）
set -euo pipefail

NO_INSTALL=0
NO_CLOUD=0
ARM64_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --no-install) NO_INSTALL=1 ;;
    --no-cloud) NO_CLOUD=1 ;;
    --arm64-only) ARM64_ONLY=1 ;;
    *)
      echo "未知参数: $arg" >&2
      echo "用法: bash tool/phone_build.sh [--no-install] [--no-cloud] [--arm64-only]" >&2
      exit 1
      ;;
  esac
done

CLOUD_APK_DIR="${CLOUD_APK_DIR:-/g/我的云端硬盘/日程APK}"

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# 构建前核对 pubspec.yaml 与 app_version.dart 版本真源一致，防止发版漏同步
PUBSPEC_VER="$(sed -n 's/^version: *\([^[:space:]]*\).*/\1/p' "$SRC/pubspec.yaml" | head -n 1 | tr -d '\r')"
DART_VER_NAME="$(sed -n "s/.*versionName = '\([^']*\)'.*/\1/p" "$SRC/lib/core/constants/app_version.dart" 2>/dev/null | head -n 1 | tr -d '\r')"
DART_BUILD_NUM="$(sed -n 's/.*buildNumber = \([0-9]*\).*/\1/p' "$SRC/lib/core/constants/app_version.dart" 2>/dev/null | head -n 1 | tr -d '\r')"
if [[ -n "$PUBSPEC_VER" && -n "$DART_VER_NAME" && -n "$DART_BUILD_NUM" && "$PUBSPEC_VER" != "${DART_VER_NAME}+${DART_BUILD_NUM}" ]]; then
  echo "!! 版本号不一致: pubspec.yaml=$PUBSPEC_VER vs app_version.dart=${DART_VER_NAME}+${DART_BUILD_NUM}" >&2
  echo "   请运行 .\\slotline\\tool\\bump_version.ps1 同步后再构建" >&2
  exit 1
fi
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
BUILD_ARGS=(apk --release --split-per-abi)
[[ "$ARM64_ONLY" -eq 1 ]] && BUILD_ARGS+=(--target-platform android-arm64)
flutter build "${BUILD_ARGS[@]}"

OUT="$DST/build/app/outputs/flutter-apk"
ls -lh "$OUT"/*.apk

sync_cloud_apk() {
  [[ "$NO_CLOUD" -eq 1 ]] && return 0
  local arm64_apk="$OUT/app-arm64-v8a-release.apk"
  if [[ ! -f "$arm64_apk" ]]; then
    echo "!! 未找到 $arm64_apk，跳过云盘归档"
    return 0
  fi
  local cloud_parent
  cloud_parent="$(dirname "$CLOUD_APK_DIR")"
  if [[ ! -d "$cloud_parent" ]]; then
    echo "!! 未检测到云盘目录 ($cloud_parent)，跳过云盘归档"
    return 0
  fi
  mkdir -p "$CLOUD_APK_DIR"
  local app_ver stamp dst_apk h1 h2
  app_ver="$(sed -n 's/^version: *\([^+[:space:]]*\).*/\1/p' "$DST/pubspec.yaml" | head -n 1 | tr -d '\r')"
  app_ver="${app_ver:-0.1.0}"
  stamp="$(date +%Y%m%d_%H%M)"
  dst_apk="$CLOUD_APK_DIR/slotline-v${app_ver}-arm64-v8a_${stamp}.apk"
  cp -f "$arm64_apk" "$dst_apk"
  h1="$(sha256sum "$arm64_apk" | awk '{print $1}')"
  h2="$(sha256sum "$dst_apk" | awk '{print $1}')"
  if [[ "$h1" != "$h2" ]]; then
    echo "!! 云盘 APK 校验失败: $h1 != $h2" >&2
    return 1
  fi
  echo ">> 已归档至云盘: $dst_apk (SHA256: $h2)"
}

sync_cloud_apk

[[ "$NO_INSTALL" -eq 1 ]] && exit 0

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
