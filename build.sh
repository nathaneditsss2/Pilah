#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
app=".build/Pilah.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
plutil -lint Info.plist
cp Info.plist "$app/Contents/"
swift Tools/Icon.swift
iconutil --convert icns .build/Pilah.iconset --output "$app/Contents/Resources/Pilah.icns"
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -O -whole-module-optimization Sources/*.swift -o "$app/Contents/MacOS/Pilah"
codesign --force --sign - --identifier local.nathan.pilah "$app"
codesign --verify --strict "$app"
echo "Ready: $PWD/$app"
