#!/bin/zsh
# Runs the clipboard checks, about 6 seconds. They use a clipboard of their own.
set -e
set -o pipefail
cd "$(dirname "$0")/.."
mkdir -p build
# Not the system's temporary folder: files there are passing ones, which the app treats differently.
root=$PWD/build/clip-test
rm -rf $root && mkdir -p $root
trap 'rm -rf $root' EXIT
./scripts/link-check.sh clip-test clip-check
# Four parts at once, each with its own clipboard and folder.
pids=()
for part in 1 2 3 4; do
  mkdir $root/$part
  build/clip-check $root/$part $part 2>&1 | grep -v sandbox_extension_consume &
  pids+=$!
done
failed=0
for pid in $pids; do wait $pid || failed=1; done
exit $failed
