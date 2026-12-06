#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="FanControl"
APP_BUNDLE="${ROOT_DIR}/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RESOURCES_DIR="${CONTENTS}/Resources"
SOURCE_ICON="${ROOT_DIR}/Assets/AppIcon-1024.png"

APP_VERSION="1.1.2"
MAKE_ZIP=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            APP_VERSION="${2#v}"
            shift 2
            ;;
        --zip)
            MAKE_ZIP=true
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

cd "${ROOT_DIR}"

echo "==> Building release binaries (FanControlApp, FanControlHelper, fanctl)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"

echo "==> Packaging ${APP_BUNDLE} (v${APP_VERSION})..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_DIR}/FanControlApp" "${MACOS_DIR}/FanControl"
cp "${BIN_DIR}/FanControlHelper" "${MACOS_DIR}/FanControlHelper"
cp "${BIN_DIR}/fanctl" "${MACOS_DIR}/fanctl"
chmod +x "${MACOS_DIR}/FanControl" "${MACOS_DIR}/FanControlHelper" "${MACOS_DIR}/fanctl"

# Build Apple HIG macOS squircle .icns from Assets/AppIcon-1024.png
ICONSET_DIR="/tmp/FanControl.iconset"
rm -rf "${ICONSET_DIR}"
mkdir -p "${ICONSET_DIR}"

swift - "${ICONSET_DIR}" "${SOURCE_ICON}" << 'SWIFT'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
let srcPath = CommandLine.arguments[2]
let sourceImage = NSImage(contentsOfFile: srcPath)

let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
    let fpx = CGFloat(px)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { continue }

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current = ctx
    ctx?.imageInterpolation = .high

    let inset = fpx * 0.095
    let cardRect = NSRect(x: inset, y: inset, width: fpx - inset * 2, height: fpx - inset * 2)
    let radius = cardRect.width * 0.2237
    let squircle = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -fpx * 0.016)
    shadow.shadowBlurRadius = fpx * 0.028
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.38)
    shadow.set()
    NSColor.black.setFill()
    squircle.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    squircle.addClip()
    if let img = sourceImage {
        img.draw(in: cardRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    } else {
        let gradient = NSGradient(
            starting: NSColor(calibratedRed: 0.07, green: 0.45, blue: 0.92, alpha: 1.0),
            ending: NSColor(calibratedRed: 0.04, green: 0.16, blue: 0.38, alpha: 1.0)
        )
        gradient?.draw(in: cardRect, angle: -90)
    }
    NSGraphicsContext.restoreGraphicsState()

    NSColor.white.withAlphaComponent(0.22).setStroke()
    squircle.lineWidth = max(0.75, fpx * 0.008)
    squircle.stroke()

    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: "\(outDir)/\(filename)"))
    }
}
SWIFT

if command -v iconutil >/dev/null 2>&1; then
    iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"
fi
rm -rf "${ICONSET_DIR}"

cat > "${CONTENTS}/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>FanControl</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.fancontrol.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>FanControl</string>
    <key>CFBundleDisplayName</key>
    <string>FanControl</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true

touch "${APP_BUNDLE}"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${APP_BUNDLE}" >/dev/null 2>&1 || true

if [[ "${MAKE_ZIP}" == "true" ]]; then
    DIST_DIR="${ROOT_DIR}/dist"
    mkdir -p "${DIST_DIR}"
    ZIP_LATEST="${DIST_DIR}/FanControl-macOS.zip"
    ZIP_VERSIONED="${DIST_DIR}/FanControl-v${APP_VERSION}-macOS.zip"
    rm -f "${ZIP_LATEST}" "${ZIP_VERSIONED}"
    echo "==> Creating release zip archives in ${DIST_DIR}..."
    ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_LATEST}"
    cp "${ZIP_LATEST}" "${ZIP_VERSIONED}"
    ls -lh "${ZIP_LATEST}" "${ZIP_VERSIONED}"
fi

echo "==> Done! App bundle created at: ${APP_BUNDLE} (v${APP_VERSION})"
echo "    Launch GUI:  open \"${APP_BUNDLE}\""
echo "    Run CLI:     \"${MACOS_DIR}/fanctl\" status"
