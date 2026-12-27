#!/bin/bash
# Puts the approval page together in one folder: the live pages, built, and the photos as JPEG.
#   bash design/mascote-3d/pagina/montar.sh <folder>
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); OUT=${1:?folder}; mkdir -p "$OUT/fotos"
(cd "$HERE/../../../windows" && npx vite build --config ../design/mascote-3d/live/vite.config.ts --logLevel warn)
mkdir -p "$OUT/assets"; cp "$HERE/index.html" "$HERE/../live/dist/"*.html "$OUT/"
# No voice messages here, and an .m4a keeps the page from being shared outside the organization.
find "$HERE/../live/dist/assets" -type f ! -name '*.m4a' -exec cp {} "$OUT/assets/" \;
for f in "$HERE"/../4k/*.png; do n=$(basename "$f" .png); [ "$OUT/fotos/$n-4k.jpg" -nt "$f" ] && continue
  sips -s format jpeg -s formatOptions 90 "$f" --out "$OUT/fotos/$n-4k.jpg" >/dev/null
  sips -s format jpeg -s formatOptions 88 -z 1080 1920 "$f" --out "$OUT/fotos/$n-hd.jpg" >/dev/null
  sips -s format jpeg -s formatOptions 82 -z 270 480 "$f" --out "$OUT/fotos/$n-mini.jpg" >/dev/null
done
du -sh "$OUT"
