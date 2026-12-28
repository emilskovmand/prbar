#!/usr/bin/env bash
# Draws the icons. Needs rsvg-convert (librsvg) and convert (ImageMagick); run it again after a change here.
set -euo pipefail
cd "$(dirname "$0")"

GLYPH='<g fill="none" stroke="#fff" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round">
  <circle cx="10" cy="9.5" r="2.4"/><circle cx="10" cy="22.5" r="2.4"/><circle cx="22" cy="22.5" r="2.4"/>
  <path d="M10 12v8M22 20v-6.5a4 4 0 0 0-4-4h-2.6M18 6.6l-2.9 2.9L18 12.4"/></g>'
svg() { # name, dot color or nothing
  local dot=""
  [[ -n "${2:-}" ]] && dot="<circle cx='25' cy='7' r='6.6' fill='$2' stroke='#fff' stroke-width='1.6'/>"
  cat > "$1.svg" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
<stop offset="0" stop-color="#4597e0"/><stop offset="1" stop-color="#8f59d6"/></linearGradient></defs>
<rect x="1" y="1" width="30" height="30" rx="7.5" fill="url(#g)"/>$GLYPH$dot</svg>
SVG
}
svg tray; svg tray-needs-you "#ff8a00"; svg tray-failing "#e5322d"
for name in tray tray-needs-you tray-failing; do rsvg-convert -w 32 -h 32 "$name.svg" -o "$name.png"; done
rsvg-convert -w 512 -h 512 tray.svg -o icon.png
sizes=()
for size in 16 24 32 48 64 256; do rsvg-convert -w $size -h $size tray.svg -o "size-$size.png"; sizes+=("size-$size.png"); done
convert "${sizes[@]}" icon.ico
rm size-*.png ./*.svg
