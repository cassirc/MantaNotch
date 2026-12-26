#!/bin/bash
# Crea una firma fissa per MantaNotch, valida solo su questo Mac. Basta una volta: bash firma.sh
# Con la stessa firma a ogni compilazione, macOS riconosce l'app e ricorda i permessi.
# Per toglierla: app Accesso Portachiavi, cerca "MantaNotch Firma" ed elimina.
set -euo pipefail
NAME="MantaNotch Firma"

if security find-certificate -c "$NAME" >/dev/null 2>&1; then
  echo "La firma c'è già: non serve fare altro."
  exit 0
fi

DIR="$(mktemp -d)"
trap 'rm -rf "$DIR"' EXIT
chmod 700 "$DIR"
cat > "$DIR/conf" <<CONF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONF
PASS="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
  -config "$DIR/conf" -keyout "$DIR/key.pem" -out "$DIR/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$DIR/key.pem" -in "$DIR/cert.pem" \
  -out "$DIR/id.p12" -passout "pass:$PASS"
# Il permesso di usare la chiave va solo a codesign, il programma Apple che firma le app.
security import "$DIR/id.p12" -P "$PASS" -T /usr/bin/codesign >/dev/null

echo "Provo la firma. Se macOS chiede la password del Mac, scrivila e premi \"Consenti sempre\"."
cp /bin/echo "$DIR/prova"
if codesign --force --sign "$NAME" "$DIR/prova"; then
  echo "Fatto: la firma funziona. Ora esegui  bash build.sh"
else
  echo "La firma è stata creata, ma macOS non la accetta. build.sh continuerà a usare quella provvisoria."
  exit 1
fi
