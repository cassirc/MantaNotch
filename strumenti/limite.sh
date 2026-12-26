#!/bin/bash
# Mostra come macOS dichiara il limite di carica. Legge e basta, non cambia niente. Uso: bash strumenti/limite.sh
cd "$(dirname "$0")/.."
{
  echo "== macOS"; sw_vers
  echo "== Alimentazione"; pmset -g batt | sed 's/(id=[0-9]*)//'
  echo "== pmset"; pmset -g battlimit
  echo "== PowerUI"
  osascript -l JavaScript <<'JS'
ObjC.import('Foundation');
const out = [];
$.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/PowerUI.framework').load;
const type = $.NSClassFromString('PowerUISmartChargeClient');
for (const name of ['initWithClientName:', 'getMCLLimitWithError:', 'getMCLLimit', 'isMCLCurrentlyEnabled:',
                    'isMCLCurrentlyEnabledWithError:', 'isMCLCurrentlyEnabled', 'isMCLSupported']) {
  try {
    if (!type.instancesRespondToSelector(name)) { out.push(name + '  manca'); continue; }
    const s = type.instanceMethodSignatureForSelector(name), a = [];
    for (let i = 2; i < s.numberOfArguments; i++) a.push(s.getArgumentTypeAtIndex(i));
    out.push(name + '  ' + s.methodReturnType + ' (' + a.join(', ') + ')');
  } catch (e) { out.push(name + '  ' + e); }
}
try {
  const c = type.alloc.initWithClientName('MantaNotch');
  for (const f of [['limite', () => c.getMCLLimitWithError(null)], ['attivo', () => c.isMCLCurrentlyEnabled(null)]]) {
    try { out.push(f[0] + ' = ' + ObjC.deepUnwrap(f[1]())); } catch (e) { out.push(f[0] + ': ' + e); }
  }
} catch (e) { out.push('client: ' + e); }
out.join('\n');
JS
  echo "== MantaNotch"; defaults read "$(defaults read "$PWD/Info.plist" CFBundleIdentifier)" chargeLimit
} 2>&1 | tee limite.log
