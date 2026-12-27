#!/bin/zsh
# Checks that the app replaces itself with a newer version, and with nothing else. About 5 seconds.
# Needs an Apple Development certificate, as only a signed app updates itself. Nothing is downloaded.
set -e
cd "$(dirname "$0")/.."
identity=$(security find-identity -v -p codesigning | sed -nE 's/.*([0-9A-F]{40}) "Apple Development.*/\1/p' | head -1)
[[ -n $identity ]] || { echo "no Apple Development certificate, skipped"; exit 0; }
root=$PWD/build/update-test
rm -rf $root && mkdir -p $root
trap 'rm -rf $root' EXIT
./scripts/link-check.sh update-test update-check

# app FOLDER VERSION SIGNATURE [IDENTIFIER]
app() {
  local at=$1/Blouncher.app/Contents id=${4:-dev.blouncher.update-test}
  mkdir -p $at/MacOS
  cp build/update-check $at/MacOS/Blouncher
  print "<plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>$id</string><key>CFBundleExecutable</key><string>Blouncher</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>$2</string><key>LSUIElement</key><true/></dict></plist>" > $at/Info.plist
  codesign -f -s $3 $1/Blouncher.app 2>/dev/null
}
# release NAME VERSION: packs NAME/new as the latest release
release() {
  local out=$root/$1/releases
  mkdir -p $out/latest/download $out/download/v$2
  ditto -c -k --keepParent $root/$1/new/Blouncher.app $out/download/v$2/Blouncher-$2-arm64.zip
  (cd $out/download/v$2 && shasum -a 256 *.zip) > $out/latest/download/SHA256SUMS
}
failed=0
# try NAME WANTED VERSION-AFTER
try() {
  local at=$root/$1
  local got=$(BLOUNCHER_RELEASES=file://$at/releases BLOUNCHER_SAID=$at/said $at/old/Blouncher.app/Contents/MacOS/Blouncher)
  local now=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $at/old/Blouncher.app/Contents/Info.plist)
  [[ $got == $2* && $now == $3 ]] && print "ok   $1" || { print "FAILED $1: $got, version $now"; failed=1 }
}

for name in newer damaged stranger unsigned other-app wrong-version same older none; do app $root/$name/old 1.9.0 $identity; done
app $root/newer/new 1.10.0 $identity;         release newer 1.10.0
app $root/damaged/new 1.10.0 $identity;       release damaged 1.10.0
print x >> $root/damaged/releases/download/v1.10.0/Blouncher-1.10.0-arm64.zip
app $root/stranger/new 1.10.0 $identity
print x >> $root/stranger/new/Blouncher.app/Contents/Info.plist;  release stranger 1.10.0
app $root/unsigned/new 1.10.0 -;              release unsigned 1.10.0
app $root/other-app/new 1.10.0 $identity com.example.other; release other-app 1.10.0
app $root/wrong-version/new 1.8.0 $identity;  release wrong-version 1.10.0
app $root/same/new 1.9.0 $identity;           release same 1.9.0
app $root/older/new 1.8.9 $identity;          release older 1.8.9

try newer placed 1.10.0
for name in damaged stranger unsigned other-app wrong-version; do try $name "The update came damaged" 1.9.0; done
for name in same older none; do try $name "nothing newer" 1.9.0; done
for i in {1..50}; do [[ -s $root/newer/said ]] && break; sleep 0.1; done
[[ $(<$root/newer/said) == "opened 1.10.0" ]] && print "ok   opens again" || { print "FAILED opens again"; failed=1 }
codesign --verify --strict $root/newer/old/Blouncher.app && print "ok   still signed" || failed=1
exit $failed
