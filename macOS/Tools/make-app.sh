#!/usr/bin/env bash
#
# make-app.sh — assemble a double-clickable K2RFID.app from the SwiftPM binary.
#
# There is no Xcode on this machine (Command Line Tools only), so there is no .xcodeproj and no
# xcodebuild anywhere in this repo — see DECISIONS.md D-002. This script does by hand the three
# things Xcode would otherwise do: lay out the bundle, write an Info.plist, and codesign.
#
# Usage:
#   Tools/make-app.sh                     release build into macOS/.build/app
#   Tools/make-app.sh --debug             debug build (faster; colour lookup is ~370× slower)
#   Tools/make-app.sh --output /tmp/out   choose the output directory
#   Tools/make-app.sh --open              launch the bundle when it is built
#
# Note on the build command: `swift build -c release` alone fails for this package, because the
# K2Tests target uses `@testable import K2Core` and release builds are not testable (D-007).
# Building the product explicitly avoids the test target entirely.

set -euo pipefail

CONFIGURATION="release"
OUTPUT_DIR=""
LAUNCH=0

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${PACKAGE_DIR}/.." && pwd)"

APP_NAME="K2RFID"
DISPLAY_NAME="CFS RFID"
BUNDLE_ID="com.obsidiang.k2rfid"
# Windows AssemblyInfo reports 16.0.0.0; this is a rewrite, so the macOS port versions from 1.
SHORT_VERSION="1.0.0"
MIN_SYSTEM_VERSION="14.0"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug)   CONFIGURATION="debug"; shift ;;
        --release) CONFIGURATION="release"; shift ;;
        --output)  OUTPUT_DIR="$2"; shift 2 ;;
        --open)    LAUNCH=1; shift ;;
        -h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "make-app.sh: unknown option '$1'" >&2; exit 2 ;;
    esac
done

# Defaults inside .build/, which .gitignore already covers, so a build never dirties the tree.
[[ -n "${OUTPUT_DIR}" ]] || OUTPUT_DIR="${PACKAGE_DIR}/.build/app"

cd "${PACKAGE_DIR}"

# ---------------------------------------------------------------------------- build

echo "==> Building ${APP_NAME} (${CONFIGURATION})"
swift build -c "${CONFIGURATION}" --product "${APP_NAME}"

BIN_DIR="$(swift build -c "${CONFIGURATION}" --show-bin-path)"
EXECUTABLE="${BIN_DIR}/${APP_NAME}"

if [[ ! -x "${EXECUTABLE}" ]]; then
    echo "make-app.sh: expected an executable at ${EXECUTABLE}" >&2
    exit 1
fi

# ---------------------------------------------------------------------------- layout

APP_BUNDLE="${OUTPUT_DIR}/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"

echo "==> Assembling ${APP_BUNDLE}"
rm -rf "${APP_BUNDLE}"
mkdir -p "${CONTENTS}/MacOS" "${CONTENTS}/Resources"

cp "${EXECUTABLE}" "${CONTENTS}/MacOS/${APP_NAME}"

