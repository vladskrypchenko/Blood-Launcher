#!/bin/zsh
# Prints the memory footprint of build/Blouncher.app after each kind of use. Needs build/drive.
cd ${0:h}/..
data=$(mktemp -d)
print "9000\t$(date +%s)\t/System/Library/CoreServices/Finder.app" > $data/usage.tsv
BLOUNCHER_DATA=$data build/Blouncher.app/Contents/MacOS/Blouncher 2>/dev/null & pid=$!
trap "kill $pid; rm -r $data" EXIT
report() {
    footprint $pid | awk -v name="$1" '/Footprint:/ { total = $5 " " $6 } /graphics|IOSurface|Malloc Small/ { rest = rest " |" $0 } END { print name ":", total, rest }' | tr -s ' '
}
sleep 1.5; report start
timeout 20 build/drive $pid 49 latency 1 >/dev/null; report "one show"
timeout 20 build/drive $pid 49 show term >/dev/null; report "typed term"
timeout 20 build/drive $pid 49 show caff >/dev/null; report "typed caff"
sleep 8; report "8 s idle"
[[ -n $1 ]] && vmmap $pid | grep -E 'IOSurface|graphics|IOAccel' | sort -k4 | head -90
