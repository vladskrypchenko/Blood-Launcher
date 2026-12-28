#!/bin/zsh
# Downloads the pinned Blood compiler into .tools, checked against its published SHA-256.
set -e
cd "$(dirname "$0")/.."
version=0.0.25
hash=d480f13c805a11a829297fd5dcc9cb0cef71fbcbbacae87725dd3edaabdbe566
[[ -x .tools/blood-$version/blood ]] && exit 0
mkdir -p .tools
curl -fsSL --proto '=https' -o .tools/blood.tgz \
  https://github.com/anomalyco/blood/releases/download/v$version/blood-$version-macos-arm64.tar.gz
echo "$hash  .tools/blood.tgz" | shasum -a 256 -c -
mkdir .tools/blood-$version
tar -xzf .tools/blood.tgz -C .tools/blood-$version
rm .tools/blood.tgz
