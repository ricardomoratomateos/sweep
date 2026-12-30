#!/bin/sh
# Builds dist/Sweep.app. Set SIGN_IDENTITY to sign with a certificate instead of ad hoc.
set -eu
identity=${SIGN_IDENTITY:--}
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
app=dist/Sweep.app
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/Sweep.iconset"
blood build sweep.main --release --opt z --lto full -o "$app/Contents/MacOS/sweep"
cp packaging/Info.plist "$app/Contents/Info.plist"

clang -fobjc-arc packaging/icon.m -framework AppKit -o "$work/icon"
"$work/icon" "$work/icon.png"
for size in 16 32 128 256; do
    double=$((size * 2))
    sips -z $size $size "$work/icon.png" --out "$work/Sweep.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $double $double "$work/icon.png" --out "$work/Sweep.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$work/Sweep.iconset" -o "$app/Contents/Resources/Sweep.icns"

codesign --force --options runtime --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "built $app"