# SwiftPM resource bundles. `Bundle.module` resolves them from `Bundle.main.resourceURL`, so
# Contents/Resources is exactly where they have to land. K2Core's carries colors.bin — without it
# every nearest-colour lookup fails. The test target's bundle is deliberately not shipped.
shopt -s nullglob
for bundle in "${BIN_DIR}"/*.bundle; do
    name="$(basename "${bundle}")"
    if [[ "${name}" == *"K2Tests"* ]]; then
        continue
    fi
    echo "    resource bundle: ${name}"
    cp -R "${bundle}" "${CONTENTS}/Resources/"
done
shopt -u nullglob

# The material-database seeds. `BundledMaterialSeed` resolves `<family>.json` through
# `K2CoreResources`, which looks only inside the app's own resource bundle — there is no
# source-tree fallback any more, so if the seeds are not in the bundle the catalogue is empty.
K2CORE_BUNDLE="${CONTENTS}/Resources/${APP_NAME}_K2Core.bundle"
# db/{k1,k2,hi}.json are declared resources of the K2Core target, so SwiftPM builds them into the
# resource bundle and the copy that used to happen here is gone. That copy was what let the
# source-tree seed fallback look harmless: without it the app had no seeds at all unless packaged,
# so a plain `swift run` silently read them out of the repository.
if [[ ! -d "${K2CORE_BUNDLE}" ]]; then
    echo "make-app.sh: no K2Core resource bundle at ${K2CORE_BUNDLE}; the app would ship with no colour table and no material seeds" >&2
    exit 1
fi
seeded=0
for family in k1 k2 hi; do
    [[ -f "${K2CORE_BUNDLE}/${family}.json" ]] && seeded=$((seeded + 1))
done
echo "    material seeds: ${seeded} of 3 (from the package resource bundle)"
if [[ "${seeded}" -ne 3 ]]; then
    echo "make-app.sh: only ${seeded} of 3 material seeds are in the resource bundle; refusing to ship an app that cannot seed its catalogue" >&2
    exit 1
fi

# ---------------------------------------------------------------------------- icon

# Best effort: derive an .icns from the Windows app icon if `sips` can read it. A missing icon is
# not an error — the app launches with the generic one.
ICON_SOURCE="${REPO_ROOT}/Windows/CFS-RFID/app.ico"
ICON_NAME=""
if [[ -f "${ICON_SOURCE}" ]]; then
    WORK="$(mktemp -d)"
    if sips -s format png "${ICON_SOURCE}" --out "${WORK}/icon.png" >/dev/null 2>&1; then
        ICONSET="${WORK}/${APP_NAME}.iconset"
        mkdir -p "${ICONSET}"
        ok=1
        for size in 16 32 64 128 256 512; do
            sips -z "${size}" "${size}" "${WORK}/icon.png" \
                 --out "${ICONSET}/icon_${size}x${size}.png" >/dev/null 2>&1 || ok=0
            sips -z "$((size * 2))" "$((size * 2))" "${WORK}/icon.png" \
                 --out "${ICONSET}/icon_${size}x${size}@2x.png" >/dev/null 2>&1 || ok=0
        done
        if [[ ${ok} -eq 1 ]] && iconutil -c icns "${ICONSET}" \
                -o "${CONTENTS}/Resources/${APP_NAME}.icns" >/dev/null 2>&1; then
            ICON_NAME="${APP_NAME}"
            echo "    icon: generated ${APP_NAME}.icns from Windows/CFS-RFID/app.ico"
        fi
    fi
    rm -rf "${WORK}"
fi
[[ -n "${ICON_NAME}" ]] || echo "    icon: none (using the system default)"

# ---------------------------------------------------------------------------- Info.plist

# Written here rather than kept as a checked-in file under Sources/K2App/: SwiftPM treats any
# undeclared file inside a target directory as an unhandled resource and warns on every build,
# and Package.swift is out of scope for this workstream.
BUILD_NUMBER="$( (cd "${REPO_ROOT}" && git rev-list --count HEAD) 2>/dev/null || echo 1 )"

cat > "${CONTENTS}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${SHORT_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_SYSTEM_VERSION}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <!-- Required for the menu bar, the Settings scene and normal window management: without a
         principal class the process launches as an accessory with no menus. -->
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHumanReadableCopyright</key>
    <string>Port of DnG-Crafts/K2-RFID. See repository for licensing.</string>
$( [[ -n "${ICON_NAME}" ]] && printf '    <key>CFBundleIconFile</key>\n    <string>%s</string>\n' "${ICON_NAME}" )
</dict>
</plist>
PLIST

printf 'APPL????' > "${CONTENTS}/PkgInfo"

# ---------------------------------------------------------------------------- sign

# Ad-hoc signature. Enough for local launch and for Gatekeeper's "downloaded from the internet"
# prompt to be the only obstacle; real distribution signing and notarisation are out of scope.
echo "==> Codesigning (ad-hoc)"
# codesign refuses to sign anything carrying `com.apple.FinderInfo` ("resource fork, Finder
# information, or similar detritus not allowed"). Two sources put it there: `cp -R` copying
# attributes across, and — if the checkout lives in a synced folder such as Dropbox or iCloud
# Drive — the file provider stamping newly created directories a moment after they appear. The
# second is a race, so the strip-and-sign is retried rather than done once.
signed=0
for attempt in 1 2 3; do
    xattr -cr "${APP_BUNDLE}" 2>/dev/null || true
    if codesign --force --sign - --timestamp=none "${APP_BUNDLE}" 2>&1 | sed 's/^/    /'; then
        if codesign --verify "${APP_BUNDLE}" 2>/dev/null; then
            signed=1
            break
        fi
    fi
    sleep 1
done
if [[ ${signed} -eq 0 ]]; then
    echo "make-app.sh: could not codesign ${APP_BUNDLE} after 3 attempts" >&2
    exit 1
fi
codesign --verify --verbose=1 "${APP_BUNDLE}" 2>&1 | sed 's/^/    /'

# ---------------------------------------------------------------------------- verify

echo "==> Verifying bundle"
# The resource bundle is verified too: without colors.bin every colour lookup throws, and without
# the seeds the catalogue starts empty and cannot recover.
for required in "Contents/MacOS/${APP_NAME}" "Contents/Info.plist" "Contents/PkgInfo" \
                "Contents/Resources/${APP_NAME}_K2Core.bundle/colors.bin" \
                "Contents/Resources/${APP_NAME}_K2Core.bundle/k1.json" \
                "Contents/Resources/${APP_NAME}_K2Core.bundle/k2.json" \
                "Contents/Resources/${APP_NAME}_K2Core.bundle/hi.json"; do
    if [[ ! -e "${APP_BUNDLE}/${required}" ]]; then
        echo "make-app.sh: missing ${required}" >&2
        exit 1
    fi
done
# A shipped binary must not contain an absolute path into anyone's home directory. SwiftPM's
# generated Bundle.module accessor bakes in the build directory as a fallback, and #filePath does
# the same; on the build machine those paths exist, so the app loads resources out of the source
# tree and appears to work while being broken on every other Mac. K2Core resolves resources through
# K2CoreResources instead — this check is what stops that regressing.
#
# This guard must fail CLOSED. An earlier version piped `strings` straight into `grep -c`, so a
# failed `strings` produced empty input, `grep -c` printed 0, and the check passed silently.
if ! symbols="$(strings "${CONTENTS}/MacOS/${APP_NAME}")"; then
    echo "make-app.sh: could not scan the binary for leaked paths (strings failed); refusing to guess" >&2
    exit 1
fi
# Two patterns: the concrete build root is the path that actually leaks, and the generic
# home-directory prefixes catch a developer homed somewhere other than /Users (CI runners,
# Linux-style layouts). Neither is anchored to a line start, so an embedded path is caught too.
leaks="$( { printf '%s\n' "${symbols}" | grep -F "${PACKAGE_DIR}";
            printf '%s\n' "${symbols}" | grep -E '/(Users|home)/[^/ ]+/'; } | sort -u || true )"
if [[ -n "${leaks}" ]]; then
    echo "make-app.sh: the binary contains absolute developer paths — it would read resources from a developer's machine:" >&2
    printf '%s\n' "${leaks}" | head -5 | sed 's/^/    /' >&2
    exit 1
fi
echo "    no developer paths in the binary"

plutil -lint "${CONTENTS}/Info.plist" | sed 's/^/    /'

echo
echo "Built ${APP_BUNDLE}"
echo "  version    ${SHORT_VERSION} (${BUILD_NUMBER})"
echo "  bundle id  ${BUNDLE_ID}"
echo "  minimum    macOS ${MIN_SYSTEM_VERSION}"
echo
echo "Run it with:  open \"${APP_BUNDLE}\""

if [[ ${LAUNCH} -eq 1 ]]; then
    open "${APP_BUNDLE}"
fi
