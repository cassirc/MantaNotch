#!/bin/bash
# Controlla perché il codice QR non si apre dal telefono e permette a MantaNotch di ricevere connessioni.
# Uso: mostra un codice QR nel notch, poi  bash strumenti/qr.sh
cd "$(dirname "$0")/.."
FW=/usr/libexec/ApplicationFirewall/socketfilterfw
APP=/Applications/MantaNotch.app
[ -d "$APP" ] || APP="$HOME/Applications/MantaNotch.app"

controlla() {
  "$FW" --getglobalstate
  "$FW" --getblockall
  "$FW" --getstealthmode
  "$FW" --listapps | grep -i -A1 mantanotch || echo "MantaNotch non è nell'elenco del firewall."
}

{
  echo "== Firewall, prima"
  controlla
  echo "== Rete in uso"
  route -n get default 2>/dev/null | grep -E 'interface|gateway'
  ifconfig | grep -E '^[a-z0-9]+:|inet ' | grep -B1 'inet ' | grep -v '^--'
  echo "== MantaNotch in ascolto (vuoto se nel notch non c'è un codice QR)"
  lsof -nP -a -c MantaNotch -iTCP -sTCP:LISTEN
} 2>&1 | tee qr.log

echo
echo "Ora permetto a MantaNotch di ricevere connessioni. Serve la password del Mac (non si vede mentre la scrivi)."
if sudo "$FW" --add "$APP" >/dev/null && sudo "$FW" --unblockapp "$APP" >/dev/null; then
  { echo "== Firewall, dopo"; controlla; } 2>&1 | tee -a qr.log
  echo "Fatto. Inquadra di nuovo il codice dal telefono, sulla stessa Wi-Fi."
else
  echo "Permesso non cambiato." | tee -a qr.log
fi
