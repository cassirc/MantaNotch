<p align="center"><img src="immagini/icona.png" width="128" alt="MantaNotch"></p>
<h1 align="center">MantaNotch</h1>
<p align="center">Music, timer, tasks, calendar, files and clipboard, inside the MacBook notch.</p>
<p align="center">macOS 14 or later · Free and open source · <a href="README.it.md">Italiano</a></p>

The notch is usually just a black gap at the top of your screen. With MantaNotch, move the mouse over it and a panel opens with the things you use most. Move away and it closes.

On Macs and monitors without a notch, it draws an island instead.

## What it does

### Home

<p align="center"><img src="immagini/principale.jpg" alt="Home page"></p>

The day's events, a timer for focused sessions, your tasks and the song you're playing. Connect a Bluetooth mouse, keyboard or headphones and their battery shows too. You can reorder or remove any section.

### Files and AirDrop

<p align="center"><img src="immagini/file.jpg" alt="Files and AirDrop page"></p>

A shelf for files, folders and links, so you can pick them up from another window. The originals never move. Send them from here with AirDrop, with a QR code to scan with a phone, or with LocalSend to Windows, Linux and Android.

### Clipboard

<p align="center"><img src="immagini/appunti.jpg" alt="Clipboard page"></p>

All the text you've copied, with search. Click to copy it again, and pin what you use most. Text that other apps mark as private isn't saved, and you can choose more apps to ignore.

### Music

<p align="center"><img src="immagini/musica.jpg" alt="Music page"></p>

Artwork, controls and synced lyrics for Spotify and Music. It stays open until you click it.

### When closed

<p align="center"><img src="immagini/chiuso.jpg" width="50%" alt="Closed notch with a song"></p>

The song's artwork and bars, with pause and skip when you hover the right side. Alerts show here too: power connected, low or full battery, headphones, upcoming events, timer end and new screenshots.

### And more

- **Pin**: keeps the notch open while you switch app or desktop
- **Power button**: turns everything off for a presentation, and a click on the notch turns it back on
- **Full screen**: the notch steps aside and only shows important alerts
- **Look**: choose color, background, sizes and top bar in the settings

## Install

You need **macOS 14 or later**.

### Ready-made app

1. Download **MantaNotch.zip** from the [latest release](https://github.com/cassirc/MantaNotch/releases/latest) and open it
2. Move **MantaNotch** to the Applications folder and open it
3. The first time macOS blocks it, because it isn't registered with Apple. If you trust it, go to System Settings → Privacy & Security, scroll down and press **Open Anyway**

Later versions arrive on their own: an alert in the notch tells you when there is one.

### From source

In Terminal:

    xcode-select --install   # first time only
    git clone https://github.com/cassirc/MantaNotch.git
    cd MantaNotch
    bash build.sh

`build.sh` builds the app, puts it in Applications and opens it. On first launch a short guide explains how it works and which permissions it may ask for: none is required. You can find both again in Settings → About and guide.

If you plan to build it more than once, also run `bash firma.sh` one time: it creates a signature valid only on your Mac, so macOS doesn't ask for permissions after every build.

## Privacy

No account and no analytics. Tasks, clipboard and settings stay on your Mac, in unencrypted files.

Only these things leave your Mac, and you can avoid all of them:

- **Song lyrics**: [lrclib.net](https://lrclib.net) receives the title, artist and duration. With lyrics off, nothing is sent
- **Files you send** with AirDrop, QR code or LocalSend. While searching with LocalSend, your Mac's name is visible on the local network
- **Update checks**: once a day the app reads a file on GitHub, without sending data about you. Turn them off in About and guide

The bars can follow the real music. This is off by default, because macOS treats it as recording: it asks for permission and shows a purple dot. The app only measures loudness, and never saves or sends anything. It doesn't listen with Bluetooth headphones, because the AirPods controls would stop working.

## If something goes wrong

- **The QR code doesn't open on a phone**: phone and Mac must be on the same Wi-Fi. If Safari blocks the page, on iPhone turn off "Not Secure Connection Warning" in Settings → Apps → Safari. If the Mac firewall is on, show a QR code and run `bash strumenti/qr.sh`
- **AirPods don't pause the music**: quit other apps that listen to audio. If that's not enough, restart the Mac
- **Lyrics are wrong or out of sync**: right-click them to shift them or find others
- **The charge limit is wrong**: `bash strumenti/limite.sh` shows what macOS reports, without changing anything

## Known limits

- MacBook Pro models with a PROLED XDR display, which have Apple's Dynamic Island, are not supported yet: the code is there, but it has never been tested
- Many non-Apple Bluetooth devices don't report their battery
- The charge limit and full-screen detection use undocumented macOS features that may change with an update. The app works without them

## For developers

Written in Swift and SwiftUI. The only external library is [Sparkle](https://sparkle-project.org), for updates. Apple's command line tools are enough to build it.

- **Text**: in the code as `tr("italiano", "english")`. The app is in Italian if your Mac is, English otherwise. Permission prompts are in `Lingue/`
- **Icon**: replace `Icona.png` (1024 x 1024). `Icona-piccola.png` is for tiny sizes
- **A new section**: add a case to `HomeWidget` in `Settings.swift`, then create the view and add it in `HomeView.swift`
- **Your own version**: in `Info.plist` change `CFBundleIdentifier` and empty `SUPublicEDKey`, or updates would replace it with the original

Code comments are in Italian. The [Italian README](README.it.md) lists what each file does.

## Author and license

**MantaNotch © 2026 Cassi.** [MIT](LICENSE) license: use it, change it and share it, keeping the author's name.

Thanks to [LRCLIB](https://lrclib.net) for the lyrics, to [LocalSend](https://localsend.org) for its open protocol and to [Sparkle](https://sparkle-project.org) for updates.
