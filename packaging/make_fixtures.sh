#!/bin/sh
# Fills an empty folder with made-up files to try Sweep on: make_fixtures.sh DIR
set -eu
[ $# -eq 1 ] || { echo "usage: make_fixtures.sh DIR" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
[ ! -e "$1/Desktop" ] && [ ! -e "$1/Downloads" ] || { echo "$1 is not empty enough: it has a Desktop or Downloads folder" >&2; exit 1; }
mkdir -p "$1/Desktop" "$1/Downloads"
tool=$(mktemp -d)
trap 'rm -rf "$tool"' EXIT
clang -fobjc-arc "$here/make_fixtures.m" -framework AppKit -o "$tool/draw"

i=1
for spec in "1600 1000" "900 1400" "1440 900" "800 800" "1200 700"; do
    file="$1/Desktop/sweep-fixture-Screenshot 2026-0$i-1$i at 10.2$i.png"
    "$tool/draw" "$file" $spec $((i * 3))
    xattr -w com.apple.metadata:kMDItemIsScreenCapture 1 "$file"
    touch -t "2026060$i""1200" "$file"
    i=$((i + 1))
done
"$tool/draw" "$1/Downloads/sweep-fixture-holiday-photo.png" 1500 1100 41
sips -s format pdf "$1/Downloads/sweep-fixture-holiday-photo.png" --out "$1/Downloads/sweep-fixture-invoice-march.pdf" >/dev/null
seq 1 4000 | sed 's/^/row,value,/' > "$1/Downloads/sweep-fixture-export.csv"
dd if=/dev/urandom of="$1/Downloads/sweep-fixture-installer.dmg" bs=1048576 count=24 2>/dev/null
cp "$1/Downloads/sweep-fixture-holiday-photo.png" "$1/Downloads/sweep-fixture-holiday-photo (1).png"
cp "$1/Downloads/sweep-fixture-holiday-photo.png" "$1/Desktop/sweep-fixture-holiday-photo copy.png"
dd if=/dev/urandom of="$1/Downloads/sweep-fixture-video.mov" bs=1048576 count=9 2>/dev/null
cp "$1/Downloads/sweep-fixture-video.mov" "$1/Downloads/sweep-fixture-video (1).mov"
# Things Sweep must leave alone.
echo secret > "$1/Downloads/.sweep-fixture-hidden"
ln -s "$1/Desktop" "$1/Downloads/sweep-fixture-link"
mkdir -p "$1/Downloads/sweep-fixture-project" "$1/Downloads/sweep-fixture-Thing.app"
echo code > "$1/Downloads/sweep-fixture-project/main.c"
touch -t 202603011200 "$1/Downloads/sweep-fixture-installer.dmg"
echo "fixtures in $1"
