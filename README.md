<p align="center"><img src="assets/brand/vesper_movies_mark.png" width="104" alt="Vesper Movies"></p>

<h1 align="center">Vesper Movies</h1>

<p align="center">
  Everything you watch, in one app.<br>
  Movies, shows, anime, live TV, music, manga and audiobooks.
</p>

<p align="center"><sub>A fork of <a href="https://gitlab.com/ayman707-ux/vysetv">VyseTV</a>.</sub></p>

<p align="center">
  <a href="https://github.com/AroseEditor/Vesper-Movies/releases/latest">Downloads</a> ·
  <a href="https://github.com/AroseEditor/Vesper-Movies/issues">Issues</a>
</p>

<p align="center">
  <a href="https://github.com/AroseEditor/Vesper-Movies/releases/latest"><img alt="Latest version" src="https://img.shields.io/github/v/release/AroseEditor/Vesper-Movies?label=version&color=ffa53a"></a>
  <a href="LICENSE"><img alt="Licence: GPL-3.0" src="https://img.shields.io/badge/licence-GPL--3.0-ffa53a"></a>
</p>

<p align="center"><img src="branding/screenshots/home.webp" alt="Vesper Movies' home screen" width="100%"></p>

This is the source code of Vesper Movies, a free app for Windows, Android, macOS, Linux and iOS. If you only want to use it, you don't need anything from this page: get the app from the [releases page](https://github.com/AroseEditor/Vesper-Movies/releases/latest). The rest of this file is for people who want to know what is inside, build it themselves, or change it.

## Contents

