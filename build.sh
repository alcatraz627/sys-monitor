#!/bin/bash
# Build sys-monitor.app from the SwiftPM workspace.
#
# SPM emits a bare executable under .build/<config>/. An icon, a bundle id and
# open-at-login all need a real .app, so this script wraps the executable into
# one, writes the version from VERSION into it, and signs it
# (Vendor/ClaudeMacWidget/sign.sh says how).
#
# Usage:
#   ./build.sh                  release build, assembles ./sys-monitor.app
#   ./build.sh debug            debug build
#   ./build.sh --run            build + open ./sys-monitor.app
#   ./build.sh --dev            build + launch an ISOLATED dev instance
#                               (.build/dev/sys-monitor-dev.app, distinct bundle
#                               id + executable, auto-quits after a timeout) —
#                               never touches ./sys-monitor.app, so your own
#                               running instance is left alone
#   ./build.sh --dev-stop       quit the isolated dev instance (only it)
#
# Why --dev exists: re-signing/overwriting ./sys-monitor.app in place SIGKILLs a
# running instance (invalidated code signature), and a path-based pkill of the
# shared bundle kills your real widget too. --dev keeps all of that off in a
# separate bundle that also self-terminates, so it can't be left running.

set -euo pipefail
cd "$(dirname "$0")"

# Vendor/ClaudeMacKit is a copy of the kit. When the kit sits beside this repo,
# say so if the copy has drifted. A warning only: a fresh clone has no kit.
if [[ -x ../claude-mac-kit/scripts/kit-sync.sh ]]; then
    ../claude-mac-kit/scripts/kit-sync.sh --check "$(pwd)" >/dev/null ||
        echo "[build] WARN: Vendor/ClaudeMacKit differs from ../claude-mac-kit; run ../claude-mac-kit/scripts/kit-sync.sh"
fi

# The newest SDK cannot build SwiftUI with the command line tools alone.
source tools/sdk.sh
source Vendor/ClaudeMacWidget/sign.sh   # app_sign, so macOS keeps the permissions it was given

APP_NAME="sys-monitor"
VERSION="$(cat VERSION)"
stamp() {   # <Info.plist>: VERSION is the one place the version is written
    plutil -replace CFBundleShortVersionString -string "${VERSION}" "$1"
    plutil -replace CFBundleVersion -string "${VERSION}" "$1"
}
APP_DIR="${APP_NAME}.app"
EXEC_NAME="${APP_NAME}"

# Isolated dev bundle — distinct dir, executable name, and bundle id so neither
# launch nor pkill ever collides with the real ./sys-monitor.app.
DEV_DIR=".build/dev/sys-monitor-dev.app"
DEV_EXEC="sys-monitor-dev"
DEV_AUTOQUIT="${SYSMON_DEV_AUTOQUIT:-600}"   # seconds; the can't-be-left-running guard

# Where the app is actually launched from. Building only ./sys-monitor.app is
# what let the installed copy sit four months stale while every build looked
# like it had shipped: the repo copy updated, the one in ~/Applications did not,
# and that is the one Spotlight, the Dock and launch-at-login all resolve.
INSTALL_DIR="${HOME}/Applications/${APP_NAME}.app"

CONFIG="release"
RUN_AFTER=0
DEV=0
DEV_STOP=0
INSTALL=0
for arg in "$@"; do
    case "$arg" in
        debug)      CONFIG="debug" ;;
        release)    CONFIG="release" ;;
        --run)      RUN_AFTER=1 ;;
        --install)  INSTALL=1 ;;
        --dev)      DEV=1 ;;
        --dev-stop) DEV_STOP=1 ;;
        *) echo "Unknown arg: $arg"; exit 2 ;;
    esac
done

# --- Isolated dev modes (exit before touching ./sys-monitor.app) ---

if [[ "${DEV_STOP}" -eq 1 ]]; then
    if pkill -f "${DEV_EXEC}" 2>/dev/null; then
        echo "[build] dev instance stopped"
    else
        echo "[build] no dev instance running"
    fi
    exit 0
fi

