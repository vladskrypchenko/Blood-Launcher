#!/bin/zsh
# Checks dictation and translation, about 15 seconds.
# Needs bun for the stand-in servers. The first run downloads the speech model, 35 MB. No microphone, no keys, no paid requests.
set -e
set -o pipefail
cd "$(dirname "$0")/.."
root=$PWD/build/voice-test
rm -rf $root && mkdir -p $root
./scripts/link-check.sh voice-test voice-check
clang -O2 -Wall -Wextra -Werror -mmacosx-version-min=26.0 src/ear/ear.c -Lsrc/tinyasr -ltinyasr -o build/blouncher-ear
bun scripts/voice-servers.ts > $root/ports & servers=$!
trap 'kill $servers 2>/dev/null; rm -rf $root' EXIT
for i in {1..100}; do [[ -s $root/ports ]] && break; sleep 0.1; done
pids=()
for part in local soniox claude chatgpt typing; do
  mkdir $root/$part
  build/voice-check $part $root/$part $(<$root/ports) 2>$root/$part.log > >(sed "s/^/$part: /") & pids+=$!
done
failed=0
for pid in $pids; do wait $pid || failed=1; done
(( failed )) && cat $root/*.log
exit $failed
