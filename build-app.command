#!/bin/bash
set -e

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  Building CLU macOS App"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

# Use Xcode's toolchain (CLT's swift-package crashes on missing BuildServerProtocol)
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export PATH="$DEVELOPER_DIR/usr/bin:$PATH"

# Everything is relative to this script, so the repo builds from any folder.
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
ASSETS="$ROOT/Sources/Assets"

# Build products live outside the source folder. Sources often sit in an
# iCloud-synced Desktop or Documents folder, and a few hundred MB of compiler
# output shouldn't upload. Override with CLU_SCRATCH_PATH.
SCRATCH="${CLU_SCRATCH_PATH:-$HOME/Library/Caches/CLU-build}"
mkdir -p "$SCRATCH"
SWIFT_OPTS=(--scratch-path "$SCRATCH")

# Builds before this kept their products in .build next to the sources.
# It is only compiler output, so remove it once.
if [ "$SCRATCH" != "$ROOT/.build" ] && [ -d "$ROOT/.build" ]; then
  echo "▸ Removing the old build folder next to the sources ($(du -sh "$ROOT/.build" 2>/dev/null | cut -f1))..."
  rm -rf "$ROOT/.build"
fi

LOG_DIR="${CLU_LOG_DIR:-$SCRATCH}"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/clu_build_output.txt"
VERSION="2.2"
# CLU_PACKAGE_ONLY=1 builds a shareable zip in dist/ instead of
# installing, and never embeds private config (see package-release.command).
PACKAGE_ONLY="${CLU_PACKAGE_ONLY:-0}"

echo "▸ Cleaning stale build cache..."
swift package "${SWIFT_OPTS[@]}" clean 2>/dev/null || true

echo "▸ Compiling Swift (debug)..."
swift build "${SWIFT_OPTS[@]}" 2>&1 | tee "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
  echo ""
  echo "❌ Debug build failed. Full log: $LOG_FILE"
  echo "   Your installed CLU was NOT touched."
  read -r -p "Press Return to close…"
  exit 1
fi

echo ""
echo "▸ Trying release build..."
swift build "${SWIFT_OPTS[@]}" -c release 2>&1 || {
  echo "⚠️  Release build crashed (compiler issue with SwiftUI) — using debug binary instead"
}

# Prefer release if it exists, fall back to debug
if [ -f "$(swift build "${SWIFT_OPTS[@]}" -c release --show-bin-path 2>/dev/null)/CLU" ]; then
  BIN_PATH=$(swift build "${SWIFT_OPTS[@]}" -c release --show-bin-path 2>/dev/null)/CLU
  echo "▸ Using release binary."
else
  BIN_PATH=$(swift build "${SWIFT_OPTS[@]}" --show-bin-path 2>/dev/null)/CLU
  echo "▸ Using debug binary."
fi

if [ ! -f "$BIN_PATH" ]; then
  echo "❌ Build failed — binary not found at $BIN_PATH"
  exit 1
fi

echo "▸ Packaging CLU.app..."

# Build to /tmp — we install to /Applications only (no Desktop clutter)
APP="/tmp/CLU-build.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"


cp "$BIN_PATH" "$APP/Contents/MacOS/CLU"
chmod +x "$APP/Contents/MacOS/CLU"

# Copy app icon if available
if [ -f "$ASSETS"/icon.png ]; then
  # Convert PNG to ICNS
  ICONSET=$(mktemp -d)/clu.iconset
  mkdir -p "$ICONSET"
  sips -z 16 16     "$ASSETS"/icon.png --out "$ICONSET/icon_16x16.png"    2>/dev/null
  sips -z 32 32     "$ASSETS"/icon.png --out "$ICONSET/icon_16x16@2x.png" 2>/dev/null
  sips -z 32 32     "$ASSETS"/icon.png --out "$ICONSET/icon_32x32.png"    2>/dev/null
  sips -z 64 64     "$ASSETS"/icon.png --out "$ICONSET/icon_32x32@2x.png" 2>/dev/null
  sips -z 128 128   "$ASSETS"/icon.png --out "$ICONSET/icon_128x128.png"  2>/dev/null
  sips -z 256 256   "$ASSETS"/icon.png --out "$ICONSET/icon_128x128@2x.png" 2>/dev/null
  sips -z 256 256   "$ASSETS"/icon.png --out "$ICONSET/icon_256x256.png"  2>/dev/null
  sips -z 512 512   "$ASSETS"/icon.png --out "$ICONSET/icon_256x256@2x.png" 2>/dev/null
  sips -z 512 512   "$ASSETS"/icon.png --out "$ICONSET/icon_512x512.png"  2>/dev/null
  cp "$ASSETS"/icon.png "$ICONSET/icon_512x512@2x.png"
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null && \
    echo "▸ App icon embedded." || echo "▸ Icon conversion skipped."
fi

# Bundle logo image (swap CLULogo.png in Sources/Assets/ to change the splash logo)
if [ -f "$ASSETS"/CLULogo.png ]; then
  cp "$ASSETS"/CLULogo.png "$APP/Contents/Resources/CLULogo.png"
  echo "▸ CLU splash logo bundled."
