#!/bin/zsh
# Packs build/Blouncher.app for a release: build/release/{Blouncher-VERSION-arm64.zip,SHA256SUMS,blouncher.rb}
set -e
cd "$(dirname "$0")/.."
version=$(<VERSION)
[[ $version == <->.<->.<-> ]] || { echo "VERSION has to look like 1.2.3" >&2; exit 1; }
built=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/Blouncher.app/Contents/Info.plist)
[[ $built == $version ]] || { echo "build/Blouncher.app is $built, not $version: run scripts/build.sh" >&2; exit 1; }
rm -rf build/release && mkdir -p build/release
asset=Blouncher-$version-arm64.zip
ditto -c -k --sequesterRsrc --keepParent build/Blouncher.app build/release/$asset
(cd build/release && shasum -a 256 $asset > SHA256SUMS)
sed -e "s/@VERSION@/$version/g" -e "s/@SHA256@/$(cut -d' ' -f1 build/release/SHA256SUMS)/g" packaging/blouncher.rb.in > build/release/blouncher.rb
cat build/release/SHA256SUMS
