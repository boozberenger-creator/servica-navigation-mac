#!/bin/bash
# ===========================================================================
#  SERVICA, fabrication du logiciel Diaré Avocat Inc. pour Mac
# ---------------------------------------------------------------------------
#  À lancer SUR LE MAC, dans ce dossier :   bash construire.sh
#  Il faut les outils de ligne de commande d'Xcode (gratuits, une fois) :
#      xcode-select --install
#  Résultat : « Diaré Avocat.app » dans ce dossier, à glisser dans Applications.
#  Fabriqué sur place, il s'ouvre sans l'alerte « développeur non identifié ».
#  Sans Mac : GitHub le fabrique sur ses machines (.github/workflows/fabriquer.yml).
# ===========================================================================
set -euo pipefail
ici="$(cd "$(dirname "$0")" && pwd)"
app="$ici/Diaré Avocat.app"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Les outils d'Xcode manquent. Lancez : xcode-select --install"
  echo "puis relancez : bash construire.sh"
  exit 1
fi

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

echo "Compilation…"
# Pour les deux sortes de Mac : puce Apple (arm64) et Intel (x86_64).
tmp="$(mktemp -d)"
for a in arm64 x86_64; do
  swiftc -O -target "$a-apple-macos12.0" -o "$tmp/$a" "$ici/main.swift"
done
lipo -create -output "$app/Contents/MacOS/Diare-Avocat" "$tmp/arm64" "$tmp/x86_64"
cp "$ici/Info.plist" "$app/Contents/Info.plist"

echo "Icône…"
jeu="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$jeu"
for t in 16 32 128 256 512; do
  sips -z $t $t "$ici/icone-512.png" --out "$jeu/icon_${t}x${t}.png" >/dev/null
  d=$((t * 2))
  if [ $d -le 512 ]; then sips -z $d $d "$ici/icone-512.png" --out "$jeu/icon_${t}x${t}@2x.png" >/dev/null; fi
done
iconutil -c icns "$jeu" -o "$app/Contents/Resources/AppIcon.icns"

# Une signature locale : macOS l'exige pour lancer le programme et pour le trousseau.
codesign --force --deep --sign - "$app"

echo "Fabriqué : $app"
echo "Glissez-le dans le dossier Applications, puis ouvrez-le."
