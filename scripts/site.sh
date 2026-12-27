#!/bin/zsh
# Puts the website together in build/site. With --publish, sends it to https://blouncher.vlad.wf.
# Needs uv. Publishing needs the Netlify CLI, signed in.
set -e
cd ${0:h}/..
uv run -q --with fonttools --with brotli --with numpy --with pillow python site/build.py
# Drawing the page's picture draws the README's one again, the same.
[[ $1 != --publish ]] || netlify deploy --prod --dir build/site --site e5983ddc-ec7c-421d-a70d-be98685c3e43 --json | grep -E '"(url|deploy_id)"'
