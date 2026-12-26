<p align="center"><img src="immagini/icona.png" width="128" alt="MantaNotch"></p>
<h1 align="center">MantaNotch</h1>
<p align="center">Musica, timer, attività, calendario, file e appunti, dentro il notch del MacBook.</p>
<p align="center">macOS 14 o successivo · Gratuita e a codice aperto · <a href="README.md">English</a></p>

Il notch di solito è solo un buco nero in cima allo schermo. Con MantaNotch ci passi sopra il mouse e si apre un pannello con quello che ti serve più spesso. Quando ti sposti, si richiude.

Sui Mac e sui monitor senza notch disegna un'isola al suo posto.

## Cosa fa

### Pagina principale

<p align="center"><img src="immagini/principale.jpg" alt="Pagina principale"></p>

Gli eventi del giorno, un timer per studiare a sessioni, le cose da fare e la canzone in ascolto. Se colleghi mouse, tastiera o cuffie Bluetooth, compare anche la loro batteria. Le sezioni si riordinano o si tolgono.

### File e AirDrop

<p align="center"><img src="immagini/file.jpg" alt="Pagina File e AirDrop"></p>

Un ripiano dove appoggiare file, cartelle e link, per riprenderli da un'altra finestra. Gli originali non si spostano. Da qui li invii con AirDrop, con un codice QR da inquadrare col telefono, o con LocalSend a Windows, Linux e Android.

### Appunti

<p align="center"><img src="immagini/appunti.jpg" alt="Pagina Appunti"></p>

Tutti i testi che hai copiato, con la ricerca. Un clic li copia di nuovo e i più usati si possono fissare. Quelli che le altre app segnano come riservati non vengono salvati, e puoi scegliere altre app da ignorare.

### Musica

<p align="center"><img src="immagini/musica.jpg" alt="Pagina Musica"></p>

Copertina, comandi e testo a tempo delle canzoni di Spotify e Musica. Resta aperta finché non fai clic.

### Da chiuso

<p align="center"><img src="immagini/chiuso.jpg" width="50%" alt="Notch chiuso con una canzone"></p>

Copertina e barre della canzone, con pausa e salto passando il mouse a destra. Qui compaiono anche gli avvisi: corrente collegata, batteria scarica o carica, cuffie, eventi in arrivo, fine del timer e screenshot appena fatti.

### E poi

- **Puntina**: tiene aperto il notch mentre cambi app o scrivania
- **Tasto di accensione**: spegne tutto per una presentazione, e un clic sul notch riaccende
- **Schermo intero**: il notch si fa da parte e mostra solo gli avvisi importanti
- **Aspetto**: colore, sfondo, misure e barra in alto si scelgono nelle impostazioni

## Installazione

Serve **macOS 14 o successivo**.

### App pronta

1. Scarica **MantaNotch.zip** dall'[ultima versione](https://github.com/cassirc/MantaNotch/releases/latest) e aprilo
2. Sposta **MantaNotch** nella cartella Applicazioni e aprila
3. La prima volta macOS la blocca, perché non è registrata presso Apple. Se ti fidi, vai in Impostazioni di Sistema → Privacy e sicurezza, scorri in fondo e premi **Apri comunque**

Le versioni successive arrivano da sole: un avviso nel notch dice quando ce n'è una.

### Dal codice

Nel Terminale:

    xcode-select --install   # solo la prima volta
    git clone https://github.com/cassirc/MantaNotch.git
    cd MantaNotch
    bash build.sh

`build.sh` compila l'app, la mette in Applicazioni e la apre. Al primo avvio una breve guida spiega come si usa e quali permessi può chiedere: nessuno è obbligatorio. Guida e permessi si ritrovano in Impostazioni → Informazioni e guida.

Se vuoi ricompilarla più volte, esegui una volta sola anche `bash firma.sh`: crea una firma valida solo sul tuo Mac, così macOS non richiede ogni volta i permessi.

## Privacy

Non serve un account e non ci sono statistiche. Attività, appunti e impostazioni restano sul tuo Mac, in file non cifrati.

Dal Mac escono solo queste cose, e si possono evitare tutte:

