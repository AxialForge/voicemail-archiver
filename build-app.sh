#!/bin/zsh
# Builds "build/Voicemail Archiver.app". Publishes nothing.
# OUT=<folder in this one> builds somewhere else, for example while the app in build/ is in use.
# UNIVERSAL=1 includes Intel Macs.
# TEST=1 makes "build/test/Voicemail Archiver Test.app" with its own bundle ID, to try made-up data next to the real one.
set -e -o pipefail
cd "$(dirname "$0")"
FLAGS=(-c release --product VoicemailArchiverApp --scratch-path .build/app)
[[ -n "$UNIVERSAL" ]] && FLAGS+=(--arch arm64 --arch x86_64)
swift build "${FLAGS[@]}"
BIN=$(swift build "${FLAGS[@]}" --show-bin-path)
NAME="Voicemail Archiver" ID=io.github.axialforge.voicemail-archiver APP="${OUT:-build}/Voicemail Archiver.app"
[[ -n "$TEST" ]] && NAME="Voicemail Archiver Test" ID=$ID.test APP="build/test/Voicemail Archiver Test.app"
# Never pull the app out from under someone who is using it.
pgrep -f "$PWD/$APP/Contents/MacOS" >/dev/null && { echo "$NAME is running from $APP. Quit it first."; exit 1; }
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/VoicemailArchiverApp" "$APP/Contents/MacOS/VoicemailArchiver"
# The debug symbols name every source file with its full path, which has the builder's user name in it.
strip -S "$APP/Contents/MacOS/VoicemailArchiver"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The licenses of everything inside. The app shows this file from its Help menu.
{ echo "Voicemail Archiver\n"; cat LICENSE; echo "\n\nSQLCipher\n"; cat Sources/CSQLCipher/LICENSE.md } > "$APP/Contents/Resources/Licenses.txt"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleExecutable</key><string>VoicemailArchiver</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.4.1</string>
  <key>CFBundleVersion</key><string>7</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>© 2026 AxialForge</string>
  <key>LSMinimumSystemVersion</key><string>14.4</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSContactsUsageDescription</key><string>Shows names instead of phone numbers. Contacts are never stored in the archive or sent anywhere.</string>
</dict></plist>
PLIST
# Always the same identity: macOS ties Full Disk Access and the Keychain item to it.
SIGN=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/{print $2; exit}')
[[ -z "$SIGN" ]] && echo "No Developer ID found: signing ad hoc. Full Disk Access must be granted again after every build."
# Notarizing needs a timestamp from Apple.
STAMP=(); [[ -n "$UNIVERSAL" ]] && STAMP=(--timestamp)
codesign --force "${STAMP[@]}" --options runtime --entitlements Config/App.entitlements --sign "${SIGN:--}" "$APP"
echo "Built $APP"
