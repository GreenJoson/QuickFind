#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="QuickFind"
BUNDLE_ID="${BUNDLE_ID:-app.quickfind.macos}"
BUILD_DIR="$PROJECT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
INSTALL_DEST="/Applications/$APP_NAME.app"

echo "==> Building $APP_NAME (release)..."
cd "$PROJECT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Binary not found at $BIN_PATH"
  exit 1
fi

echo "==> Generating app icon..."
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR" "$APP_BUNDLE"
mkdir -p "$ICONSET_DIR" "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let iconsetPath = CommandLine.arguments[1]

func renderIcon(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    let pad = CGFloat(size) * 0.08
    let cardRect = rect.insetBy(dx: pad, dy: pad)
    let radius = cardRect.width * 0.22

    // Warm cream-gold gradient background
    let path = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)
    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.97, green: 0.94, blue: 0.85, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.88, green: 0.81, blue: 0.63, alpha: 1.0)
    )!
    gradient.draw(in: path, angle: -55)

    // Subtle border
    NSColor(calibratedRed: 0.65, green: 0.52, blue: 0.22, alpha: 0.35).setStroke()
    path.lineWidth = max(1, CGFloat(size) * 0.015)
    path.stroke()

    // Magnifying glass glyph
    let strokeColor = NSColor(calibratedRed: 0.24, green: 0.20, blue: 0.13, alpha: 1.0)
    strokeColor.setStroke()

    let cx = CGFloat(size) * 0.45
    let cy = CGFloat(size) * 0.55
    let r = CGFloat(size) * 0.19
    let circle = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    circle.lineWidth = max(2, CGFloat(size) * 0.068)
    circle.stroke()

    // Handle
    let handle = NSBezierPath()
    handle.lineWidth = max(2, CGFloat(size) * 0.075)
    handle.lineCapStyle = .round
    let startOffset = r * 0.72
    handle.move(to: NSPoint(x: cx + startOffset, y: cy - startOffset))
    handle.line(to: NSPoint(x: CGFloat(size) * 0.74, y: CGFloat(size) * 0.26))
    handle.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(Int, String)] = [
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

for (px, filename) in specs {
    let url = URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename)
    try renderIcon(size: px).write(to: url)
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "==> Assembling $APP_BUNDLE..."
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>QuickFind</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>QuickFind</string>
    <key>CFBundleDisplayName</key>
    <string>QuickFind</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.2.17</string>
    <key>CFBundleVersion</key>
    <string>21</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
        <string>en</string>
        <string>zh-Hant</string>
        <string>ja</string>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>QuickFind 需要屏幕录制权限以支持局部截图、全屏截图与桌面录屏。</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>QuickFind 需要麦克风权限以便在桌面录屏时同步录制人声解说。</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>QuickFind Supported Images</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.png</string>
                <string>public.jpeg</string>
                <string>org.webmproject.webp</string>
                <string>com.adobe.photoshop-image</string>
                <string>public.heic</string>
                <string>public.heif</string>
                <string>com.compuserve.gif</string>
                <string>public.tiff</string>
                <string>com.microsoft.bmp</string>
                <string>com.microsoft.ico</string>
                <string>public.svg-image</string>
                <string>public.avif</string>
                <string>public.jpeg-xl</string>
                <string>public.image</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "==> Code signing..."
DEV_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | grep 'Apple Development:' | head -n 1 | awk '{print $2}' || true)"
if [[ -n "$DEV_IDENTITY" ]]; then
  echo "    Signing with Apple Development certificate ($DEV_IDENTITY) so macOS permissions persist across updates!"
  codesign --force --deep --sign "$DEV_IDENTITY" "$APP_BUNDLE"
else
  echo "    No Apple Development certificate found; falling back to ad-hoc signature"
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

if [[ "${1:-}" == "--install" ]]; then
  echo "==> Installing to $INSTALL_DEST (atomic staged swap)..."
  STAGING_DEST="/Applications/.${APP_NAME}.app.staging"
  BACKUP_DEST="/Applications/.${APP_NAME}.app.backup"
  rm -rf "$STAGING_DEST" "$BACKUP_DEST"
  cp -R "$APP_BUNDLE" "$STAGING_DEST"
  codesign --verify --deep --strict "$STAGING_DEST" 2>/dev/null || true
  pkill -x "$APP_NAME" 2>/dev/null || true
  sleep 0.4
  if [[ -d "$INSTALL_DEST" ]]; then
    mv "$INSTALL_DEST" "$BACKUP_DEST"
  fi
  if mv "$STAGING_DEST" "$INSTALL_DEST"; then
    rm -rf "$BACKUP_DEST"
    echo "==> Installed: $INSTALL_DEST"
  else
    [[ -d "$BACKUP_DEST" ]] && mv "$BACKUP_DEST" "$INSTALL_DEST"
    echo "Error: Failed to swap installed bundle; restored previous version."
    exit 1
  fi
fi

echo "==> Done: $APP_BUNDLE"