- **I testi delle canzoni**: [lrclib.net](https://lrclib.net) riceve titolo, artista e durata. Con i testi spenti non parte niente
- **I file che invii tu** con AirDrop, codice QR o LocalSend. Durante la ricerca con LocalSend il nome del Mac è visibile sulla rete locale
- **La ricerca di aggiornamenti**: una volta al giorno l'app legge un file su GitHub, senza inviare dati su di te. Si spegne in Informazioni e guida

Le barre possono seguire la musica vera. È un'opzione spenta di base, perché macOS la considera una registrazione: chiede il permesso e mostra un pallino viola. L'app misura solo il volume, non salva e non invia niente. Con le cuffie Bluetooth non ascolta, altrimenti i comandi degli AirPods smetterebbero di funzionare.

## Se qualcosa non va

- **Il codice QR non si apre dal telefono**: telefono e Mac devono stare sulla stessa Wi-Fi. Se Safari blocca la pagina, su iPhone spegni "Avviso connessione non sicura" in Impostazioni → App → Safari. Se è attivo il firewall del Mac, mostra un codice QR ed esegui `bash strumenti/qr.sh`
- **Gli AirPods non mettono in pausa**: chiudi le altre app che ascoltano l'audio. Se non basta, riavvia il Mac
- **Il testo è sbagliato o fuori tempo**: fai clic destro sul testo per spostarlo o cercarne un altro
- **Il limite di carica non è quello giusto**: `bash strumenti/limite.sh` mostra cosa risponde macOS, senza cambiare niente

## Limiti noti

- I MacBook Pro con schermo PROLED XDR, che hanno la Dynamic Island di Apple, per ora non sono supportati: il codice c'è, ma non è mai stato provato
- Molti dispositivi Bluetooth non Apple non comunicano la batteria
- Il limite di carica e lo schermo intero si leggono con funzioni di macOS non documentate, che potrebbero cambiare con un aggiornamento. L'app funziona anche senza

## Per chi vuole modificarla

È scritta in Swift e SwiftUI. L'unica libreria esterna è [Sparkle](https://sparkle-project.org), per gli aggiornamenti. Si compila con i soli strumenti da riga di comando di Apple.

- **Testi**: sono nel codice come `tr("italiano", "english")`. L'app è in italiano se lo è il Mac, altrimenti in inglese. Le richieste di permesso sono in `Lingue/`
- **Icona**: sostituisci `Icona.png` (1024 x 1024). `Icona-piccola.png` serve per le misure minuscole
- **Una sezione nuova**: aggiungi un caso a `HomeWidget` in `Settings.swift`, poi crea la vista e collegala in `HomeView.swift`
- **Una tua versione**: in `Info.plist` cambia `CFBundleIdentifier` e svuota `SUPublicEDKey`, altrimenti gli aggiornamenti la sostituirebbero con quella originale

<details>
<summary>Cosa c'è in ogni file</summary>

| File | Contenuto |
|---|---|
| `App.swift` | avvio e menu |
| `NotchController.swift` | posizione, apertura e chiusura |
| `NotchView.swift` | forma, animazione, schede |
| `HomeView.swift` | pagina principale: calendario, timer, attività, musica |
| `ModuleViews.swift` | pagine File e AirDrop e Appunti |
| `CalendarModel.swift` | lettura di Calendario |
| `Storage.swift` | salvataggio su disco |
| `Models.swift` | stato generale dell'app |
| `MusicModel.swift`, `TimerModel.swift`, `BatteryModel.swift`, `ShelfModel.swift`, `ClipboardModel.swift`, `NotesModel.swift` | dati di ogni sezione |
| `Style.swift` | tasti, linee e barre comuni |
| `Settings.swift` | valori delle impostazioni |
| `SettingsView.swift` | finestra delle impostazioni |
| `About.swift` | informazioni, guida e permessi |
| `NotchPreview.swift` | anteprima del notch nelle impostazioni |
| `BatteryView.swift` | dettagli della batteria |
| `ArtworkPalette.swift`, `ArtworkGlow.swift` | colori presi dalla copertina |
| `MusicPage.swift`, `Lyrics.swift` | pagina della musica e testi |
| `Nearby.swift`, `NearbyNetwork.swift` | invio con LocalSend |
| `Share.swift`, `ShareServer.swift` | link e codice QR |
| `ChargeEffect.swift` | animazione quando si collega la corrente |
| `Screenshots.swift`, `Headphones.swift`, `Devices.swift`, `FocusStats.swift` | screenshot, cuffie, dispositivi Bluetooth, statistiche del timer |
| `WelcomeView.swift` | guida al primo avvio |
| `EffectDemo.swift` | prove di avvisi e luci nelle impostazioni |
| `Spaces.swift` | scrivanie e schermo intero |
| `SoundMeter.swift` | barre che seguono la musica |
| `ChargeLimit.swift` | limite di carica scelto in macOS |
| `Language.swift` | scelta della lingua |
| `Notifier.swift` | notifiche del timer |
| `Updates.swift` | aggiornamenti automatici |

</details>

## Autore e licenza

**MantaNotch © 2026 Cassi.** Licenza [MIT](LICENSE): puoi usarla, modificarla e condividerla, lasciando il nome dell'autore.

Grazie a [LRCLIB](https://lrclib.net) per i testi, a [LocalSend](https://localsend.org) per il suo sistema aperto e a [Sparkle](https://sparkle-project.org) per gli aggiornamenti.
