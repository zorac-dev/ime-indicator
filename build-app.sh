#!/bin/bash
# Builds IMEIndicator.app from ime-indicator.swift (same folder).
# Icon: uses icon.png (1024x1024) if present, otherwise AppIcon.icns.
# Usage: bash build-app.sh
set -euo pipefail
cd "$(dirname "$0")"

APP="IMEIndicator.app"
BUNDLE_ID="com.example.IMEIndicator"

if [ ! -f ime-indicator.swift ]; then
  echo "ime-indicator.swift が見つかりません。このスクリプトと同じフォルダに置いてください。" >&2
  exit 1
fi

# Quit a running copy so the old bundle can be replaced.
pkill -x IMEIndicator 2>/dev/null || true

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling..."
swiftc -O ime-indicator.swift -o "$APP/Contents/MacOS/IMEIndicator"

# ---- App icon ----
ICON_OK=0
if [ -f icon.png ]; then
  # Make an .icns from icon.png with the tools that ship with macOS.
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET"
  if (
    for s in 16 32 128 256 512; do
      sips -z "$s" "$s" icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
      sips -z "$((s * 2))" "$((s * 2))" icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  ); then
    ICON_OK=1
  else
    echo "icon.png からアイコンを作れませんでした。AppIcon.icns を使います。" >&2
  fi
fi
if [ "$ICON_OK" -eq 0 ] && [ -f AppIcon.icns ]; then
  cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  ICON_OK=1
fi
if [ "$ICON_OK" -eq 0 ]; then
  echo "アイコン (icon.png / AppIcon.icns) が見つからないため、アイコンなしでビルドします。"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>IMEIndicator</string>
  <key>CFBundleDisplayName</key><string>IME Indicator</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleExecutable</key><string>IMEIndicator</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

# Ad-hoc signature (gives the app a stable identity for the Accessibility permission).
codesign --force --deep --sign - "$APP"

# Make Finder / Dock pick up a changed icon.
touch "$APP"

echo
echo "完成: $(pwd)/$APP"
echo "このフォルダごと /Applications に移動して使うのがおすすめです。"
