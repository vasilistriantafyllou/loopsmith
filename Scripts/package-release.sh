#!/bin/bash
# Makes dist/Loopsmith-<version>.zip for sharing: Apple Silicon and Intel,
# ad-hoc signed so that no developer identity is embedded.
set -euo pipefail
cd "$(dirname "$0")/.."
SIGN_IDENTITY=- UNIVERSAL=1 OUT=dist Scripts/build-app.sh
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' dist/Loopsmith.app/Contents/Info.plist)"
rm -f dist/*.zip
ditto -c -k --norsrc --keepParent dist/Loopsmith.app "dist/Loopsmith-$VERSION.zip"
echo "Packaged dist/Loopsmith-$VERSION.zip"
