#!/bin/bash
# Package sys-monitor.app into a versioned zip for a GitHub release.
#
# This script builds, signs with our own certificate and zips. Developer ID signing and
# notarization are a SEPARATE manual step (they need your Apple credentials)
# and are printed at the end. Without them, macOS does not know the maker and
# users must clear the quarantine flag once after downloading — see RELEASING.md.
#
# Usage:  ./release.sh

set -euo pipefail
cd "$(dirname "$0")"

source Vendor/ClaudeMacWidget/sign.sh

VER=$(cat VERSION)
# Assembled apart from ./sys-monitor.app: two copies on disk that both carry the
# widget would both register it.
STAGE=".build/stage"
APP="${STAGE}/sys-monitor.app"
ZIP="sys-monitor-${VER}.zip"

echo "[release] building v${VER}"
./build.sh release
rm -rf "${STAGE}"
mkdir -p "${STAGE}"
cp -R sys-monitor.app "${STAGE}/"
Widget/build-widget.sh "${APP}"
app_sign "${APP}"

# ditto is Apple's recommended archiver — preserves the bundle's symlinks and
# signature (plain `zip` can corrupt a .app). --norsrc --noextattr keeps the
# archive clean of ._* AppleDouble sidecars (extended-attribute cruft).
rm -f "${ZIP}"
xattr -cr "${APP}"   # drop quarantine/Finder xattrs so no ._* entries leak in
ditto -c -k --keepParent --norsrc --noextattr "${APP}" "${ZIP}"
echo "[release] packaged ${ZIP} ($(du -h "${ZIP}" | cut -f1))"

cat <<EOF

────────────────────────────────────────────────────────────────────
Next steps
────────────────────────────────────────────────────────────────────
The zip has no Developer ID and is not notarized. Two paths:

  A. Ship as-is (free). Add this to the release notes so users can launch it:
       xattr -dr com.apple.quarantine /Applications/sys-monitor.app

  B. Notarize (Apple Developer Program, \$99/yr) so it launches with no
     friction — full steps in RELEASING.md (codesign --options runtime →
     notarytool submit → stapler staple → re-zip).

Cut the GitHub release:
     git tag v${VER} && git push origin v${VER}
     gh release create v${VER} ${ZIP} --title "v${VER}" --notes-file <notes>
────────────────────────────────────────────────────────────────────
EOF
