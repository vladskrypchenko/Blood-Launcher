#!/bin/zsh
# Checks, tests and builds build/Blouncher.app. NAME and ID are the only places the app is named for macOS.
set -e
cd "$(dirname "$0")/.."
NAME=Blouncher
ID=dev.blouncher.app
VERSION=$(<VERSION)
./scripts/bootstrap.sh
blood=.tools/blood-0.0.26/blood
export BLOOD_CACHE_MAX_GB=2
$blood check src/main.blood
$blood test
app=build/$NAME.app/Contents
mkdir -p $app/MacOS $app/Resources/{en,uk,ru}.lproj
# Drawn by art/icon.swift, and kept so that a build needs nothing for it.
cp art/blouncher.icns $app/Resources/
# Whose work is in the app, and on what terms.
mkdir -p $app/Resources/licenses
cp LICENSE $app/Resources/licenses/blouncher.txt
cp licenses/switchblade.txt $app/Resources/licenses/
for name in tinyasr tinytranslate; do cp src/$name/LICENSE $app/Resources/licenses/$name.txt; done
$blood build blouncher.main --release -o $app/MacOS/$NAME
strip -x $app/MacOS/$NAME 2>/dev/null
cat > $app/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleExecutable</key><string>$NAME</string>
<key>CFBundleIconFile</key><string>blouncher</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>To hear what you say while dictation is on.</string>
<key>NSAppleEventsUsageDescription</key><string>To empty the Trash, restart, shut down or log out when you choose that in the list.</string>
</dict></plist>
P
# macOS asks in its own language, whatever the app is set to.
words() { print -rl -- "NSMicrophoneUsageDescription = \"$2\";" "NSAppleEventsUsageDescription = \"$3\";" > $app/Resources/$1.lproj/InfoPlist.strings; }
words en "To hear what you say while dictation is on." "To empty the Trash, restart, shut down or log out when you choose that in the list."
words uk "Щоб чути, що ти говориш, поки ввімкнено диктування." "Щоб спорожнити Смітник, перезавантажити чи вимкнути Mac або вийти із сеансу, коли ти вибираєш це у списку."
words ru "Чтобы слышать, что ты говоришь, пока включена диктовка." "Чтобы очистить Корзину, перезагрузить или выключить Mac либо завершить сеанс, когда ты выбираешь это в списке."
mkdir -p $app/Library/LaunchDaemons
cp src/lid/dev.blouncher.lid.plist $app/Library/LaunchDaemons/
clang -fobjc-arc -O2 -Wall -Wextra -Werror -mmacosx-version-min=26.0 src/lid/helper.m src/power.c \
  -framework Foundation -framework IOKit -o $app/MacOS/blouncher-lid
clang -O2 -Wall -Wextra -Werror -mmacosx-version-min=26.0 src/ear/ear.c -Lsrc/tinyasr -ltinyasr -o $app/MacOS/blouncher-ear
clang -O2 -Wall -Wextra -Werror -Wl,-dead_strip -mmacosx-version-min=26.0 src/tongue/tongue.c -Lsrc/tinytranslate -ltinytranslate -o $app/MacOS/blouncher-tongue
strip -x $app/MacOS/blouncher-tongue
# A stable identity lets macOS remember permissions between builds. Ad hoc works, but forgets them.
identity=$(security find-identity -v -p codesigning | sed -nE 's/.*([0-9A-F]{40}) "Apple Development.*/\1/p' | head -1)
# The hardened runtime keeps other programs from loading code into the app and using its helper.
codesign -f -o runtime -i dev.blouncher.ear -s "${identity:--}" $app/MacOS/blouncher-ear
codesign -f -o runtime -i dev.blouncher.tongue -s "${identity:--}" $app/MacOS/blouncher-tongue
codesign -f -o runtime -i dev.blouncher.lid -s "${identity:--}" $app/MacOS/blouncher-lid
codesign -f -o runtime --entitlements src/app.entitlements -s "${identity:--}" build/$NAME.app
codesign --verify --strict --deep build/$NAME.app
