#!/bin/zsh
# Checks dictation and translation, about 15 seconds.
# Needs bun for the stand-in servers. The first run downloads the speech model, 35 MB. No microphone, no keys, no paid requests.
set -e
set -o pipefail
cd "$(dirname "$0")/.."
root=$PWD/build/voice-test
blood=.tools/blood-0.0.25/blood
export BLOOD_CACHE_MAX_GB=2
rm -rf $root && mkdir -p $root
# One builds the app's C files, the other asks the way the app does.
./scripts/link-check.sh voice-test voice-check & linked=$!
$blood build blouncher.check.main --dev -o build/ask-check >/dev/null
wait $linked
clang -O2 -Wall -Wextra -Werror -mmacosx-version-min=26.0 src/ear/ear.c -Lsrc/tinyasr -ltinyasr -o build/blouncher-ear
bun scripts/voice-servers.ts > $root/ports & servers=$!
trap 'kill $servers 2>/dev/null; rm -rf $root' EXIT
for i in {1..100}; do [[ -s $root/ports ]] && break; sleep 0.1; done
pids=()
for part in local soniox typing; do
  mkdir $root/$part
  build/voice-check $part $root/$part ${$(<$root/ports)[1]} 2>$root/$part.log > >(sed "s/^/$part: /") & pids+=$!
done
claude=http://127.0.0.1:${$(<$root/ports)[2]}/v1/messages tool=$PWD/scripts/tool-stand-in.py
# try KEY WANTED WORDS...: what the asker says to them
try() {
  local got=$(BLOUNCHER_KEY_ANTHROPIC=$1 build/ask-check ${@:3} 2>>$root/ask.log </dev/null)
  [[ $got == "$2" ]] && print -r "ask: ok   ${@:3:1} $1: ${got//$'\n'/ }" || { print -r "ask: FAIL ${@:3} with $1: $got"; return 1 }
}
said=$'Hello, “world”.\nПривіт 👋'
try good "$said|done" claude $claude & pids+=$!
try bad "|failed: Claude did not accept the key" claude $claude & pids+=$!
try refuse "$said|failed: Claude refused to do this" claude $claude & pids+=$!
try cut "$said|failed: Claude broke off" claude $claude & pids+=$!
try good "|failed: No connection to Claude" claude http://127.0.0.1:9/ & pids+=$!
try good "Hello, світе 👋|done" code $tool $root/code & pids+=$!
try good "Hello, світе 👋|done" codex $tool $root/codex gpt-6-luna & pids+=$!
try good "Hello, світе 👋|done" codex $tool $root/codex old & pids+=$!
try good "|failed: The ChatGPT limit is used up, try later" codex $tool $root/codex limit & pids+=$!
try good "|failed: Codex quit without an answer" codex $tool $root/codex quit & pids+=$!
try good "|failed: Codex did not start" codex /etc/hosts $root/codex none & pids+=$!
try good "Hello, світе 👋|done+$said|done+|nothing" both $claude $tool $root/both & pids+=$!
try good $'1 plus gpt-6-luna\tGPT-6 Luna' look $tool $root/look & pids+=$!
failed=0
for pid in $pids; do wait $pid || failed=1; done
(( failed )) && cat $root/*.log
exit $failed