- [Download](#download)
- [What it does](#what-it-does)
  - [Home, search and discovery](#home-search-and-discovery)
  - [The player](#the-player)
  - [Where things play from](#where-things-play-from)
  - [Anime](#anime)
  - [Live TV](#live-tv)
  - [Music](#music)
  - [Manga and audiobooks](#manga-and-audiobooks)
  - [Downloads](#downloads)
  - [Your own servers](#your-own-servers)
  - [Tracking](#tracking)
  - [Updates](#updates)
  - [Using a remote or a controller](#using-a-remote-or-a-controller)
- [Platforms](#platforms)
  - [LG, Samsung and Apple TV — test builds, not shipped](#lg-samsung-and-apple-tv--test-builds-not-shipped)
- [What stays on your device](#what-stays-on-your-device)
- [Building from source](#building-from-source)
- [If you fork it](#if-you-fork-it)
- [Writing a scraper plugin](#writing-a-scraper-plugin)
- [How the code is laid out](#how-the-code-is-laid-out)
- [Making a release](#making-a-release)
- [Finding problems](#finding-problems)
- [Help, bugs and ideas](#help-bugs-and-ideas)
- [Credits](#credits)
- [Disclaimer](#disclaimer)
- [Licence](#licence)

## Download

The builds live in their own project so that this one can stay source only. These links always point at the newest version.

| Platform | File | Notes |
| --- | --- | --- |
| **Windows** 10 and 11 | [Installer](https://github.com/AroseEditor/Vesper-Movies/releases/latest/download/Vesper_Movies_Setup.exe) | Recommended. Installs for your user, no administrator prompt. |
| | [Portable zip](https://github.com/AroseEditor/Vesper-Movies/releases/latest/download/Vesper_Movies_Windows.zip) | Unzip anywhere and run `vyse_tv.exe`. |
| **Android** phones and tablets | [APK](https://github.com/AroseEditor/Vesper-Movies/releases/latest/download/Vesper_Movies_Android-arm64.apk) | The one for almost every device. |
| | [APK, older 32-bit devices](https://github.com/AroseEditor/Vesper-Movies/releases/latest/download/Vesper_Movies_Android-armv7.apk) | Only if the first one won't install. |
| | [APK, x86-64](https://github.com/AroseEditor/Vesper-Movies/releases/latest/download/Vesper_Movies_Android-x86_64.apk) | Emulators and a few tablets. |
| **macOS** 14 or later | [Disk image](https://github.com/AroseEditor/Vesper-Movies/releases/latest/download/Vesper_Movies_macos.dmg) | One file for Intel and Apple silicon. |
| **Linux** | [AppImage, x86-64](https://github.com/AroseEditor/Vesper-Movies/releases/latest/download/Vesper_Movies_x86_64.AppImage) | Most PCs. |
| | [AppImage, ARM64](https://github.com/AroseEditor/Vesper-Movies/releases/latest/download/Vesper_Movies_aarch64.AppImage) | ARM boards and laptops. |
| **iOS** 15.5 or later | [IPA](https://github.com/AroseEditor/Vesper-Movies/releases/latest/download/Vesper_Movies_unsigned.ipa) | Unsigned, for sideloading. |

Every version, with checksums, is on the [releases page](https://github.com/AroseEditor/Vesper-Movies/releases).

The first time you open it:

- **Windows.** A "Windows protected your PC" box may come up: choose **More info**, then **Run anyway**. It appears because the installer isn't signed with a paid certificate.
- **Android.** Your browser or file manager asks once for permission to install apps. Allow it and continue.
- **macOS.** Open the disk image and drag Vesper Movies to Applications. If macOS says it can't check the app, right-click Vesper Movies, choose **Open**, then **Open** again.
- **Linux.** Make the file executable, then run it: `chmod +x Vesper_Movies_*.AppImage && ./Vesper_Movies_*.AppImage`. If nothing happens, install FUSE (`libfuse2`) or start it with `--appimage-extract-and-run`.
- **iOS.** The file is unsigned, so it needs a sideloading tool such as AltStore, SideStore or Sideloadly.

## What it does

### Home, search and discovery

The catalogue comes from TMDB. Home opens with a spotlight, then what's popular and what you're in the middle of. Discover is a wall of posters with filters. Every film and show has a details page with its cast, seasons and episodes, and every person has a page with what they've been in.

- **Search** finds movies, shows and people. You can also paste a stream link or a magnet into it and it plays.
- **My List** keeps what you want to watch. **History** keeps what you did watch and where you stopped.
- **Continue watching** picks a film or episode up at the second you left it.
- Everything is saved on the device itself. Devices on the same network can keep your list, progress and settings in step with each other, with no account and no server.

<p align="center"><img src="" alt="The Discover page: a wall of posters with filters" width="100%"></p>

### The player

<p align="center"><img src="" alt="The player, with chapter marks on the seek bar and format badges above it" width="100%"></p>

The player is built on mpv. It is the part of the app the most work went into, and it is meant for the files other players stutter on.

- **Real HDR.** 4K HDR is shown as HDR on an HDR screen and mapped to SDR on one that isn't.
- **Lossless surround, up to 7.1.** TrueHD, DTS-HD and Atmos are passed straight through to a receiver or soundbar.
- **Hardware decoding.** 4K and 10-bit HEVC are decoded by the graphics card, not the processor.
- **Upscaling.** Anime4K, ArtCNN and NVScaler shaders sharpen lower-resolution video while it plays.
- **Refresh-rate matching.** The screen switches to the film's frame rate so motion stays even.
- **Subtitles.** Full ASS rendering with libass, a style menu (the same one in Settings and in the player), a sync panel for subtitles that run early or late, and the old Windows code pages that many SRT files still use. Subtitle addons plug in next to the built-in lookup.
- **Skipping.** Skip buttons for intros, recaps, previews and credits, wherever TheIntroDB has the timings.
- **The rest.** Chapters on the seek bar, every audio language in the file, an episode list inside the player, picture-in-picture, and a mini player that keeps the video going while you browse.

The video is a native mpv surface that sits behind the Flutter interface, not a texture copied into it. That is why HDR and passthrough survive, and it is also why Windows needs a patched Flutter engine (see [Building from source](#building-from-source)).

### Where things play from

- **Built-in sources.** The app works the moment it is installed. In Settings you choose the order sources are asked in and switch off the ones you don't want.
- **Stremio addons.** Paste an addon's link and its streams show up next to everything else. Stream addons and subtitle addons are used; catalogue and metadata addons are left alone, because the catalogue is already there.
- **Scraper plugins.** JavaScript plugins from a repository you choose. Paste its link (a `repo.json`) where Stremio addons go, and its plugins' streams show with your other addons. They run in a sandbox and can't reach your own network, but they are code from someone else, so only add repositories you trust. How to write one: see [`lib/data/sources/plugins/js_plugins.dart`](lib/data/sources/plugins/js_plugins.dart).
- **P2P streaming.** Torrents play while they download. The engine (TorrServer) is inside the app and runs next to it. It fetches pieces in the order the player reads them, and when a torrent holds many files it picks the right one by name or asks you. The app asks before the first torrent plays, because P2P shows your address to the other peers.
- **Debrid.** Real-Debrid, AllDebrid, Premiumize, Debrid-Link and TorBox, for instant links instead of P2P.
- **Links and magnets.** Anything you paste into search: a direct video link, an HLS playlist or a magnet.
- **A local relay.** Some streams only play with particular headers or from a particular place. A small relay on `127.0.0.1` sits between those and the player.
- **Networks that block things.** When the local DNS answers with a dead address for a host the app needs, it looks the host up over DNS-over-HTTPS and connects anyway.

### Anime

Anime has its own section, browsed from AniList with its filters (season, format, genre and so on), with its own details pages and its own sources. If you connect AniList, your list there is kept up to date as you watch.

### Live TV

<p align="center"><img src="branding/screenshots/live.webp" alt="The Live TV page: today's matches with live scores" width="100%"></p>

- **Portals and playlists.** Add your IPTV portals and M3U playlists once. The app sorts the channels and shows what is on now and next.
- **Matches.** The day's fixtures and scores, with the channels showing them. Fixtures come from ESPN's public scoreboard. To find which exact feed has a game, the app reads each candidate channel's guide around kick-off.
- **Favourites** are kept per portal, so the same channel on two portals is two favourites.
- **A portal browser** for going through one portal's categories, with a player pane beside the list.

### Music

Music is browsed from YouTube Music: search, home, artists, albums, playlists, charts, moods and radio. Your liked songs and playlists are kept on the device, lyrics show while a song plays, and the player keeps going while you use the rest of the app. One thing plays at a time: starting a film pauses the music, and the other way round.

### Manga and audiobooks

- **Manga.** A library and a reader that remembers your page and your reading mode.
- **Audiobooks.** Search, listen, and pick up where you stopped.

### Downloads

From the player you can save what is playing and watch it later without a connection. Direct files resume after a pause, HLS streams are saved with their audio and subtitle tracks, and torrents are read in full. Downloads are not offered for titles from your own servers.

### Your own servers

Plex, Jellyfin and Emby get their own section, side by side. Sign in to a server and its libraries are browsable and playable in the same player. You choose who marks things watched: the server by itself, or Vesper Movies by asking.

### Tracking

AniList, Simkl and Trakt can be connected in Settings.

- What you watch is scrobbled while you watch it.
- On AniList, manga counts too: a chapter read to its last page moves your manga list there, when the manga's name is one AniList has (a near miss is not counted, so nothing lands on the wrong series).
- My List goes to the service as its watchlist or "plan to watch".
- An import shows what it would bring in before anything changes.
- Updates that can't be sent (no connection, or the service asked the app to slow down) wait in an outbox and go later. The outbox holds the state you want, not a log of calls, so a later episode replaces an earlier one.

### Updates

The app checks for a new version when it starts and offers it once per start.

- **Windows, installed copy:** downloads the next installer, checks it, runs it silently and starts again.
- **Windows, portable copy:** downloads the zip, checks it, swaps the files after the app closes and starts again.
- **Android:** downloads the right APK for the device, checks it and hands it to Android's installer.
- **Linux:** downloads the new AppImage, checks it and swaps it in.
- **macOS:** opens the new disk image.
- **iOS:** opens the download link.

The list of versions is signed. A copy of the app only believes a list that carries a valid signature from the release key, and it checks every download against the SHA-256 the list gives. More under [Making a release](#making-a-release).

### Using a remote or a controller

The whole app works with the arrow keys, Enter and Escape, so a keyboard, a remote that sends arrow keys or a game controller can do everything a mouse does. Press an arrow and a ring shows where you are. Move the mouse or touch the screen and the ring goes away.

- **Arrows** move the ring. **Enter** (A on a controller) presses what it is on. Holding Enter does what a long press or a right click does, such as removing a card from Continue watching.
- **Escape** (Back on a remote, B on a controller) goes back one step at a time: it closes what is open, leaves the page, then goes to the navbar and to Home. Holding it down is still one step.
- **Tabs** change when you press Enter on them, not as the ring passes over them. Coming back up from what a tab shows lands on that tab.
- **In the player**, Left and Right seek while the controls are hidden, and Up, Down or Enter bring the controls up with the ring on Play. If Skip intro or the next episode card is showing, Enter takes it instead. With the ring on the controls the arrows move between them, and Escape hides them again. A remote's media keys work too.
- **In a text box** the arrows move the caret and leave the box at the ends of the text. Escape leaves the box; in a search box it clears the text first.

## Platforms

| Platform | Minimum | What you get |
| --- | --- | --- |
| Windows | 10, x64 | Installer and portable zip |
| Android | 7.1 (API 25) | APKs for arm64, armv7 and x86-64 |
| macOS | 14 | One disk image for Intel and Apple silicon |
| Linux | A recent desktop distribution | AppImages for x86-64 and ARM64 |
| iOS | 15.5 | Unsigned IPA |

Windows and Android are the two I build on my own PC and use every day, so they are the most tested. The macOS, iOS and Linux builds compile, package and are published with every release, but they have had far less use so far. If one of them misbehaves for you, tell me on Discord or open an issue. That is how they get better.

Two things worth knowing about Linux: on Wayland the video is its own surface under the interface, and on X11 (or when a compositor refuses that surface) the app falls back to drawing the video into a texture.

### LG, Samsung and Apple TV — test builds, not shipped

These three are not in the table above: each is a real, buildable app, built in CI from an explicit `[webos]`/`[tizen]`/`[tvos]` commit tag rather than every push, and each is still being proven on real hardware. None of them can update itself; a QR code on the TV points a phone at the release.

- **Samsung TVs (Tizen).** A C# app that starts Flutter; everything is the same Dart as every other platform. Video plays through the TV's own player via Samsung's `video_player_avplay` plugin, patched (`tool/tizen/avplay/`) because some Tizen 6 sets never call back when the player is ready or when it fails to prepare — the app now polls the player's state and times out instead of hanging forever. Three packages, one per Tizen release line: `Vesper_Movies_<version>-tizen6.0.tpk` (2021 sets), `-tizen6.5.tpk` (2022–2025), `-tizen10.0.tpk` (2026); nothing before Tizen 6.0 is covered. Build on Linux with `bash tool/tizen/setup.sh --accept-tizen-sdk-license && bash tool/tizen/build.sh`, install with `sdb connect <tv>` then `tizen install -n <file> -t <device>` (many TVs need the package re-signed with a certificate made for that TV's DUID first — the Tizen tools' Certificate Manager does this). A standalone `native/tvconv` (FFmpeg-based HLS converter, also used by webOS) steps in when the TV's own player can't handle a file directly: no DTS/TrueHD on these sets, a 32+ track Matroska file can run a Tizen 6.0 set out of memory, and Dolby Vision's extra layers mean nothing to them, so such a file is read with FFmpeg and re-served as HLS instead — picture copied untouched, audio re-encoded to Dolby Digital only when needed, subtitles drawn by the app rather than the TV. Proven so far: builds and installs cleanly on CI and on one real 2025 Tizen 8 set, with several real bugs already found and fixed there (subtitle drift after fast-forward, a GStreamer relay crash, a browser-link dialog that shouldn't have appeared) — not yet re-tried on real hardware. Scraper plugins and torrents are built in but unreported on a real TV.
- **LG TVs (webOS).** Not a supported platform — one tester reached a working webOS 26 set; two testers on older sets could not start it at all. mpv isn't used here at all: the TV's own NDL media library plays the video directly under the app, through a thin native shim with no shaders, no PiP, no audio passthrough control. Two `.ipk` packages come from one build, the current one (webOS 26+) and an `older-webos` one with its own bundled C runtime for pre-2020/32-bit ARM sets lacking modern glibc.
- **Apple TV.** The iPhone app's own code on a Flutter engine built for tvOS, first built 26 November 2026 and never yet run on a real Apple TV. No App Store build exists: the unsigned `.ipa` is signed as it's installed, with Sideloadly or atvloadly, the same way as other sideloaded Apple TV apps — a free Apple ID's signature lasts 7 days, a paid developer account's a year. Three things Flutter's own tool doesn't do for tvOS are done by hand: fetching a tvOS-specific Flutter engine build, compiling the Dart with that engine's own toolchain, and hand-registering the handful of plugins tvOS needs (the player, settings, torrents, voice calls) since Flutter's plugin registration doesn't reach tvOS at all. No Downloads (an Apple TV has no storage of its own the system won't reclaim) and no notifications beyond the in-app pop-up.

## What stays on your device

There is no account and no cloud sync. Everything lives on the device, in the system keychain where that applies:

- **Debrid keys** are kept in the system keychain.
- **Tracker sign-ins** (AniList, Simkl, Trakt) stay on the device that signed in.
- **Server sign-ins** (Plex, Jellyfin, Emby) stay in the keychain.
- **What you play from your own servers** stays out of history and out of the trackers.
- **Links, files and magnets you paste** are treated the same way: they don't reach history or the trackers.

Devices on the same network can keep each other in step (list, progress, settings) over a direct LAN connection, with no account and no server involved at all.

**The usage count.** So its author knows how many devices use it, an official build tells its server it is open: when it starts, and every quarter of an hour while it is in front. It sends three things: a random number made on the device for this alone, the kind of device ("windows", "android-tv"...) and the app's version. No account, no name, nothing you watch, read or search. The server keeps a hash of the number with the first and the last day it was seen, and does not keep the address it came from. **Settings > About > Count this device** turns it off. A build of your own, with no server set, sends nothing (`lib/data/usage/usage_count.dart`).

## Building from source

### What you need

- **Flutter 3.47.1, exactly.** Not newer, not older. Windows needs a patched engine that only matches this version, and the rest of the build is pinned to the same one.
- **Git** and **Python 3** (for the helper scripts).
- Then, per platform:
  - **Windows:** Visual Studio 2022 with the "Desktop development with C++" workload. Inno Setup 6.3 or newer if you want the installer.
  - **Android:** Android Studio or the command-line SDK, and Java 21.
  - **Linux:** clang, CMake, ninja and the libraries listed below.
  - **macOS and iOS:** a Mac with Xcode 26. The Swift code uses APIs from that SDK.

### Get the code

```bash
git clone https://github.com/AroseEditor/Vesper-Movies.git
```

```bash
cd Vesper-Movies
```

```bash
flutter pub get
```

Then give the build its own copy of the server settings file (this step is required, even if you leave the file as it comes):

```bash
cp lib/data/server_config.example.dart lib/data/server_config.dart
```

With the example's values the app checks for updates against this project's own GitHub releases. Everything else works, with no account and no server of any kind involved.

The repository carries the torrent engine's binaries for every platform under `packages/torrserver_flutter/binaries`, so the clone is close to 300 MB.

### Keys

Nothing has to be set up for a first build.

- **TMDB.** A key is built in. Anyone can use their own instead in Settings > Addons > TMDB key (a v3 API key or a v4 API Read Access Token from themoviedb.org); it stays in that device's keychain, and Vesper Movies' key takes over if TMDB stops accepting it. To change the built-in one: `--dart-define=TMDB_API_KEY=yourkey` on any `flutter build` or `flutter run` line. The automated release workflow reads this from the `TMDB_API_KEY` repository secret, when one is set.
- **Trackers.** The client ids are in `lib/data/trackers/tracker_keys.dart`, with a note above each on how to register your own. They are client ids only. None of the sign-ins needs a secret, and none belongs in that file.

### Windows

The player puts the mpv video underneath the Flutter interface in one window. Stock Flutter can't do that, so the build uses the patched engine from [flutter-plezy](https://github.com/edde746/flutter-plezy). A script downloads it, checks its hash and puts it in your Flutter SDK's cache:

```powershell
flutter precache --windows
```

```powershell
./windows/tool/install-patched-engine.ps1
```

```powershell
flutter build windows --release
```

The result is in `build/windows/x64/runner/Release`.

Things that will bite you:

- `flutter upgrade` and `flutter precache --force` quietly put the stock engine back. The app then builds and runs, but the video is invisible. Run the script again.
- With a stock `flutter_windows.dll` the CMake step fails outright.
- libmpv is downloaded during the build, pinned by `mpv-build.lock.json`.

### Android

```bash
flutter build apk --release --split-per-abi
```

Three APKs come out under `build/app/outputs/flutter-apk`: arm64-v8a, armeabi-v7a and x86_64.

Release builds are signed with the debug keystore of the machine that builds them. A build you make can't be installed over an official one, and the other way round, because Android refuses an update signed with a different key. Uninstall first, or change the application id.

### Linux

The libraries, as the CI machine installs them on Ubuntu 24.04:

```bash
sudo apt-get install -y --no-install-recommends clang cmake ninja-build pkg-config zstd libgtk-3-dev liblzma-dev libstdc++-12-dev libepoxy-dev libegl-dev libgl-dev libwayland-dev wayland-protocols libxkbcommon-dev libasound2-dev libass-dev libfreetype-dev libfontconfig-dev libfribidi-dev libharfbuzz-dev libgnutls28-dev libpipewire-0.3-dev libva-dev libvdpau-dev libx11-dev libxext-dev libxrandr-dev libxss-dev libxpresent-dev libpulse-dev libdbus-1-dev libdrm-dev libgbm-dev liblcms2-dev libxcursor-dev libxi-dev libevdev-dev libdisplay-info-dev libmujs-dev liblua5.2-dev libsecret-1-dev libjsoncpp-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev gstreamer1.0-plugins-base gstreamer1.0-plugins-good desktop-file-utils file
```

Then fetch the pinned libmpv and build:

```bash
python3 scripts/fetch_linux_libmpv.py --dest libmpv-prefix
```

```bash
flutter build linux --release
```

Turning the bundle into an AppImage takes a few more steps (bundling libmpv and its libraries, making the torrent engine executable, running `linux/packaging/build-appimage.sh`). The Linux job in `.github/workflows/build.yml` has them in order and is the reference.

### macOS and iOS

The Apple builds get mpv through MPVKit, a Swift package. `flutter build` skips package updates, so the packages have to be resolved first:

```bash
flutter build macos --config-only --release
```

```bash
flutter build macos --release
```

For iOS, without signing:

```bash
flutter build ios --config-only --release --no-codesign
```

```bash
flutter build ios --release --no-codesign
```

Before either build, the torrent engine has to be unpacked from `packages/torrserver_flutter/binaries`. The macOS and iOS jobs in the workflow file show how, and how the disk image and the unsigned IPA are packaged.

### The workflow file

`.github/workflows/build.yml` builds every platform and was written for GitHub Actions. Nothing runs it on GitLab. It stays in the repository because it is the most exact description there is of how each platform is built, checked and packaged.

## If you fork it

You're welcome to — this project is one such fork itself. Two things to change first, so your build stands on its own:

1. **The update check.** Set `updateListAddresses` in `lib/data/server_config.dart` (the file you made from the example next to it; git ignores it, so your address stays on your machine too) to where your own signed list is published (Vesper Movies' points at its own GitHub releases — see `.github/workflows/build.yml`'s `release` job), and replace the public key in `lib/data/updates/update_signature.dart` with the public half of your own ECDSA P-256 key. `scripts/make_update.py` writes and signs the list. Left empty, the app never looks for an update.
2. **The name and the icon.** The code is GPL. The name and the mark are how people recognise a particular build, so give your fork its own, same as this one did.

## Writing a scraper plugin

A plugin is one JavaScript file that finds playable streams for a film or an episode. Vesper Movies downloads it from a repository (a `repo.json` on any web host) at Settings > Addons, runs it in a sandbox (QuickJS, JavaScriptCore on Apple devices, each in its own isolate), and asks it for streams alongside the other addons. The app ships no plugins of its own.

```json
{
  "name": "My plugins",
  "plugins": [
    { "id": "mysite", "name": "MySite", "version": "1", "note": "Films and shows",
      "types": ["movie", "tv"], "url": "plugins/mysite.js" }
  ]
}
```

A plugin defines a global `getStreams(query)` (it may be `async`), given `{ tmdbId, imdbId, type: 'movie'|'tv', isTv, title, originalTitle, year, titles, isAnime, season, episode }`, and returns an array (empty when the title isn't on the site):

```js
[{
  url: 'https://…',             // required, http(s) only
  type: 'hls' | 'dash' | 'mp4', // guessed from the URL when left out
  quality: '1080p', server: 'MySite Fast', label: undefined,
  audio: 'Hindi',               // optional: the language this link is dubbed in
  headers: { Referer: '…' }     // optional: sent with every request for this stream
}]
```

What a script can use: `http(url, {method, headers, body, timeout})` (never throws — a network error is `status: 0`), the usual JavaScript globals, `parseHtml`/`unescapeHtml` (a small HTML tree with CSS selectors), title-matching helpers (`searchBest`, `searchQueries`, `imdbMatches`, `rankMatches`, `parseTitle`...), `console.log` (goes to the plugin's log), and `crypto.subtle`/`crypto.getRandomValues`. Not available: a DOM, `fetch`, `require`/`import`, Node APIs, cookies between calls. The sandbox has no access to the app or its settings, and `http()` refuses localhost/private/link-local addresses, including after a redirect. A plugin gets about 20 seconds of computation and a memory cap where the engine can set one; QuickJS is an interpreter, so CPU-heavy code (hand-rolled crypto, many rounds) is tens of times slower than in Node.

A repository link can also be a **scraper list** (a `manifest.json` with a `scrapers` array — the format several other players use for community scrapers) or a **Vega provider** `manifest.json` (providers that browse a site rather than exposing `getStreams` directly, adapted automatically); both run in the same sandbox with the same limits. Some plugins also list titles to browse, the way a Stremio metadata addon does — their catalogs show as rows on Home and Discover, gated per repository in Settings > Addons > *Catalogs to browse*.

Full detail (the complete contract, scraper lists, Vega providers, comics, matching titles, running a plugin outside the app) lived in a longer, now-removed `lib/data/sources/plugins/README.md`; the engine itself is [`js_plugins.dart`](lib/data/sources/plugins/js_plugins.dart), a working example is [`lib/data/sources/plugins/example/`](lib/data/sources/plugins/example), and the Vega adapter's own build steps are in [`tool/vega_runtime/`](tool/vega_runtime) (`node build.mjs` after `npm install`, writes `assets/plugins/vega_runtime.js` and `scraper_runtime.js`).

## How the code is laid out

```
lib/
  main.dart            start-up
  core/                theme, layout rules, navigation
    logs/                the trouble logs
    platform/            which device this is (TV, phone, desktop) and how strong it is
  data/                everything the screens ask for
    server_config.example.dart   where a build's own server addresses go
    app_settings.dart    the settings
    net.dart             the HTTP client that gets through blocked DNS
    sync/                the sync source contract LAN sync builds on
    catalog/             TMDB and its genres
    sources/             a playable stream and where to ask for one: Stremio addons,
                         the built-in film sources, torrents, Knaben, the debrid providers
    playback/            watch progress, intro timings, the local relay, audio focus
    subtitles/           finding, decoding and styling subtitles
    anime/  manga/  music/  audiobooks/  live_tv/  downloads/
    lan_sync/            the LAN-only, no-server device-to-device sync
    trackers/            AniList, Simkl, Trakt, the outbox
    updates/             the update check and its signature
  dpad/                TV remote and keyboard navigation: where an arrow key goes, the focus ring
  media_servers/       Plex, Jellyfin and Emby: Vesper Movies' side on top, the server engine
                       underneath (media/, models/, services/, utils/, support/)
  mpv/                 the Dart side of the player
  screens/             one folder per section (home, details, player, live_tv, ...),
                         with the widgets only that section uses
  widgets/             shared pieces of interface; dialogs/ holds the shared pop-ups
  services/, models/   the IPTV, manga, music and audiobook backends
  utils/               the search ranking those backends use
packages/
  torrserver_flutter/        the torrent engine and its binaries
  screen_brightness_windows/ an empty stand-in (see below)
shared/                C++ shared by the native players
windows/runner/mpv/    the Windows player
windows/installer/     the Inno Setup script
windows/tool/          the patched-engine installer
linux/runner/mpv/      the Linux player, with the texture fallback
linux/packaging/       AppImage scripts
android/.../com/vyse/player/   the Android player
android/libass/        the subtitle renderer for the Android fallback player
ios/, macos/           the Apple players (Runner/MpvPlayer)
scripts/               release helpers
assets/                fonts, shaders, sounds, logos
branding/              the mark and the screenshots on this page
```

Notes for anyone reading the code:

- Code adapted from Plezy (see Credits) is kept close to the original so it can be compared and updated. What was added on top lives in `vesper_extras.dart`, `vesper_video.dart`, the `extras/` folder, the Linux texture fallback.
- `packages/screen_brightness_windows` is deliberately empty. The real plugin changes monitor brightness over DDC/CI, and on at least one monitor that restarted the screen. The stand-in keeps the dependency happy and does nothing.
- `packages/torrserver_flutter` embeds TorrServer (Go, GPL-3.0): a subprocess talking loopback HTTP everywhere except iOS, where it's linked straight into the app binary via `TorrServerKit.xcframework` and `dart:ffi` — which makes the iOS build a GPL-3.0 combined work, not mere aggregation (see `NOTICE.md`/`LICENSE-GPL3` in that package). `packages/vyse_usenet` is the same shape for Usenet playback: a small Go program (or library, where a platform starts no subprocesses of its own) that opens an NZB against your own providers and serves the video it contains as a plain seekable HTTP stream on `127.0.0.1` — nothing goes through any server of this project's, nothing is written to disk. `packages/vyse_whisper` wraps whisper.cpp (MIT, a git submodule) for automatic subtitle sync on Apple devices only; it's absent entirely on LG and Samsung builds.
- User-facing text is plain on purpose: short, specific, no exclamation marks. Keep it that way if you add any.
- On phones, sheets and pop-ups open on the root navigator. Otherwise the bottom bar covers them.

## Making a release

Pushing a tag like `v1.00.0` (matching `version:` in `pubspec.yaml`) builds the five main platforms plus whatever TV test builds the tag includes, and publishes a signed GitHub release by itself, with every file named so it's obvious which is which — see the `release` job in `.github/workflows/build.yml`. That needs an `UPDATE_SIGNING_KEY` secret (the private half of the ECDSA P-256 key whose public half is `updatePublicKey` in `lib/data/updates/update_signature.dart`) set on the repository; a missing or failing TV-platform build never blocks the release of the five main platforms.

The same thing can be done by hand, from a Windows PC:

1. Bump `version:` in `pubspec.yaml`, both parts. The part after `+` becomes Android's version code, and Android refuses a lower one.
2. Build each platform.
3. `python scripts/make_release.py` gathers what a Windows PC builds into `dist/<version>/`: the installer, the portable zip and the three APKs. It builds nothing and uploads nothing.
4. Upload the files somewhere with direct https links.
5. `python scripts/make_update.py <version> --notes "..." --file <platform> <built file> <link> ...` writes `latest.json` with each file's size and SHA-256 and signs it (ECDSA P-256). `--publish` puts the two files on the server.

The private half of the release key is not in this repository and never will be. It lives in the `UPDATE_SIGNING_KEY` repository secret (for the automated release) or on whichever PC makes a manual one. The public half is the constant `updatePublicKey` in the app.

## Finding problems

- **Frame timing.** Build with `--dart-define=VYSE_PERF=true` and the app writes one summary line per second to `vyse_perf.log` in the temp folder.
- **Music that won't play.** `vyse_music/music-log.txt` in the temp folder: one block per song, with what was asked for and what came back.
- **Subtitles that vanish or drift.** `vyse_subs/subtitle-log.txt` in the temp folder, one section per player session.
- **Windows renderer.** The app runs on Skia on Windows. Impeller made the home spotlight stutter, and the opt-out is in `windows/runner/main.cpp`.

## Help, bugs and ideas

[This project's issues](https://github.com/AroseEditor/Vesper-Movies/issues) are the way to reach me. For a bug, say which platform, which version (Settings, About) and what you were playing from: a built-in source, an addon, a torrent, a debrid link, live TV or your own server. Most problems turn out to depend on that.

Pull requests are welcome. Small and focused ones get looked at soonest.

## Credits

Vesper Movies stands on a lot of other people's work.

- **[VyseTV](https://gitlab.com/ayman707-ux/vysetv)** (GPL-3.0). Vesper Movies is a fork of it: nearly everything below was already credited there, and still is.
- **[Plezy](https://github.com/edde746/plezy)** (GPL-3.0), by edde746. VyseTV's player, its Plex, Jellyfin and Emby engine and the base of its TV remote navigation are adapted from Plezy: the Dart player in `lib/mpv`, the native players for every platform, the engine under `lib/media_servers`, and parts of `lib/dpad`. Neither VyseTV nor Vesper Movies is affiliated with Plezy or uses its name or logo.
- **[flutter-plezy](https://github.com/edde746/flutter-plezy)**, the patched Flutter engine for Windows, and **[mpv-build](https://github.com/edde746/mpv-build)**, the libmpv builds the players link against.
- **[mpv](https://mpv.io/)**, **FFmpeg** and **libass**, which do the actual playing.
- **[TorrServer](https://github.com/YouROK/TorrServer)** (GPL-3.0), by YouROK: the torrent engine.
- **PlayTorrio** (GPL-3.0): the anime sources, the built-in torrent search and the debrid providers were ported from it.
- **[nextlib](https://github.com/anilbeesetti/nextlib)** (GPL-3.0), by Anil Beesetti: the FFmpeg video decoder inside Media3 on Android TV, under `android/app/src/main/java/io/github/anilbeesetti` and `android/app/src/main/cpp/nextlib_ffvideo`.
- **[Metrolist](https://github.com/MetrolistGroup/Metrolist)** and its **InnerTubeX** library (GPL-3.0): the YouTube Music lookup (`lib/data/music/yt_audio.dart`) is translated from their Kotlin.
- **The Vyla SDK**: the film and TV sources were ported from its scrapers.
- **Anime4K**, **ArtCNN** and **NVIDIA Image Scaling**: the upscaling shaders in `assets/shaders`.
- **[TMDB](https://www.themoviedb.org/)**: the catalogue. This product uses the TMDB API but is not endorsed or certified by TMDB.
- **[AniList](https://anilist.co/)**: the anime catalogue and lists.
- **TheIntroDB**: intro and segment timings.
- **ESPN's public scoreboard**: fixtures and scores.
- **Flutter**, and every package in `pubspec.yaml`.

If something of yours is in here and isn't credited properly, tell me and I'll fix it.

## Disclaimer

Vesper Movies is a player and a browser. It doesn't host, store or distribute any video, music, books or streams. What it plays comes from sources on the internet, from your own servers, and from the addons, portals and playlists you add yourself. What you open with it, and whether that is allowed where you live, is up to you.

## Licence

Vesper Movies is free software, released under the GNU General Public License, version 3. The full text is in [LICENSE](LICENSE).

Copyright (C) 2026 hsuy.a.

This program is distributed in the hope that it will be useful, but without any warranty; without even the implied warranty of merchantability or fitness for a particular purpose. See the licence for details.

The parts that come from other projects keep their own copyright notices and licences. VyseTV, Plezy, TorrServer and PlayTorrio are GPL-3.0 as well, and `packages/torrserver_flutter` carries its own licence files and notice.
