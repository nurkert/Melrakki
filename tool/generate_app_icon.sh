#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Renders the app icon of brand.yaml for every platform. Needs rsvg-convert and ImageMagick.
set -eu
cd "$(dirname "$0")/.."
square=$(sed -n 's/^app_icon: //p' brand.yaml)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# frame <file> <margin> <radius>: the square artwork inside a rounded shape
frame() {
  side=$((1024 - 2 * $2))
  {
    printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">'
    printf '<clipPath id="frame"><rect x="%s" y="%s" width="%s" height="%s" rx="%s"/></clipPath>' "$2" "$2" "$side" "$side" "$3"
    printf '<g clip-path="url(#frame)"><svg x="%s" y="%s" width="%s" height="%s" viewBox="0 0 1024 1024">' "$2" "$2" "$side" "$side"
    sed -e 's/^<svg[^>]*>//' -e 's/<\/svg>$//' "$square"
    printf '</svg></g></svg>\n'
  } > "$1"
}
render() { rsvg-convert -w "$2" -h "$2" "$1" -o "$3"; }

frame "$work/mac.svg" 100 185    # Apple's grid for macOS icons
frame "$work/round.svg" 32 210   # Linux, Windows, Android

mac=app/macos/Runner/Assets.xcassets/AppIcon.appiconset
for size in 16 32 64 128 256 512 1024; do render "$work/mac.svg" $size "$mac/app_icon_$size.png"; done

# iOS rounds the corners itself and refuses transparency.
for file in app/ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png; do
  spec=$(basename "$file" .png | sed 's/Icon-App-//')
  size=$(echo "$spec" | awk -F'[x@]' '{print $1 * $3}')
  render "$square" "$size" "$work/ios.png"
  magick "$work/ios.png" -alpha off "PNG24:$file"
done

for entry in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  render "$work/round.svg" "${entry#*:}" "app/android/app/src/main/res/mipmap-${entry%:*}/ic_launcher.png"
done

# Android draws the small sign of a notice in one colour and looks only at what is transparent.
sed 's/currentColor/#fff/g' brand/logo-mono.svg > "$work/notice.svg"
for entry in mdpi:24 hdpi:36 xhdpi:48 xxhdpi:72 xxxhdpi:96; do
  mkdir -p "app/android/app/src/main/res/drawable-${entry%:*}"
  render "$work/notice.svg" "${entry#*:}" "app/android/app/src/main/res/drawable-${entry%:*}/ic_notice.png"
done

for size in 16 24 32 48 64 128 256; do render "$work/round.svg" $size "$work/win-$(printf %03d $size).png"; done
magick "$work"/win-*.png app/windows/runner/resources/app_icon.ico

mkdir -p app/linux/icons
cp "$work/round.svg" app/linux/icons/app.svg
for size in 48 128 256 512; do render "$work/round.svg" $size "app/linux/icons/app-$size.png"; done
