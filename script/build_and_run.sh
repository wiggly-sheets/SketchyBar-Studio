#!/usr/bin/env bash
set -euo pipefail

APP_NAME="SketchyBarStudio"
BUNDLE_ID="app.codex.SketchyBarStudio"
MIN_SYSTEM_VERSION="14.0"

# Liquid Glass lives in the macOS 26 SDK and later. The app still runs on
# macOS 14, but the build needs a recent SDK to compile the gated code.
# check_sdk sets SDK_VERSION for the stamp/verify steps below.
check_sdk() {
  SDK_VERSION="$(/usr/bin/xcrun --sdk macosx --show-sdk-version 2>/dev/null || true)"
  local sdk_major="${SDK_VERSION%%.*}"
  if [[ ! "$sdk_major" =~ ^[0-9]+$ ]] || (( sdk_major < 26 )); then
    echo "SketchyBar Studio needs the macOS 26 SDK or later to build; found ${SDK_VERSION:-an unknown SDK}." >&2
    return 1
  fi
}

# Hidden gate for CI: --check-sdk runs only the SDK check above and exits
# 0/1 without building. It is deliberately absent from the usage line.
if [[ "${1:-}" == "--check-sdk" ]]; then
  if check_sdk; then
    exit 0
  else
    exit 1
  fi
fi

check_sdk || exit 2

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_ICON="$ROOT_DIR/Assets/SketchyBarStudio.icns"

APP_VERSION="${SKETCHYBAR_STUDIO_VERSION:-}"
if [[ -z "$APP_VERSION" ]]; then
  APP_VERSION="$(git -C "$ROOT_DIR" describe --tags --exact-match 2>/dev/null | sed 's/^v//' || true)"
fi
APP_VERSION="${APP_VERSION:-0.0.0}"
APP_VERSION="${APP_VERSION#v}"
APP_BUILD="${SKETCHYBAR_STUDIO_BUILD:-$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)}"

# A version may carry a prerelease suffix, such as 1.0.0-test, because the
# release tooling stamps the version it was given.
if ! "$ROOT_DIR/script/check-version.sh" "$APP_VERSION"; then
  echo "invalid app version '$APP_VERSION' (expected X.Y.Z)" >&2
  exit 2
fi

if [[ ! "$APP_BUILD" =~ ^[0-9]+$ ]]; then
  echo "invalid app build '$APP_BUILD' (expected an integer)" >&2
  exit 2
fi

# The flag is read here and nowhere else; every later step reads MODE, and
# MODE is the name without its leading dashes.
MODE="${1:-run}"
MODE="${MODE#--}"
SWIFT_CONFIGURATION="debug"
UNIVERSAL_BUILD="false"
BUNDLE_ARCH=""

case "$MODE" in
  run | package) ;;
  universal-package)
    SWIFT_CONFIGURATION="release"
    UNIVERSAL_BUILD="true"
    ;;
  arm-package)
    SWIFT_CONFIGURATION="release"
    BUNDLE_ARCH="arm64"
    ;;
  intel-package)
    SWIFT_CONFIGURATION="release"
    BUNDLE_ARCH="x86_64"
    ;;
  *)
    echo "usage: $0 [run|--package|--universal-package|--arm-package|--intel-package]" >&2
    exit 2
    ;;
esac

# Each build gets its own folder, so the bundles never overwrite each other and
# the app keeps its name inside its disk image. A run writes to dist/debug/
# and --package writes to dist/package/, so neither replaces the universal
# bundle of `make app`.
BUNDLE_DIR="$DIST_DIR"
if [[ -n "$BUNDLE_ARCH" ]]; then
  BUNDLE_DIR="$DIST_DIR/$BUNDLE_ARCH"
elif [[ "$MODE" == "package" ]]; then
  BUNDLE_DIR="$DIST_DIR/package"
elif [[ "$MODE" != "universal-package" ]]; then
  BUNDLE_DIR="$DIST_DIR/debug"
fi
APP_BUNDLE="$BUNDLE_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"

