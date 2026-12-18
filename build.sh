#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

BIN="TouchBarPin"
BUILD="build/package"
# Stage the new bundle before replacing the previous build.
mkdir -p "$BUILD"
stage=$(mktemp -d "$BUILD/stage.XXXXXX")
APP="$stage/TouchBarPin.app"
export MACOSX_DEPLOYMENT_TARGET=13.0
mkdir -p "$BUILD" "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> Compiling (swiftc -O)…"
swiftc -O -target "$(uname -m)-apple-macosx${MACOSX_DEPLOYMENT_TARGET}" -module-cache-path build/ModuleCache \
  -import-objc-header Sources/TouchBarPin-Bridging.h \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/$BIN"

echo "==> Info.plist…"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>TouchBar Pin</string>
  <key>CFBundleDisplayName</key><string>TouchBar Pin</string>
  <key>CFBundleIdentifier</key><string>local.touchbarpin</string>
  <key>CFBundleExecutable</key><string>TouchBarPin</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1.3</string>
  <key>BuildTime</key><integer>$(date +%s)</integer>
  <key>TouchBarPinBuild</key><string>$(shasum -a 256 "$APP/Contents/MacOS/$BIN" | cut -c1-8)</string>
  <key>CFBundleVersion</key><string>5</string>
  <key>LSMinimumSystemVersion</key><string>${MACOSX_DEPLOYMENT_TARGET}</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSUIElement</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST

echo "==> App icon…"
if [ -f Tools/icon_1024.png ]; then
  ICONSET="$stage/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for sz in 16 32 128 256 512; do
    sips -z $sz $sz Tools/icon_1024.png --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
    d=$((sz*2))
    sips -z $d $d Tools/icon_1024.png --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
else
  echo "Missing Tools/icon_1024.png" >&2
  exit 1
fi


cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

# A separate launch identity lets Finder run the updater while the guard is alive.
payload="$APP"
APP="$stage/release/TouchBarPin.app"
mkdir -p "$APP/Contents/"{Helpers,MacOS,Resources}
mv "$payload" "$APP/Contents/Helpers/"
payload="$APP/Contents/Helpers/TouchBarPin.app"
cp "$payload/Contents/Resources/AppIcon.icns" "$APP/Contents/Resources/"
plist="$APP/Contents/Info.plist"
cp "$payload/Contents/Info.plist" "$plist"
plutil -replace CFBundleIdentifier -string local.touchbarpin.installer "$plist"
plutil -replace CFBundleExecutable -string TouchBarPinInstaller "$plist"
plutil -replace CFBundleDisplayName -string "TouchBar Pin 安装与更新" "$plist"
swiftc -O -module-cache-path build/ModuleCache Tools/Update.swift -o "$APP/Contents/MacOS/TouchBarPinInstaller"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

if [[ -e TouchBarPin.app ]]; then
  mv TouchBarPin.app "$stage/previous.app"
fi
if ! mv "$APP" TouchBarPin.app; then
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" TouchBarPin.app; fi
  exit 1
fi
rm -rf "$stage"
echo "Built TouchBarPin.app"
du -sh TouchBarPin.app
