#!/bin/zsh
# Tests the lid helper without root: a copy with a fake pmset runs as a temporary agent of this user.
# Needs an Apple Development certificate, because the helper only talks to an app from its own team.
cd ${0:h}/..
identity=$(security find-identity -v -p codesigning | sed -nE 's/.*([0-9A-F]{40}) "Apple Development.*/\1/p' | head -1)
[[ -n $identity ]] || { print "no Apple Development certificate"; exit 2 }
box=$(mktemp -d); box=${box:A}
label=dev.blouncher.lid.test
job=gui/$(id -u)/$label
flags=(-fobjc-arc -O1 -Wall -Wextra -Werror -mmacosx-version-min=26.0 -framework Foundation -framework IOKit)
clang $flags -DTEST_FOLDER="\"$box\"" src/lid/helper.m src/power.c -o $box/helper || exit 1
clang $flags scripts/lid-client.m -o $box/client || exit 1
cp $box/client $box/other-id; cp $box/client $box/no-team
codesign -s $identity -i dev.blouncher.lid $box/helper 2>/dev/null
codesign -s $identity -i dev.blouncher.app $box/client 2>/dev/null
codesign -s $identity -i dev.blouncher.other $box/other-id 2>/dev/null
codesign -f -s - -i dev.blouncher.app $box/no-team 2>/dev/null
print '#!/bin/sh\n[ "$1" = disablesleep ] || exit 1\necho "$2" >> "'$box'/calls"\n[ "$2" = 1 ] && touch "'$box'/disabled" || rm -f "'$box'/disabled"' > $box/pmset
chmod +x $box/pmset
cat > $box/job.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>Program</key><string>$box/helper</string>
<key>MachServices</key><dict><key>$label</key><true/></dict>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>ThrottleInterval</key><integer>1</integer>
</dict></plist>
P
trap 'launchctl bootout $job 2>/dev/null; rm -rf $box' EXIT
failed=0
ok() { if eval "$2"; then print "ok    $1"; else print "FAIL  $1"; failed=1; fi }
off() { [[ ! -e $box/disabled && ! -e $box/active ]] }
settle() { for _ in {1..100}; do off && return 0; sleep 0.1; done; return 1 }
helper() { pgrep -f $box/helper }

touch $box/active $box/disabled
launchctl bootstrap gui/$(id -u) $box/job.plist || exit 1
ok "turns sleep back on after a crash or restart" settle

out=$($box/client 0.5 0); ok "starts a session" '[[ $out == status=0 ]]'
ok "ends it with the connection" settle

$box/client 30 0 > $box/out & client=$!; sleep 0.7
ok "keeps sleep off during a session" '[[ -e $box/disabled && -e $box/active ]]'
out=$($box/client 0.5 0); ok "refuses a second app" '[[ $out == status=1 ]]'
ok "and leaves the first alone" '[[ -e $box/disabled ]]'
out=$($box/no-team 0.5 0); ok "ignores an app without a team" '[[ $out != *status* ]]'
out=$($box/other-id 0.5 0); ok "ignores another app of the team" '[[ $out != *status* ]]'
kill -9 $client; ok "ends when the app is killed" settle

$box/client 30 0 > $box/out & client=$!; sleep 0.7
kill -9 $(helper); ok "ends when the helper is killed" settle
ok "and the app hears about it" '[[ $(<$box/out) == *lost* ]]'; kill $client 2>/dev/null

$box/client 30 0 > $box/out & client=$!; sleep 1.5
kill -TERM $(helper); ok "ends when macOS stops the helper" settle; kill $client 2>/dev/null

out=$($box/client 5 2); ok "ends on time" '[[ $out == status=0*ended=3* ]] && settle'
$box/client 3 0 > $box/out & sleep 0.7; touch $box/low; wait $!
ok "ends on a low battery" '[[ $(<$box/out) == status=0*ended=4* ]] && settle'
out=$($box/client 0.5 0); ok "and doesn't start on one" '[[ $out == status=4 ]] && off'; rm $box/low

touch $box/disabled; before=$(wc -l < $box/calls)
out=$($box/client 0.5 0); sleep 0.3
ok "leaves someone else's setting alone" '[[ $out == status=1 && -e $box/disabled && $(wc -l < $box/calls) == $before ]]'
rm -f $box/disabled
sleep 3.5; ok "exits when unused" '! helper >/dev/null'
exit $failed
