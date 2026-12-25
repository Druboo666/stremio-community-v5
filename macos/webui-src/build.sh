#!/bin/bash
# Rebuilds Resources/mystremio/webui: Stremio's own web interface plus MyStremio's pages.
#
#   webui-src/build.sh [folder]     folder keeps the checkout for next time
#
# Needs git, python3, Node 22 and pnpm.
set -euo pipefail
cd "$(dirname "$0")"
SRC="$PWD"
OUT="$SRC/../Resources/mystremio/webui"
TAG=v6.3.2
COMMIT=5306f4e313507787e76a7ae1060d321716996341

WORK="${1:-$(mktemp -d)/stremio-web}"
[ -d "$WORK/.git" ] || git clone --quiet --depth 1 --branch "$TAG" https://github.com/Stremio/stremio-web "$WORK"
[ "$(git -C "$WORK" rev-parse HEAD)" = "$COMMIT" ] || { echo "$WORK is not stremio-web $TAG"; exit 1; }

git -C "$WORK" checkout --quiet -- .
rm -rf "$WORK/src/mystremio" "$WORK/build" "$WORK/node_modules/.modules.yaml"
(cd "$WORK" && CI=1 pnpm install --frozen-lockfile --force)
cp -R mystremio "$WORK/src/"
python3 -I apply.py "$WORK"
(cd "$WORK" && pnpm run build)

# Runs before Stremio's engine: skips switched-off add-ons and unwanted metadata sources.
worker="$WORK/build/$COMMIT/scripts/worker.js"
cat worker-prelude.js "$worker" > "$worker.new" && mv "$worker.new" "$worker"

# The app serves these files itself: no offline worker, no iOS splash pictures or store screenshots.
rm -rf "$WORK"/build/{service-worker.js,workbox-*,screenshots} "$WORK"/build/images/splash
find "$WORK/build" -name '*.map' -delete
rm -rf "$OUT/$COMMIT" "$OUT"/{favicons,fonts,images,themes,index.html,manifest.json}
find "$OUT" -maxdepth 1 -type d -regex '.*/[0-9a-f]\{40\}' -exec rm -rf {} +
cp -R "$WORK/build/" "$OUT/"
cp "$SRC/../Resources/mystremio/modules/custom_preboot.js" "$OUT/mystremio-preboot.js"
