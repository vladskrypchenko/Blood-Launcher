#!/bin/zsh
# Draws the pictures of the README into docs/assets. Needs uv and Google Chrome.
# The windows in them come from art/shots.
set -e
cd ${0:h}/../art
python=(uv run -q --with fonttools --with brotli --with numpy python)
$python hero.py
$python panels.py
cd ../docs/assets
profile=$(mktemp -d)
trap 'rm -r $profile' EXIT
for file in *.build.svg; do
  size=($(sed -E 's/.*viewBox="0 0 ([0-9]+) ([0-9]+)".*/\1 \2/;q' $file | head -1))
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir=$profile --hide-scrollbars --default-background-color=00000000 \
    --force-device-scale-factor=1.5 --window-size=${size[1]},${size[2]} --virtual-time-budget=1500 --screenshot=$PWD/${file:r:r}.png file://$PWD/$file 2>/dev/null
  uv run -q --with pillow python -c "import sys; from PIL import Image; f = sys.argv[1]; Image.open(f).convert('RGBA').quantize(256, dither=0).save(f, optimize=True)" ${file:r:r}.png
done
rm *.build.svg
ls -l | awk 'NR > 1 { print $5, $9 }'
