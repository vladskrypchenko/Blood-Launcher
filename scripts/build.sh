#!/bin/zsh
# Checks, tests and builds build/Blouncher.app. NAME and ID are the only places the app is named for macOS.
set -e
cd "$(dirname "$0")/.."
NAME=Blouncher
ID=dev.blouncher.app
VERSION=0.1.0
./scripts/bootstrap.sh
blood=.tools/blood-0.0.23/blood
export BLOOD_CACHE_MAX_GB=2
$blood check
$blood test
app=build/$NAME.app/Contents
mkdir -p $app/MacOS
$blood build blouncher.main --release -o $app/MacOS/$NAME
strip -x $app/MacOS/$NAME 2>/dev/null
cat > $app/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleExecutable</key><string>$NAME</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
mkdir -p $app/Library/LaunchDaemons
cp src/lid/dev.blouncher.lid.plist $app/Library/LaunchDaemons/
clang -fobjc-arc -O2 -Wall -Wextra -Werror -mmacosx-version-min=26.0 src/lid/helper.m src/power.c \
  -framework Foundation -framework IOKit -o $app/MacOS/blouncher-lid
# A stable identity lets macOS remember permissions between builds. Ad hoc works, but forgets them.
identity=$(security find-identity -v -p codesigning | sed -nE 's/.*([0-9A-F]{40}) "Apple Development.*/\1/p' | head -1)
# The hardened runtime keeps other programs from loading code into the app and using its helper.
codesign -f -o runtime -i dev.blouncher.lid -s "${identity:--}" $app/MacOS/blouncher-lid
codesign -f -o runtime -s "${identity:--}" build/$NAME.app
codesign --verify --strict --deep build/$NAME.app
