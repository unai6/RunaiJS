#!/bin/bash
# Builds a release binary and wraps it in "RunaiJs.app" next to this script.
set -euo pipefail
cd "$(dirname "$0")"

# Refuse to build if a vendored script differs from the checksum recorded by scripts/bundle-deps.sh.
(cd Sources/RunaiJs/Resources && shasum -a 256 --quiet -c vendor.sha256) || {
  echo "Vendored scripts don't match Sources/RunaiJs/Resources/vendor.sha256. Run scripts/bundle-deps.sh." >&2
  exit 1
}

swift build -c release
BIN="$(swift build -c release --show-bin-path)/RunaiJs"
APP="RunaiJs.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/RunaiJs"
cp Sources/RunaiJs/Resources/*.js Sources/RunaiJs/Resources/*.json "$APP/Contents/Resources/"
cp Assets/AppIcon.icns "$APP/Contents/Resources/"
cp Packaging/container-migration.plist "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>RunaiJs</string>
  <key>CFBundleDisplayName</key><string>RunaiJs</string>
  <key>CFBundleIdentifier</key><string>dev.local.runaijs</string>
  <key>CFBundleExecutable</key><string>RunaiJs</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Sandboxed, with the Hardened Runtime (see Packaging/RunaiJs.entitlements).
codesign --force --options runtime --entitlements Packaging/RunaiJs.entitlements --sign - "$APP" >/dev/null
echo "Built $(pwd)/$APP"
