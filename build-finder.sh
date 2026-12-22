#!/bin/zsh
# Builds "build/Voicemail Finder.app", the small app that looks for voicemail. Publishes nothing.
set -e -o pipefail
cd "$(dirname "$0")"
FLAGS=(-c release --product VoicemailFinder --scratch-path .build/app)
swift build "${FLAGS[@]}"
BIN=$(swift build "${FLAGS[@]}" --show-bin-path)
APP="build/Voicemail Finder.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/VoicemailFinder" "$APP/Contents/MacOS/VoicemailFinder"
# The debug symbols name every source file with its full path, which has the builder's user name in it.
strip -S "$APP/Contents/MacOS/VoicemailFinder"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Voicemail Finder</string>
  <key>CFBundleIdentifier</key><string>io.github.axialforge.voicemail-finder</string>
  <key>CFBundleExecutable</key><string>VoicemailFinder</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>NSHumanReadableCopyright</key><string>© 2026 AxialForge</string>
  <key>LSMinimumSystemVersion</key><string>14.4</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict></plist>
PLIST
# Always the same identity: macOS ties Full Disk Access to it.
ID=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/{print $2; exit}')
[[ -z "$ID" ]] && echo "No Developer ID found: signing ad hoc. Full Disk Access must be granted again after every build."
codesign --force --options runtime --sign "${ID:--}" "$APP"
echo "Built $APP"
