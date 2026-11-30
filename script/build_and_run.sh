#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="Hush"
BUNDLE_ID="local.hushfocus.Hush"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_BINARY="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
SIGN_IDENTITY="${HUSH_SIGN_IDENTITY:--}"
UPDATE_FEED="${HUSH_UPDATE_FEED_URL:-}"
UPDATE_KEY="${HUSH_UPDATE_PUBLIC_KEY:-}"
UPDATE_BUILD_DIR="$ROOT_DIR/.build/update-enabled"
BUILD_OPTIONS=()
SIGN_OPTIONS=(--force --sign "$SIGN_IDENTITY")
APP_SIGN_OPTIONS=()

case "$MODE" in
  run|--debug|--logs|--telemetry|--verify) ;;
  --package) BUILD_OPTIONS=(-c release --arch arm64 --arch x86_64) ;;
  *)
    echo "Usage: $0 [--package|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac

cd "$ROOT_DIR"
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.build/clang-cache"

if [[ -n "$UPDATE_FEED" || -n "$UPDATE_KEY" ]]; then
  if [[ ! "$UPDATE_FEED" =~ ^https://[^[:space:]/?#]+/[^[:space:]]+$ || ! "$UPDATE_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
    echo 'Set both an HTTPS HUSH_UPDATE_FEED_URL and a Sparkle EdDSA HUSH_UPDATE_PUBLIC_KEY.' >&2
    exit 2
  fi
  export HUSH_ENABLE_UPDATER=1
fi

if [[ -n "${HUSH_SIGN_KEYCHAIN:-}" ]]; then
  SIGN_OPTIONS+=(--keychain "$HUSH_SIGN_KEYCHAIN")
fi
if [[ "$SIGN_IDENTITY" == 'Developer ID Application: '* ]]; then
  SIGN_OPTIONS+=(--options runtime --timestamp)
  APP_SIGN_OPTIONS=(--entitlements "$ROOT_DIR/script/Hush.entitlements")
elif [[ -n "$UPDATE_FEED" ]]; then
  echo 'Update-enabled packages require a Developer ID Application signing identity.' >&2
  exit 2
fi

if [[ "${HUSH_SWIFTPM_NO_SANDBOX:-0}" == 1 ]]; then
  BUILD_OPTIONS+=(--disable-sandbox)
fi
if [[ "${HUSH_ENABLE_UPDATER:-0}" == 1 ]]; then
  BUILD_OPTIONS+=(--scratch-path "$UPDATE_BUILD_DIR")
fi
swift build ${BUILD_OPTIONS[@]+"${BUILD_OPTIONS[@]}"}
BIN_DIR="$(swift build --show-bin-path ${BUILD_OPTIONS[@]+"${BUILD_OPTIONS[@]}"})"

mkdir -p "$DIST_DIR"
STAGING_DIR="$(mktemp -d "$DIST_DIR/.staging.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT
STAGED_BUNDLE="$STAGING_DIR/$APP_NAME.app"
mkdir -p "$STAGED_BUNDLE/Contents/"{MacOS,Resources}
cp "$BIN_DIR/$APP_NAME" "$STAGED_BUNDLE/Contents/MacOS/$APP_NAME"
INFO_PLIST="$STAGED_BUNDLE/Contents/Info.plist"
cp "$ROOT_DIR/script/Info.plist" "$INFO_PLIST"
if [[ -n "${HUSH_MARKETING_VERSION:-}" ]]; then
  /usr/bin/plutil -replace CFBundleShortVersionString -string "$HUSH_MARKETING_VERSION" "$INFO_PLIST"
fi
if [[ -n "${HUSH_BUILD_VERSION:-}" ]]; then
  /usr/bin/plutil -replace CFBundleVersion -string "$HUSH_BUILD_VERSION" "$INFO_PLIST"
fi

if [[ "${HUSH_ENABLE_UPDATER:-0}" == 1 ]]; then
  SPARKLE_ARTIFACTS=("$UPDATE_BUILD_DIR"/artifacts/*/Sparkle)
  if [[ "${#SPARKLE_ARTIFACTS[@]}" != 1 || ! -d "${SPARKLE_ARTIFACTS[0]}" ]]; then
    echo 'Expected one Sparkle artifact in the updater-enabled SwiftPM build.' >&2
    exit 1
  fi
  SPARKLE_ARTIFACT="${SPARKLE_ARTIFACTS[0]}"
  SPARKLE="$SPARKLE_ARTIFACT/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
  FRAMEWORK="$STAGED_BUNDLE/Contents/Frameworks/Sparkle.framework"
  if [[ ! -d "$SPARKLE" ]]; then
    echo 'The Sparkle framework is missing from the resolved SwiftPM artifacts.' >&2
    exit 1
  fi
  mkdir -p "$STAGED_BUNDLE/Contents/Frameworks"
  /usr/bin/ditto "$SPARKLE" "$FRAMEWORK"
  cp "$SPARKLE_ARTIFACT/LICENSE" "$STAGED_BUNDLE/Contents/Resources/Sparkle-LICENSE.txt"
  SPARKLE_VERSION="$FRAMEWORK/Versions/B"
  /usr/bin/codesign "${SIGN_OPTIONS[@]}" "$SPARKLE_VERSION/XPCServices/Installer.xpc"
  /usr/bin/codesign "${SIGN_OPTIONS[@]}" --preserve-metadata=entitlements "$SPARKLE_VERSION/XPCServices/Downloader.xpc"
  /usr/bin/codesign "${SIGN_OPTIONS[@]}" "$SPARKLE_VERSION/Autoupdate"
  /usr/bin/codesign "${SIGN_OPTIONS[@]}" "$SPARKLE_VERSION/Updater.app"
  /usr/bin/codesign "${SIGN_OPTIONS[@]}" "$FRAMEWORK"
fi

if [[ -n "$UPDATE_FEED" ]]; then
  /usr/bin/plutil -insert SUFeedURL -string "$UPDATE_FEED" "$INFO_PLIST"
  /usr/bin/plutil -insert SUPublicEDKey -string "$UPDATE_KEY" "$INFO_PLIST"
  /usr/bin/plutil -insert SUEnableAutomaticChecks -bool NO "$INFO_PLIST"
  /usr/bin/plutil -insert SUAllowsAutomaticUpdates -bool NO "$INFO_PLIST"
  /usr/bin/plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$INFO_PLIST"
  /usr/bin/plutil -insert SURequireSignedFeed -bool YES "$INFO_PLIST"
  /usr/bin/plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$INFO_PLIST"
fi

ICONSET="$STAGING_DIR/Hush.iconset"
mkdir "$ICONSET"
ICON_SOURCE="$ROOT_DIR/Assets/HushIcon.png"
for SIZE in 16 32 128 256 512; do
  DOUBLE_SIZE=$(( SIZE * 2 ))
  /usr/bin/sips -z "$SIZE" "$SIZE" "$ICON_SOURCE" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
  /usr/bin/sips -z "$DOUBLE_SIZE" "$DOUBLE_SIZE" "$ICON_SOURCE" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns "$ICONSET" -o "$STAGED_BUNDLE/Contents/Resources/Hush.icns"
/usr/bin/codesign "${SIGN_OPTIONS[@]}" ${APP_SIGN_OPTIONS[@]+"${APP_SIGN_OPTIONS[@]}"} "$STAGED_BUNDLE"
/usr/bin/codesign --verify --deep --strict "$STAGED_BUNDLE"

# Relaunch only this checkout's app. Other installed copies may have the same name.
if [[ "$MODE" != --package ]]; then
  for PID in $(pgrep -x "$APP_NAME" || true); do
    if [[ "$(ps -p "$PID" -o comm=)" == "$APP_BINARY" ]]; then
      kill "$PID" 2>/dev/null || true
      for _ in {1..48}; do
        kill -0 "$PID" 2>/dev/null || break
        sleep 0.25
      done
      if kill -0 "$PID" 2>/dev/null; then
        echo "Hush is still quitting. Try again after it has restored desktop settings." >&2
        exit 1
      fi
    fi
  done
fi
rm -rf "$APP_BUNDLE"
mv "$STAGED_BUNDLE" "$APP_BUNDLE"

case "$MODE" in
  --package)
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$DIST_DIR/Hush-macOS.zip"
    echo "$DIST_DIR/Hush-macOS.zip"
    ;;
  --debug) lldb -- "$APP_BINARY" ;;
  --logs)
    /usr/bin/open -n "$APP_BUNDLE"
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry)
    /usr/bin/open -n "$APP_BUNDLE"
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify)
    /usr/bin/open -n "$APP_BUNDLE"
    sleep 1
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  run) /usr/bin/open -n "$APP_BUNDLE" ;;
esac
