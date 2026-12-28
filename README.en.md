# Peek

[Русский](README.md)

Peek is a Liquid Glass panel for the MacBook notch. Move the pointer onto the camera and the glass flows out of it. The panel holds:

- **Music** — whatever is playing now (Yandex Music, a browser, …): artwork, play/pause, skip.
- **Headphones** — the five Bluetooth headphones you used last (AirPods, Huawei, …): connect or disconnect with one tap. Speakers and other paired devices can be added in Settings.
- **Translator** RU⇄EN — on-device, offline. How to use it:
  - hover → ⌘V or dictate → the translation appears;
  - click the translation or press ↩ to copy it;
  - the text is kept for 5 minutes after the panel closes.
- **A toggle** for the system VPN profile from System Settings → VPN, if there is one.

At rest you only see the notch; a VPN status indicator around it can be turned on in Settings. On screens without a notch, a slim "island" appears at the top center instead, and the panel opens 20% larger; the island can be turned off or moved.

It works out of the box: a fresh install starts with the author's own settings.

The interface is in Russian.

## Install the app

Requires an Apple Silicon Mac (M1 or newer) running macOS 26 Tahoe.

The quickest way is one command in Terminal. It downloads the latest release, puts Peek into Applications and starts it ([`scripts/install.sh`](scripts/install.sh), no sudo). Run it again to update:

```sh
curl -fsSL https://raw.githubusercontent.com/lexeler/peek/main/scripts/install.sh | zsh
```

Or by hand:

1. Download [Peek.zip](https://github.com/lexeler/peek/releases/latest/download/Peek.zip), unzip it, drag Peek into Applications and open it.
2. Peek is not notarized by Apple, so macOS blocks the first launch. Click Done, then go to System Settings → Privacy & Security → Open Anyway.

There is no Dock icon: move the pointer onto the notch. macOS then asks for:

- **Bluetooth** — allow it, it is needed for the headphones. Reopen the panel afterwards.
- **Login items** — only a notification. Peek turns on start-at-login by itself; you can turn it off in Settings.
- **Translation languages** — the first translation offers to download them, once.

Nothing else is requested: no screen recording, no accessibility, no files.

## Controls

| Action | How |
|---|---|
| Open | hover over the notch (or click it) |
| Close | move the pointer away, press Esc or click outside |
| Settings | ⚙︎ in the panel, right-click the notch, or ⌘, |
| Quit | right-click the notch → Quit |

## Build from source

Only the Command Line Tools for macOS 26 are needed (`xcode-select --install`), no Xcode.

```sh
git clone https://github.com/lexeler/peek.git && cd peek
scripts/build.sh --install   # build, copy to /Applications, enable start-at-login
scripts/build.sh             # build only, into .build-app/Peek.app
scripts/build.sh --zip       # also pack dist/Peek.zip, the release asset
```

`--install` registers a launchd agent: Peek starts at login and restarts by itself if it crashes. Quitting from the menu is respected, and launchd does not start it again.

To remove everything:

```sh
/Applications/Peek.app/Contents/MacOS/Peek --uninstall-agent && rm -rf /Applications/Peek.app
defaults delete com.lexeler.Peek   # optional: also erase the settings
```

## How it works, and why it costs almost nothing

- **Zero work at rest.** No timers, no polling, no animations. VPN, Bluetooth and pointer changes arrive as system events. A Bluetooth connection only updates that device's "last used" time, which orders the list.
- **Always ready.** The panel is built once at launch, in plain AppKit and Core Animation, and then only shown and hidden. Opening it takes about 30 ms of CPU time, and Peek stays at about 20 MB whether the panel is open or not.
- **Smooth even when the Mac is busy.** Peek only tells the window server where the panel should go; the window server draws every frame by itself. Nothing Peek does meanwhile can make the animation stutter.
- **Glass only while the panel is open.** When it closes, the glass and the cards are taken off the screen, so nothing is composited.
- **Settings are a separate process.** The window is written in SwiftUI and needs about 90 MB, all of which is returned when it closes.
- **Now Playing is read only while the panel is open.** Since macOS 15.4, only Apple processes may read Now Playing. So Peek runs [`mediaremote-adapter`](Vendor/mediaremote-adapter) (BSD-3) through the system `/usr/bin/perl`, and only while the panel is open. A watchdog process guarantees the adapter never outlives Peek.
- **Translation on the Mac.** Apple Translation runs in a separate helper process. It exits 90 seconds after the panel closes, and the text is forgotten after 5 minutes.
- **No logs.** Peek writes nothing to disk except its settings (`defaults read com.lexeler.Peek`).
- **Local signing.** Builds are signed with a self-signed certificate in `.signing/`. It is created on the first build and never committed. This keeps the Bluetooth permission across rebuilds.

## Layout

```
Sources/Peek/
  App/       entry point, start-at-login (launchd), settings and their process
  Window/    the window over the notch, screen geometry, hover and focus
  Services/  VPN, Bluetooth, Now Playing, translator
  UI/        AppKit: island, panel, cards, indicators; SwiftUI: the Settings window
Vendor/      mediaremote-adapter (BSD-3)
scripts/     build.sh
```
