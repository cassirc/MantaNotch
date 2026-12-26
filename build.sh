#!/bin/bash
# Compila MantaNotch, la installa in Applicazioni e la avvia. Uso: bash build.sh
set -euo pipefail
cd "$(dirname "$0")"
exec > >(tee build.log) 2>&1   # copia dei messaggi, utile per gli errori
if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then
  echo "MantaNotch richiede macOS 14 o successivo. Qui c'è macOS $(sw_vers -productVersion): aggiorna il Mac e riprova."
  echo "MantaNotch needs macOS 14 or later. This Mac has macOS $(sw_vers -productVersion): update it and try again."
  exit 1
fi
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Mancano gli strumenti Apple: esegui  xcode-select --install  e poi riprova."
  echo "Apple tools are missing: run  xcode-select --install  and try again."
  exit 1
fi
swift build -c release
APP=".build/MantaNotch.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/MantaNotch" "$APP/Contents/MacOS/MantaNotch"
cp Info.plist "$APP/Contents/Info.plist"
# Numero interno, che deve crescere a ogni versione: 0.13.2 diventa 1302.
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
BUILD="$(echo "$VERSION" | awk -F. '{ print $1 * 10000 + $2 * 100 + $3 }')"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"
echo "MantaNotch $VERSION ($BUILD)"
mkdir -p "$APP/Contents/Resources"
cp -R Lingue/*.lproj "$APP/Contents/Resources/"   # testi delle richieste di permesso

# Icona: per cambiarla sostituisci Icona.png (quadrata, meglio 1024 x 1024).
if [ -f Icona.png ]; then
  SET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$SET" "$APP/Contents/Resources"
  for s in 16 32 128 256 512; do
    # Nelle misure minuscole gli occhi sono più grandi, altrimenti spariscono.
    FROM=Icona.png
    if [ $s -le 32 ] && [ -f Icona-piccola.png ]; then FROM=Icona-piccola.png; fi
    sips -s format png -z $s $s "$FROM" --out "$SET/icon_${s}x${s}.png" >/dev/null
    sips -s format png -z $((s * 2)) $((s * 2)) "$FROM" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"
  touch "$APP"   # fa rileggere l'icona al Finder
fi
# Con la firma fissa (vedi firma.sh) macOS ricorda i permessi tra una compilazione e l'altra.
# Chi aveva creato la firma quando l'app si chiamava NotchLab può continuare a usarla.
FIRMA="MantaNotch Firma"
security find-certificate -c "$FIRMA" >/dev/null 2>&1 || FIRMA="NotchLab Firma"
if security find-certificate -c "$FIRMA" >/dev/null 2>&1 \
   && codesign --force --sign "$FIRMA" "$APP"; then
  echo "Firma fissa applicata. / Signed with your certificate."
else
  codesign --force --sign - "$APP"
  echo "Firma provvisoria: macOS può richiedere i permessi. Per evitarlo esegui  bash firma.sh"
  echo "Temporary signature: macOS may ask for permissions again. To avoid it run  bash firma.sh"
fi

# Una sola copia sul Mac: sostituisce quella in Applicazioni.
DEST="/Applications"
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
pkill -x MantaNotch 2>/dev/null && sleep 1 || true
# Fino alla 0.14 l'app si chiamava NotchLab: si toglie quella vecchia, controllando che sia proprio la nostra.
for OLD in /Applications/NotchLab.app "$HOME/Applications/NotchLab.app"; do
  if [ "$(defaults read "$OLD/Contents/Info" CFBundleIdentifier 2>/dev/null)" = "io.github.notchlab" ]; then
    pkill -x NotchLab 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x NotchLab >/dev/null || break; sleep 0.5; done
    rm -rf "$OLD"
    echo "Tolta la vecchia NotchLab: i tuoi dati passano a MantaNotch."
  fi
done
rm -rf "$DEST/MantaNotch.app" "MantaNotch.app"
ditto "$APP" "$DEST/MantaNotch.app"
rm -rf "$APP"
open "$DEST/MantaNotch.app"
echo "Fatto: MantaNotch è installata in $DEST ed è in esecuzione."
echo "Done: MantaNotch is installed in $DEST and running."