# Swift 6.4's SwiftPM records the deployment target in the sdk field of
# LC_BUILD_VERSION. macOS decides from that field whether an app gets the
# Liquid Glass design, so stamp the SDK the binary was really built with.
stamp_linker_sdk() {
  local binary="$1"
  local stamped="${binary}.sdk-stamped"
  /usr/bin/vtool -set-build-version macos "$MIN_SYSTEM_VERSION" "$SDK_VERSION" \
    -replace -output "$stamped" "$binary"
  mv "$stamped" "$binary"
  chmod +x "$binary"
}

# A build that fails leaves a half assembled copy behind, so the staged copy
# goes away on any exit that did not complete the swap into the bundle.
cleanup_staged() {
  if [[ -n "${STAGED_BUNDLE:-}" ]]; then
    rm -rf "$STAGED_BUNDLE"
  fi
}
trap cleanup_staged EXIT

build_bundle() {
  local -a args
  args=(build --configuration "$SWIFT_CONFIGURATION")
  if [[ "$UNIVERSAL_BUILD" == "true" ]]; then
    args+=(--arch arm64 --arch x86_64)
  elif [[ -n "$BUNDLE_ARCH" ]]; then
    args+=(--arch "$BUNDLE_ARCH")
  fi

  # --show-bin-path prints the folder without compiling, so the build runs once.
  BUILD_DIR="$(swift "${args[@]}" --show-bin-path)"
  swift "${args[@]}"
  BUILD_BINARY="$BUILD_DIR/$APP_NAME"

  # Assemble beside the bundle and move it in at the end, so a failed build
  # leaves the bundle that is already there untouched.
  local staged_macos staged_resources staged_binary staged_plist
  STAGED_BUNDLE="$APP_BUNDLE.tmp"
  staged_macos="$STAGED_BUNDLE/Contents/MacOS"
  staged_resources="$STAGED_BUNDLE/Contents/Resources"
  staged_binary="$staged_macos/$APP_NAME"
  staged_plist="$STAGED_BUNDLE/Contents/Info.plist"

  rm -rf "$STAGED_BUNDLE"
  mkdir -p "$staged_macos" "$staged_resources"
  cp "$BUILD_BINARY" "$staged_binary"
  chmod +x "$staged_binary"
  stamp_linker_sdk "$staged_binary"
  if [[ -f "$APP_ICON" ]]; then
    cp "$APP_ICON" "$staged_resources/SketchyBarStudio.icns"
  fi

  cat >"$staged_plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>SketchyBar Studio</string>
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$APP_BUILD</string>
  <key>CFBundleIconFile</key>
  <string>SketchyBarStudio</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

  # SwiftPM ad-hoc signs the standalone executable. Re-sign the completed
  # bundle so Info.plist and resources are sealed by one coherent identity.
  /usr/bin/codesign --force --sign - --identifier "$BUNDLE_ID" "$STAGED_BUNDLE"

  rm -rf "$APP_BUNDLE"
  mv "$STAGED_BUNDLE" "$APP_BUNDLE"
  STAGED_BUNDLE=""
}

verify_bundle() {
  test -x "$APP_BINARY"
  test -f "$INFO_PLIST"
  test -f "$APP_RESOURCES/SketchyBarStudio.icns"
  /usr/bin/plutil -lint "$INFO_PLIST" >/dev/null

  # The app must not opt out of the system design, and the linked SDK must
  # be the real one or macOS renders the pre-Liquid-Glass appearance.
  if /usr/bin/plutil -extract UIDesignRequiresCompatibility raw "$INFO_PLIST" >/dev/null 2>&1; then
    echo "Info.plist opts out of the current system design" >&2
    exit 1
  fi
  local stamped_sdks
  stamped_sdks="$(/usr/bin/vtool -show-build "$APP_BINARY" | awk '/^[[:space:]]*sdk / { print $2 }' | sort -u)"
  if [[ "$stamped_sdks" != "$SDK_VERSION" ]]; then
    echo "the bundle records SDK ${stamped_sdks:-unknown}, expected $SDK_VERSION" >&2
    exit 1
  fi

  /usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"
}

open_app() {
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  package | universal-package | arm-package | intel-package)
    build_bundle
    verify_bundle
    echo "$APP_BUNDLE"
    ;;
  run)
    build_bundle
    open_app
    ;;
esac
