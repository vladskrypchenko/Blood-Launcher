#!/bin/zsh
# Checks translating on this Mac: the downloads, what comes out, and what can go wrong. About 10 seconds.
# The first run downloads models for English, Russian and Ukrainian, 72 MB, and keeps them in build/packs.
set -e
cd "$(dirname "$0")/.."
root=$PWD/build/tongue-test
packs=$PWD/build/packs
blood=.tools/blood-0.0.26/blood
export BLOOD_CACHE_MAX_GB=2
rm -rf $root && mkdir -p $root $packs
trap 'rm -rf $root' EXIT
revision=$(<src/tinytranslate/REVISION)
[[ $(grep -c $revision src/packs.blood) == 1 ]] || { print "FAIL src/packs.blood is of another revision"; exit 1 }
for name in core en en_in en_out ru ru_in uk uk_in; do
  [[ -s $packs/$name.ttpack.gz ]] || { curl -fsSL -o $packs/$name.part https://raw.githubusercontent.com/dkaraush/tinytranslate/$revision/models/$name.ttpack.gz && mv $packs/$name.part $packs/$name.ttpack.gz }
done
$blood build blouncher.check.main --dev -o build/ask-check >/dev/null
# It is looked for beside the program that asks.
clang -O2 -Wall -Wextra -Werror -Wl,-dead_strip -mmacosx-version-min=26.0 src/tongue/tongue.c -Lsrc/tinytranslate -ltinytranslate -o build/blouncher-tongue
# try WANTED PACKS WORDS...: what comes of a text when the models are at PACKS. WANTED is a pattern, where ¦ stands for |.
try() {
  local got=$(BLOUNCHER_PACKS=$2 build/ask-check "${@:3}" 2>>$root/log </dev/null)
  got=${got//|/¦}
  [[ $got == ${~1} ]] && print -r "ok   $3 ${(j: :)${(@)@:5}[1,60]}: ${${got//$'\n'/⏎}[1,200]}" || { print -r "FAIL $3 ${(j: :)${(@)@:5}[1,60]}: ${got[1,300]}"; return 1 }
}
good=file://$packs/ nowhere=file://$root/nowhere/
# One file is somebody else's.
mkdir $root/bad && cp $packs/*.gz $root/bad/ && cp $packs/uk.ttpack.gz $root/bad/ru.ttpack.gz
failed=0
try "Hi*¦done+Thank*¦done+¦nothing" $good waits $root/one || failed=1
# From here on nothing is left to download, so nowhere is good enough.
pids=()
try "Hi*roll*¦done" $nowhere here $root/one ru en "Привет! Надо откатывать" & pids+=$!
try $'Hi\\!*https://example.com/a\\?b=c&d=1*\n\n  - *src/main.blood\n\n42\n¦done' $nowhere here $root/one ru en $'Привет! Смотри https://example.com/a?b=c&d=1\n\n  - файл src/main.blood\r\n\n42' & pids+=$!
try "Как есть¦done" $nowhere here $root/one ru ru "Как есть" & pids+=$!
try "¦failed: It is not clear what language this is" $nowhere here $root/one "" en 42 & pids+=$!
try "¦failed: This language can't be translated on this Mac" $nowhere here $root/one xx en "Saluton" & pids+=$!
try "¦failed: The model was not downloaded. Check the internet" $nowhere here $root/two ru en Привет & pids+=$!
try "¦failed: The model came damaged. Try again" file://$root/bad/ here $root/three ru en Привет & pids+=$!
# A file that is there but broken must not hang the app.
cp -R $root/one $root/four && print broken > $(print -r $root/four/translate/*/ru_in.ttpack)
try "¦failed: The translator quit without an answer" $nowhere here $root/four ru en Привет & pids+=$!
long=$(for i in {1..400}; do print "Напишите, пожалуйста, клиенту, что мы не успеваем к пятнице, строка $i."; done)
BLOUNCHER_PACKS=$nowhere build/ask-check here $root/one ru en $long > $root/long & pids+=$!
for pid in $pids; do wait $pid || failed=1; done
(( $(grep -c client $root/long) == 400 && $(wc -l < $root/long) == 401 )) && [[ $(tail -1 $root/long) == "|done" ]] && print "ok   a long text: 400 lines" || { print "FAIL a long text: $(tail -2 $root/long)"; failed=1 }
[[ ! -e $root/three/translate/$revision[1,8]/ru.ttpack ]] && print "ok   the damaged file was not kept" || { print "FAIL the damaged file was kept"; failed=1 }
(( failed )) && cat $root/log
exit $failed
