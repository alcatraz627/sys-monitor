#!/bin/bash
# Build the desktop widget and place it inside an app bundle.
#
#   Widget/build-widget.sh <path to .app>
#   Widget/build-widget.sh --preview <folder>   draw it to images instead
#
# A widget is an app extension: a small sandboxed program that lives in the
# app's PlugIns folder and that macOS launches on its own schedule. Xcode
# normally builds one. This does the same by hand with swiftc, so the project
# keeps building with the command line tools alone.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${ROOT}/Sources/sys-monitor"
source "${ROOT}/tools/sdk.sh"
SDK="${SDKROOT:-$(xcrun --show-sdk-path)}"

# The app's own sources, so both read memory, storage and history one way.
SOURCES=(
    "${ROOT}/Widget/SysMonitorWidget.swift"
    "${SRC}/Model/Raw.swift"
    "${SRC}/Model/Samples.swift"
    "${SRC}/Sampling/Sampler.swift"
    "${SRC}/Sampling/RateMath.swift"
    "${SRC}/Sampling/MemorySampler.swift"
    "${SRC}/Sampling/DiskSpaceSampler.swift"
    "${SRC}/Sampling/BatterySampler.swift"
    "${SRC}/Sampling/HistoryStore.swift"
)
COMMON=(-parse-as-library -module-name SysMonitorWidget -target arm64-apple-macos14.0 -sdk "${SDK}")

if [[ "${1:-}" == "--preview" ]]; then
    OUT="${2:?usage: Widget/build-widget.sh --preview <folder>}"
    mkdir -p "${OUT}" "${ROOT}/.build"
    swiftc -Onone "${COMMON[@]}" -D WIDGET_PREVIEW "${SOURCES[@]}" "${ROOT}/Widget/Preview.swift" \
        -o "${ROOT}/.build/widget-preview"
    exec "${ROOT}/.build/widget-preview" "${OUT}"
fi

APP="${1:?usage: Widget/build-widget.sh <path to .app>}"
APPEX="${APP}/Contents/PlugIns/SysMonitorWidget.appex"
VERSION="$(cat "${ROOT}/VERSION")"
mkdir -p "${APPEX}/Contents/MacOS"
cp -f "${ROOT}/Widget/Info.plist" "${APPEX}/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "${VERSION}" "${APPEX}/Contents/Info.plist"
plutil -replace CFBundleVersion -string "${VERSION}" "${APPEX}/Contents/Info.plist"

# -application-extension restricts the build to APIs an extension may call.
# The entry point is NSExtensionMain, which hands control to WidgetKit.
swiftc -O "${COMMON[@]}" -application-extension \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "${SOURCES[@]}" -o "${APPEX}/Contents/MacOS/SysMonitorWidget"

# macOS only loads a widget that is sandboxed, so the extension is signed with
# its entitlements first; the app that contains it is signed by the caller.
codesign --force --sign - \
    --entitlements "${ROOT}/Widget/Widget.entitlements" "${APPEX}"
echo "[widget] built -> ${APPEX}"
