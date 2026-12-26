#!/bin/sh
set -eu
cd "$(dirname "$0")"
swift build -c release --product Dew
app="dist/Dew.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
cp "$(swift build -c release --show-bin-path)/Dew" "$app/Contents/MacOS/"
# Keep the signing identity stable across builds when a certificate is available.
identity=${DEW_SIGN_IDENTITY:--}
if [ "$identity" = "-" ]; then
    echo "Ad-hoc signature: macOS may require fresh permission grants after a rebuild." >&2
fi
codesign --force --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "$app"
