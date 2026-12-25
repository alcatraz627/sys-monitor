#!/bin/bash
# Build the desktop widgets and place them inside an app bundle.
#
#   Widget/build-widget.sh <path to .app>
#   Widget/build-widget.sh --preview <folder>   draw them to images instead
#
# How a widget is built without Xcode is in the kit's build.sh.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${ROOT}/Sources/sys-monitor"
source "${ROOT}/tools/sdk.sh"
source "${ROOT}/Vendor/ClaudeMacWidget/build.sh"

W_MODULE=SysMonitorWidget
W_ID=dev.sys-monitor.menubar.widget
W_NAME=sys-monitor
W_VERSION="$(cat "${ROOT}/VERSION")"
W_WORK="${ROOT}/.build"
W_ICON="${ROOT}/Resources/AppIcon.icns"
# The history, what the app writes for its widgets, and what each app costs.
W_READS=("/Library/Application Support/sys-monitor/")
W_INTENTS=("LookAgain|Look again")
# The app's own sources, so both read memory, storage and history one way.
W_SOURCES=(
    "${ROOT}/Widget/SysMonitorWidget.swift"
    "${ROOT}/Widget/MoreWidgets.swift"
    "${ROOT}/Vendor/ClaudeMacWidget/WidgetParts.swift"
    "${ROOT}/Vendor/ClaudeMacKit/AppCost.swift"
    "${SRC}/Model/Raw.swift"
    "${SRC}/Model/Samples.swift"
    "${SRC}/Sampling/Sampler.swift"
    "${SRC}/Sampling/RateMath.swift"
    "${SRC}/Sampling/MemorySampler.swift"
    "${SRC}/Sampling/DiskSpaceSampler.swift"
    "${SRC}/Sampling/BatterySampler.swift"
    "${SRC}/Sampling/HistoryStore.swift"
    "${SRC}/Sampling/WidgetState.swift"
    "${SRC}/Sampling/Felt.swift"
)

if [[ "${1:-}" == "--preview" ]]; then
    widget_preview "${2:?usage: Widget/build-widget.sh --preview <folder>}" "${ROOT}/Widget/Preview.swift"
else
    widget_build "${1:?usage: Widget/build-widget.sh <path to .app>}"
fi
