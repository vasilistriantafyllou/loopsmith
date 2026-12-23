#!/bin/bash
# Builds build/Loopsmith.app
# Optional: OUT=folder, UNIVERSAL=1 (adds Intel), SIGN_IDENTITY=name or - for ad-hoc
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${OUT:-build}"
FLAGS=(-c release)
if [ -n "${UNIVERSAL:-}" ]; then FLAGS+=(--arch arm64 --arch x86_64 --scratch-path .build/universal); fi
swift build "${FLAGS[@]}" --product Loopsmith
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/Loopsmith"
APP="$OUT/Loopsmith.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Loopsmith"
strip -S -x "$APP/Contents/MacOS/Loopsmith"
mkdir -p build
if [ ! -f build/AppIcon.icns ]; then
  swift Scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.loopsmith.mac</string>
<key>CFBundleName</key><string>Loopsmith</string>
<key>CFBundleExecutable</key><string>Loopsmith</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>app.loopsmith.project</string>
<key>UTTypeDescription</key><string>Loopsmith Project</string>
<key>UTTypeConformsTo</key><array><string>com.apple.package</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>loopsmith</string></array></dict>
</dict></array>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Loopsmith Project</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Owner</string>
<key>LSTypeIsPackage</key><true/>
<key>LSItemContentTypes</key><array><string>app.loopsmith.project</string></array>
</dict><dict>
<key>CFBundleTypeName</key><string>Image or video</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>com.compuserve.gif</string><string>public.movie</string><string>public.png</string></array>
</dict></array>
</dict></plist>
P
# A real identity keeps the Screen Recording permission between builds; ad-hoc doesn't.
ID="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/[0-9]+\)/{print $2; exit}')}"
codesign --force --sign "${ID:--}" "$APP"
echo "Built $APP"
