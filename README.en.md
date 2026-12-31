<div align="center">

<img src="docs/marca/logo.png" alt="Rensi IPTV" width="112" />

# Rensi IPTV

**Your IPTV playlists as a film library, on the TV and on your phone.**

[![Latest release](https://img.shields.io/github/v/release/breisnerlopez/rensi-iptv?label=release&color=B04C2E)](https://github.com/breisnerlopez/rensi-iptv/releases/latest)
[![License](https://img.shields.io/badge/license-MIT-332C25)](LICENSE)

[Español](README.md) · **English**

</div>

Rensi is an open source player for **Android TV, Google TV and Android**. It opens
your Xtream Codes and M3U playlists and lays them out with artwork, detail pages and
"Continue watching". Everything works with the TV remote, and everything works by touch.

> **Rensi does not include any content.** It plays the playlists you add; it does not
> ship, host or sell channels, movies or series.

<img src="docs/screenshots/tv-inicio.png" alt="Home on the TV" />

| | |
|:---:|:---:|
| <img src="docs/screenshots/tv-peliculas.png" alt="Movies" /> | <img src="docs/screenshots/tv-en-vivo.png" alt="Live TV" /> |

*Screenshots use an invented catalogue: none of those titles or channels exist.*

## What it does

**On the TV and on your phone**
- **Xtream Codes** and **M3U/M3U8** playlists, several at once.
- Movies, series and live TV, with search across every playlist.
- Artwork, synopses, cast and ratings from **TMDb**.
- **Continue watching**, history and **My list** shared by all your sources.
- A **libmpv** player with hardware decoding; audio, subtitles, speed and picture
  format within reach.
- Programme guide and programme reminders.
- **Backups** in a file encrypted with your password.

**Made for the TV**
- Everything is reachable with the D-pad, OK and BACK. Remote buttons can be changed.
- Its own rows and "Continue watching" on the Google TV home screen.

**Made for the phone**
- **Send to your TV** over your own network, with no account or cloud: pair once with a PIN.
- **Downloads** for offline viewing.

**Optional, if you connect them**
- **Trakt**, to keep track of what you watch.
- **Google Drive**, for your backup and your own videos. This is an advanced feature:
  Google shows an "unverified app" notice and caps the total number of accounts.

No telemetry and no ads. [Privacy policy](PRIVACY_POLICY.md).

## Install

Get the APK from [Releases](https://github.com/breisnerlopez/rensi-iptv/releases/latest):
`arm64-v8a` for phones, `armeabi-v7a` for most TVs. Android 7.0 or later.

- Works with [Obtainium](https://github.com/ImranR98/Obtainium): add this repository's address.
- On a TV, use a downloader app or `adb install -r <file>.apk`.
- Rensi is not on Google Play yet. Google is starting to require
  [developer verification](https://developer.android.com/developer-verification/guides/faq)
  for apps from outside the store, with a worldwide rollout announced for 2027.
  Installing over ADB will keep working.

SHA-256 fingerprint of the certificate that signs the APKs:

```
3D:D8:EB:6F:F9:8D:78:BA:57:F1:D2:29:C8:66:51:02:B4:C4:48:3A:46:6E:9D:AF:FF:CE:73:7D:50:3C:F4:A9
```

## Get started

1. Open Rensi and choose **Xtream** (server, user name and password) or **M3U**
   (address or file).
2. Wait for the playlist to be read, then browse.

## Languages

Spanish and English are reviewed. Arabic, Chinese, French, German, Hindi, Portuguese,
Russian and Turkish are **machine translated**: [corrections are welcome](CONTRIBUTING.md).

## Development

Flutter, with Drift (SQLite), media_kit (libmpv) and a native Kotlin part for the video
plane and the Google TV home screen.

```bash
tool/bootstrap.sh
flutter run
flutter build apk --release --split-per-abi
```

## Credits and third-party services

- **[TMDB](https://www.themoviedb.org/)** (artwork and information): “This product uses
  the TMDB API but is not endorsed or certified by TMDB.”
- **[Trakt](https://trakt.tv/)** (optional): “Rensi IPTV uses Trakt but is not endorsed
  or certified by Trakt.”
- **Google Drive**, **OpenSubtitles** (optional) and **GitHub** (updates).

What each one receives and when: [privacy policy](PRIVACY_POLICY.md).

## License

Rensi is released under the [MIT license](LICENSE). It is a fork of
[Another IPTV Player](https://github.com/bsogulcan/another-iptv-player) by
[@bsogulcan](https://github.com/bsogulcan), whose copyright notice is kept.

Third-party software and fonts, with their licenses and source code, are listed in
[NOTICE](NOTICE) and inside the app, under About → Licenses. libmpv and FFmpeg are
distributed under the LGPL.

Rensi is not affiliated with any IPTV provider. You are responsible
for having the right to watch what you play. For any claim,
[open an issue](https://github.com/breisnerlopez/rensi-iptv/issues).

The Trakt integration is optional and off until you connect your account. **Rensi IPTV uses Trakt but is not endorsed or certified by Trakt.**

What leaves the device, to whom and when: [Privacy policy](PRIVACY_POLICY.md) · [Política de privacidad](docs/PRIVACIDAD.md).
