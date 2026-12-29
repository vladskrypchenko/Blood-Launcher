#!/bin/zsh
# Runs the clipboard checks, about 10 seconds. They use clipboards of their own.
set -e
set -o pipefail
cd "$(dirname "$0")/.."
mkdir -p build
# Not the system's temporary folder: files there are passing ones, which the app treats differently.
root=$PWD/build/clip-test
rm -rf $root && mkdir -p $root
trap 'rm -rf $root' EXIT
export BLOOD_CACHE_MAX_GB=2
# One builds the app's C files, the other watches the clipboard the way the app does.
./scripts/link-check.sh clip-test clip-check & linked=$!
.tools/blood-0.0.26/blood build blouncher.check.copies.main --dev -o build/copies-check >/dev/null
wait $linked
# Four parts at once, each with its own clipboard and folder.
pids=()
for part in 1 2 3 4; do
  mkdir $root/$part
  # Not a plain pipe: zsh forgets how the first command of one in the background ended.
  build/clip-check $root/$part $part > >(grep -v sandbox_extension_consume) 2>&1 &
  pids+=$!
done
over=$(BLOUNCHER_PASTEBOARD=dev.blouncher.test.$$ build/copies-check over $root)
failed=0
[[ $over == 'true [0 just copied]' ]] || { print -r "FAILED a copy just before our own write: $over"; failed=1; }
for pid in $pids; do wait $pid || failed=1; done
exit $failed
