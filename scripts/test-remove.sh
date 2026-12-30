#!/bin/zsh
# Checks removing an app with small apps made for it, about 15 seconds. They have no windows. Nothing goes to the Trash.
set -e
cd "$(dirname "$0")/.."
root=$PWD/build/remove-test
register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
rm -rf $root && mkdir -p $root/copy
trap 'for app in $root/**/*.app(N); do $register -u $app 2>/dev/null; done; pkill -9 -f $root/ || true; rm -rf $root' EXIT
./scripts/link-check.sh remove-test remove-check & linked=$!
print -r '#import <AppKit/AppKit.h>
@interface Host : NSObject <NSApplicationDelegate> @end
@implementation Host
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app { (void)app; return STAYS ? NSTerminateCancel : NSTerminateNow; }
@end
int main(void) { Host *host = [Host new]; NSApplication.sharedApplication.delegate = host; [NSApp run]; }' > $root/app.m
# app PATH NAME STAYS
app() {
  mkdir -p $1/Contents/MacOS
  clang -fobjc-arc -DSTAYS=$3 -framework AppKit $root/app.m -o $1/Contents/MacOS/$2
  print -r "<plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>dev.blouncher.test.${(L)2}</string><key>CFBundleExecutable</key><string>$2</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>" > $1/Contents/Info.plist
}
app $root/Plain.app Plain 0
app $root/Plain.app/Contents/Library/LoginItems/Helper.app Helper 0
app $root/Stubborn.app Stubborn 1
cp -R $root/Plain.app $root/copy/Plain.app
$register -f $root/Plain.app $root/copy/Plain.app $root/Stubborn.app
wait $linked
build/remove-check $root
