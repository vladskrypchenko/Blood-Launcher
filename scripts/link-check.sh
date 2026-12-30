#!/bin/zsh
# Builds build/NAME from scripts/TEST.m and the app's C files. Usage: link-check.sh TEST NAME
set -e
cd "$(dirname "$0")/.."
objects=$PWD/build/$2.parts
rm -rf $objects && mkdir -p $objects
trap 'rm -rf $objects' EXIT
frameworks=(AppKit IOKit ServiceManagement ApplicationServices ImageIO NaturalLanguage QuartzCore QuickLookThumbnailing UniformTypeIdentifiers Vision AVFAudio AudioToolbox CoreAudio Carbon Security)
pids=()
for file in scripts/$1.m src/{voice,speech,fetch,ask,capsule,keys,setup,update,clip,mac,system}.m src/power.c; do
  flags=(-O1 -Wall -Wextra -Werror -mmacosx-version-min=26.0)
  [[ $file == *.m ]] && flags+=(-fobjc-arc)
  clang $flags -c $file -o $objects/${${file:t}//./-}.o & pids+=$!
done
for pid in $pids; do wait $pid; done
clang $objects/*.o -mmacosx-version-min=26.0 -lz ${(z)${(j: :)frameworks/#/-framework }} -o build/$2
