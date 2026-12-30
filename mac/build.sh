#!/bin/zsh
# Builds Drift.app. No Xcode needed, only the Command Line Tools.
# ./build.sh          builds into ~/Library/Caches/drift-build
# ./build.sh install  also copies it to /Applications
# Output stays outside the Desktop: iCloud duplicates files there mid-build, and
# macOS tags them with Finder metadata that code signing refuses.
set -e
cd "${0:A:h}"
OUT=~/Library/Caches/drift-build
swift build -c release --product Drift --scratch-path $OUT/swift
A=$OUT/Drift.app/Contents
mkdir -p $A/MacOS $A/Resources $OUT/Drift.iconset
cp $OUT/swift/release/Drift $A/MacOS/Drift
cp ../shared/catalog.json $A/Resources/
swift icon.swift $OUT/Drift.iconset && iconutil -c icns $OUT/Drift.iconset -o $A/Resources/Drift.icns
cat > $A/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.drift.mac</string>
<key>CFBundleName</key><string>Drift</string>
<key>CFBundleExecutable</key><string>Drift</string>
<key>CFBundleIconFile</key><string>Drift</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>NSAppleEventsUsageDescription</key><string>Drift reads the site name of the current tab, so it can tell distracting sites from work.</string>
<key>NSLocalNetworkUsageDescription</key><string>Drift syncs with your phones over your home Wi-Fi.</string>
<key>NSBonjourServices</key><array><string>_drift._tcp</string></array>
</dict></plist>
P
codesign --force --sign - $OUT/Drift.app
echo "Built $OUT/Drift.app"
if [[ $1 == install ]]; then
  ditto $OUT/Drift.app /Applications/Drift.app
  echo "Installed /Applications/Drift.app"
fi
