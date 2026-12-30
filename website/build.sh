#!/bin/zsh
# Bundles src/main.js with three.js and GSAP into assets/site.js. Needs Node.
# Packages live in the cache folder, outside iCloud Desktop.
set -e
cd "${0:A:h}"
W=~/Library/Caches/drift-build/site
mkdir -p $W
[[ -d $W/node_modules/three ]] || npm --prefix $W install --no-fund --no-audit three@0.188.0 gsap@3.15.1 esbuild@0.28.2
NODE_PATH=$W/node_modules $W/node_modules/.bin/esbuild src/main.js --bundle --minify --format=iife --target=es2020 --legal-comments=eof --outfile=assets/site.js
