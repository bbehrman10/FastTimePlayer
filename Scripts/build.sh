#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

app="dist/FastTime.app"
resources="$app/Contents/Resources"
arch=$(uname -m)
mkdir -p .build/module-cache .build/FastTime.iconset "$app/Contents/MacOS" "$resources"

# Keep development builds local and runnable even without an Apple Developer
# certificate. Set SIGN_IDENTITY to reuse a trusted local signing identity.
plutil -lint Assets/Info.plist
cp Assets/Info.plist "$app/Contents/Info.plist"
ditto UI "$resources/UI"
ditto Assets/Example "$resources/Example"
if [[ ! -e .build/FastTime.icns || Assets/AppIcon.png -nt .build/FastTime.icns ]]; then
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" Assets/AppIcon.png --out ".build/FastTime.iconset/icon_${size}x${size}.png" >/dev/null
        double=$((size*2))
        sips -z "$double" "$double" Assets/AppIcon.png --out ".build/FastTime.iconset/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns .build/FastTime.iconset -o .build/FastTime.icns
fi
cp .build/FastTime.icns "$resources/"
flags=(-O)
if [[ "${1:-}" == "--debug" ]]; then flags=(-Onone -g); fi
swiftc -target "$arch-apple-macosx15.0" -module-cache-path .build/module-cache \
    -parse-as-library -j 4 "${flags[@]}" Sources/*.swift Sources/App/*.swift Sources/Capture/*.swift Sources/Editor/*.swift \
    -o .build/FastTime
# An older copy may still be finishing a take. Replace its executable by
# renaming the new file so the loaded executable stays intact until quit.
cp .build/FastTime "$app/Contents/MacOS/FastTime.new"
mv -f "$app/Contents/MacOS/FastTime.new" "$app/Contents/MacOS/FastTime"
codesign --force --timestamp=none --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Built $PWD/$app"