fi

# Info.plist
cat > "$APP/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>       <string>CLU</string>
    <key>CFBundleIdentifier</key>       <string>com.clu.assistant</string>
    <key>CFBundleName</key>             <string>CLU</string>
    <key>CFBundleDisplayName</key>      <string>CLU</string>
    <key>CFBundlePackageType</key>      <string>APPL</string>
    <key>CFBundleVersion</key>          <string>__VERSION__</string>
    <key>CFBundleShortVersionString</key><string>__VERSION__</string>
    <key>CFBundleIconFile</key>         <string>AppIcon</string>
    <key>NSPrincipalClass</key>         <string>NSApplication</string>
    <key>NSHighResolutionCapable</key>  <true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
    <key>LSMinimumSystemVersion</key>   <string>26.0</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <!-- Plain http only to this Mac / local network (Ollama). Everything else must be https. -->
        <key>NSAllowsLocalNetworking</key><true/>
    </dict>
    <key>NSHumanReadableCopyright</key> <string>CLU — Codified Likeness Utility</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>CLU uses speech recognition to transcribe your voice into text.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>CLU uses the microphone to listen for voice input.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>CLU runs AppleScript you approve to control other apps.</string>
    <key>NSServices</key>
    <array>
        <dict>
            <key>NSMenuItem</key>
            <dict><key>default</key><string>Ask CLU</string></dict>
            <key>NSMessage</key>            <string>askCLU</string>
            <key>NSPortName</key>           <string>CLU</string>
            <key>NSSendTypes</key>
            <array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
            <key>NSRequiredContext</key>    <dict/>
        </dict>
    </array>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.clu.assistant</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>clu</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST
sed -i '' "s/__VERSION__/$VERSION/g" "$APP/Contents/Info.plist"

# Google sign-in credentials for the Attention Board live OUTSIDE the source
# tree so the code can be published safely. Embed them if the file exists.
GOOGLE_CONFIG="${CLU_GOOGLE_CONFIG:-$ROOT/Config/google-oauth.env}"
if [ "$PACKAGE_ONLY" != "1" ] && [ -f "$GOOGLE_CONFIG" ]; then
  # shellcheck disable=SC1090
  source "$GOOGLE_CONFIG"
  if [ -n "$GOOGLE_CLIENT_ID" ] && [ -n "$GOOGLE_CLIENT_SECRET" ]; then
    /usr/libexec/PlistBuddy -c "Add :CLUGoogleClientID string $GOOGLE_CLIENT_ID" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :CLUGoogleClientSecret string $GOOGLE_CLIENT_SECRET" "$APP/Contents/Info.plist"
    echo "▸ Google sign-in config embedded."
  fi
fi

echo "▸ Signing..."
# A self-signed "CLU Developer" certificate (see docs/SETUP.md) gives every
# build the same identity, so Keychain stops asking again after each rebuild.
# Releases are always signed ad hoc so they never carry a personal certificate.
SIGN_ID="${CLU_SIGN_IDENTITY:-CLU Developer}"
if [ "$PACKAGE_ONLY" != "1" ] && security find-identity -p codesigning 2>/dev/null | grep -q "\"$SIGN_ID\""; then
  codesign --force --deep --sign "$SIGN_ID" "$APP" 2>/dev/null && echo "▸ Signed ($SIGN_ID)." || {
    codesign --force --deep --sign - "$APP" 2>/dev/null && echo "▸ Signed (ad-hoc; $SIGN_ID failed)."; }
else
  codesign --force --deep --sign - "$APP" 2>/dev/null && echo "▸ Signed (ad-hoc)." || echo "▸ Sign skipped."
fi

if [ "$PACKAGE_ONLY" = "1" ]; then
  OUT_DIR="$ROOT/dist"
  mkdir -p "$OUT_DIR"
  ZIP="$OUT_DIR/CLU-$VERSION-macOS-arm64.zip"
  rm -f "$ZIP"
  ( cd "$(dirname "$APP")" && rm -rf "CLU.app" && mv "$APP" "CLU.app" && \
    ditto -c -k --sequesterRsrc --keepParent "CLU.app" "$ZIP" && rm -rf "CLU.app" )
  shasum -a 256 "$ZIP" | tee "$ZIP.sha256"
  echo ""
  echo "  ✅ Release package: $ZIP"
  echo "     (not installed; no private config embedded)"
  exit 0
fi

echo "▸ Installing to /Applications/..."
rm -rf "/Applications/CLU.app"
rm -rf "/Applications/C.L.U..app"   # the bundle before the rename to CLU
cp -R "$APP" "/Applications/CLU.app"
rm -rf "$APP"
echo "▸ Installed to /Applications/."

echo "▸ Restarting CLU..."
pkill -x "CLU" 2>/dev/null; sleep 0.5

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  ✅ CLU.app → /Applications/"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

open "/Applications/CLU.app"
