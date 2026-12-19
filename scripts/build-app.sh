#!/bin/sh
# Builds dist/Switchlamp.app from source with the Swift toolchain of the Xcode Command Line
# Tools (xcode-select --install), and signs it ad hoc: it runs on the Mac that built it.
# herdr runs this on `herdr plugin install`; run it yourself after `herdr plugin link`.
set -eu
cd "$(dirname "$0")/.."

command -v swift >/dev/null 2>&1 || {
    echo "switchlamp: swift not found. Install the Command Line Tools: xcode-select --install" >&2
    exit 1
}

swift build -c release --product Switchlamp
bin="$(swift build -c release --show-bin-path)/Switchlamp"
version="$(sed -n 's/^version = "\(.*\)"$/\1/p' herdr-plugin.toml)"

app=dist/Switchlamp.app
tmp=dist/.Switchlamp.app.tmp
rm -rf "$tmp"
mkdir -p "$tmp/Contents/MacOS"
cp "$bin" "$tmp/Contents/MacOS/Switchlamp"
cat > "$tmp/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.trustxai.switchlamp</string>
  <key>CFBundleName</key><string>Switchlamp</string>
  <key>CFBundleExecutable</key><string>Switchlamp</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${version:-0.0.0}</string>
  <key>CFBundleVersion</key><string>${version:-0.0.0}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>A double click on a row asks Ghostty to show that agent in your herdr window.</string>
</dict>
</plist>
EOF
codesign --force --sign - "$tmp" >/dev/null
rm -rf "$app"
mv "$tmp" "$app"
echo "switchlamp: built $app ($version)"
