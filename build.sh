#!/bin/zsh
# Compila o Teclas.app na APFS (o volume FLAUS é ExFAT e quebra a assinatura)
# e instala em /Applications.
#   ./build.sh
#   SIGN_ID="-" ./build.sh          # assinatura ad hoc
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

APP_NAME="Teclas"
DISPLAY_NAME="Prima"
VERSION="1.0"
BUNDLE_ID="com.oflaus.teclas"
SIGN_ID="${SIGN_ID:-Apple Development: Joao Marcos Lopes Flausino (9H545M8A76)}"
if [[ "$SIGN_ID" != "-" ]] && ! security find-identity -p codesigning -v | grep -F "$SIGN_ID" >/dev/null; then
  echo "Certificado não encontrado, assinando ad hoc."
  SIGN_ID="-"
fi

SOURCES=(Model.swift Engine.swift App.swift)
SDK="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/$APP_NAME.app"

mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp Resources/AppIcon.icns Resources/Logo.png "$STAGE/Contents/Resources/"
swiftc -swift-version 5 -O -parse-as-library \
  -sdk "$SDK" -target arm64-apple-macos14.0 \
  "${SOURCES[@]}" -o "$STAGE/Contents/MacOS/Teclas"

cat > "$STAGE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${DISPLAY_NAME}</string>
    <key>CFBundleDisplayName</key><string>${DISPLAY_NAME}</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>Teclas</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSMultipleInstancesProhibited</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$STAGE"
"$STAGE/Contents/MacOS/Teclas" --self-test

osascript -e 'tell application "Prima" to quit' >/dev/null 2>&1 || true
osascript -e 'tell application "Teclas" to quit' >/dev/null 2>&1 || true
pkill -x Teclas >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
  pgrep -x Teclas >/dev/null || break
  sleep 0.2
done

DEST="/Applications/$APP_NAME.app"
if [[ ! -w "/Applications" ]]; then
  DEST="$HOME/Applications/$APP_NAME.app"
  mkdir -p "$HOME/Applications"
fi
rm -rf "$DEST"
ditto "$STAGE" "$DEST"
codesign --force --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$DEST"
echo "Instalado em $DEST"
open "$DEST"
