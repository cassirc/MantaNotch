#!/bin/bash
# Prepara una versione da pubblicare su GitHub. Uso: bash pubblica.sh
# 1. aumenta la versione in Info.plist  2. scrivi le novità in novita/  3. esegui questo file
# 4. su GitHub crea una Release e carica i due file della cartella "Da pubblicare".
# La prima volta crea la chiave che firma gli aggiornamenti: resta nel Portachiavi di questo Mac.
set -euo pipefail
cd "$(dirname "$0")"
REPO="https://github.com/cassirc/MantaNotch"
OUT="Da pubblicare"
ACCOUNT="mantanotch"
plist() { /usr/libexec/PlistBuddy -c "$1" "$2"; }

swift package resolve
TOOLS="$(dirname "$(find .build/artifacts -type f -name generate_keys | head -1)")"
[ -x "$TOOLS/generate_keys" ] || { echo "Manca Sparkle: controlla la connessione e riprova."; exit 1; }

# La chiave pubblica dentro l'app deve essere sempre quella: cambiandola, le copie già installate non si aggiornerebbero più.
SAVED="$(plist 'Print :SUPublicEDKey' Info.plist)"
KEY="$("$TOOLS/generate_keys" --account "$ACCOUNT" -p 2>/dev/null || true)"
if ! [[ "$KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
  if [ -n "$SAVED" ]; then
    echo "Su questo Mac non trovo la chiave degli aggiornamenti: non ne creo un'altra, mi fermo."
    exit 1
  fi
  echo "Creo la chiave degli aggiornamenti…"
  "$TOOLS/generate_keys" --account "$ACCOUNT" >/dev/null
  KEY="$("$TOOLS/generate_keys" --account "$ACCOUNT" -p)"
fi
if [ -z "$SAVED" ]; then
  plist "Set :SUPublicEDKey $KEY" Info.plist
elif [ "$SAVED" != "$KEY" ]; then
  echo "La chiave di questo Mac non è quella dell'app: mi fermo."
  exit 1
fi

bash build.sh --pubblica
APP=".build/MantaNotch.app"
VERSION="$(plist 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(plist 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"

# Una versione uguale o più vecchia di quella già pubblicata non arriverebbe a nessuno.
ONLINE="$(curl -fsL --max-time 20 "$REPO/releases/latest/download/appcast.xml" 2>/dev/null \
  | sed -n 's/.*<sparkle:version>\([0-9]*\)<.*/\1/p' | head -1 || true)"
if [ -n "$ONLINE" ] && [ "$BUILD" -le "$ONLINE" ]; then
  echo "La versione $VERSION non è più nuova di quella già pubblicata: aumentala in Info.plist."
  exit 1
fi

rm -rf "$OUT"
mkdir -p "$OUT"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/MantaNotch.zip"
SIGNATURE="$("$TOOLS/sign_update" --account "$ACCOUNT" "$OUT/MantaNotch.zip")"
case "$SIGNATURE" in
  *'sparkle:edSignature="'*'length="'*) ;;
  *) echo "Firma dell'aggiornamento non riuscita."; exit 1 ;;
esac
ONLY_ARM=""
lipo -archs "$APP/Contents/MacOS/MantaNotch" | grep -q x86_64 \
  || ONLY_ARM="<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>"

cat > "$OUT/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>MantaNotch</title>
    <item>
      <title>$VERSION</title>
      <pubDate>$(LC_ALL=C date '+%a, %d %b %Y %H:%M:%S %z')</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      $ONLY_ARM
      <description xml:lang="en" sparkle:format="plain-text"><![CDATA[$(cat novita/en.txt)]]></description>
      <description xml:lang="it" sparkle:format="plain-text"><![CDATA[$(cat novita/it.txt)]]></description>
      <enclosure url="$REPO/releases/latest/download/MantaNotch.zip" type="application/octet-stream" $SIGNATURE />
    </item>
  </channel>
</rss>
XML
rm -rf "$APP"
echo "Pronta: MantaNotch $VERSION. I due file da caricare sono in \"$OUT\"."
echo "Su GitHub usa il tag v$VERSION: $REPO/releases/new?tag=v$VERSION"
open "$OUT"