if [[ "${DEV}" -eq 1 ]]; then
    echo "[build] Compiling ${APP_NAME} (debug, dev)"
    swift build -c debug --product "${APP_NAME}"
    DEV_BIN=".build/debug/${APP_NAME}"
    test -x "${DEV_BIN}" || { echo "[build] FAIL: ${DEV_BIN} missing"; exit 1; }

    echo "[build] Assembling isolated ${DEV_DIR}"
    rm -rf "${DEV_DIR}"
    mkdir -p "${DEV_DIR}/Contents/MacOS"
    cp -f "${DEV_BIN}" "${DEV_DIR}/Contents/MacOS/${DEV_EXEC}"
    # Distinct bundle id (so LaunchServices launches a NEW instance instead of
    # focusing the real app) + matching executable name in the plist. The links are
    # its own too, or macOS may open the dev copy for a sysmonitor:// link.
    sed -e 's#dev\.sys-monitor\.menubar#dev.sys-monitor.menubar.dev#' \
        -e "s#<string>${APP_NAME}</string>#<string>${DEV_EXEC}</string>#" \
        -e 's#<string>sysmonitor</string>#<string>sysmonitor-dev</string>#' \
        Resources/Info.plist > "${DEV_DIR}/Contents/Info.plist"
    stamp "${DEV_DIR}/Contents/Info.plist"
    codesign --force --sign - "${DEV_DIR}" >/dev/null 2>&1 || true

    pkill -f "${DEV_EXEC}" 2>/dev/null || true   # only ever matches the dev exec
    sleep 0.3
    echo "[build] Launching isolated dev instance (auto-quits in ${DEV_AUTOQUIT}s)"
    open "${DEV_DIR}" --args --dev-autoquit "${DEV_AUTOQUIT}"
    echo "[build] dev up; stop anytime: ./build.sh --dev-stop  (or it self-quits)"
    exit 0
fi

echo "[build] Compiling ${APP_NAME} (${CONFIG})"
swift build -c "${CONFIG}" --product "${APP_NAME}"

BIN_PATH=".build/${CONFIG}/${APP_NAME}"
test -x "${BIN_PATH}" || { echo "[build] FAIL: expected binary missing: ${BIN_PATH}"; exit 1; }

echo "[build] Assembling ${APP_DIR}"
mkdir -p "${APP_DIR}/Contents/MacOS"
mkdir -p "${APP_DIR}/Contents/Resources"
cp -f "${BIN_PATH}" "${APP_DIR}/Contents/MacOS/${EXEC_NAME}"
cp -f Resources/Info.plist "${APP_DIR}/Contents/Info.plist"
stamp "${APP_DIR}/Contents/Info.plist"
# The app icon, made from assets/icon.svg by assets/make-icon.sh.
cp -f Resources/AppIcon.icns "${APP_DIR}/Contents/Resources/AppIcon.icns"
# Read by Settings > About, so the notes shown are the ones for this build.
cp -f CHANGELOG.md "${APP_DIR}/Contents/Resources/CHANGELOG.md"
# Read by Settings > Docs: a file here is a tab there.
rsync -a --delete docs/guide/ "${APP_DIR}/Contents/Resources/Guide/"

app_sign "${APP_DIR}"

echo "[build] OK -> ${APP_DIR}"

# Warn whenever the installed copy is older than what was just built, whether or
# not --install was passed. A silent divergence here reads as "the fix did not
# work" and sends you back into the code.
# Compare what the compiler made. The bundles' own copies differ in date and in
# signature right after a successful install, and a warning that is always there
# stops meaning anything.
if [[ "${INSTALL}" -eq 0 && -x "${INSTALL_DIR}/Contents/MacOS/${EXEC_NAME}" ]]; then
    if [[ "$(shasum < "${BIN_PATH}")" != "$(cat "${INSTALL_DIR}/Contents/Resources/build.sum" 2>/dev/null)" ]]; then
        echo "[build] STALE: ${INSTALL_DIR} differs from this build."
        echo "[build]        That is the copy Spotlight and launch-at-login use."
        echo "[build]        Run: ./build.sh --install"
    fi
fi

if [[ "${INSTALL}" -eq 1 ]]; then
    echo "[build] Installing -> ${INSTALL_DIR}"
    pkill -f "${INSTALL_DIR}/Contents/MacOS/${EXEC_NAME}" 2>/dev/null || true
    # It quits in its own time, so wait for it. One that never does is stopped.
    for _ in {1..30}; do
        pgrep -f "${INSTALL_DIR}/Contents/MacOS/${EXEC_NAME}" >/dev/null || break
        sleep 0.1
    done
    pkill -9 -f "${INSTALL_DIR}/Contents/MacOS/${EXEC_NAME}" 2>/dev/null || true
    mkdir -p "$(dirname "${INSTALL_DIR}")"
    rsync -a --delete "${APP_DIR}/" "${INSTALL_DIR}/"
    shasum < "${BIN_PATH}" > "${INSTALL_DIR}/Contents/Resources/build.sum"
    # The widget goes into the installed copy only. Two bundles carrying the
    # same widget would both register it, and macOS would pick one arbitrarily.
    # A widget that fails to build must not stop the app from installing.
    Widget/build-widget.sh "${INSTALL_DIR}" || echo "[build] WARN: widget not built; app installed without it"
    app_sign "${INSTALL_DIR}"
    echo "[build] installed; relaunch with: open ${INSTALL_DIR}"
fi

if [[ "${RUN_AFTER}" -eq 1 ]]; then
    echo "[build] Launching ${APP_DIR}"
    pkill -f "${APP_DIR}/Contents/MacOS/${EXEC_NAME}" 2>/dev/null || true
    sleep 0.3
    # Without --here it opens the installed copy and leaves, as it does at login.
    open "${APP_DIR}" --args --here
fi
