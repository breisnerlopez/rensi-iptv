# Rensi IPTV — Privacy Policy

Last updated: 31 December 2026 · [Español](docs/PRIVACIDAD.md)

This policy describes Rensi IPTV 2.24 and later. Trakt, Google Drive and every other account integration are optional and off until you connect them.

Rensi IPTV is an open-source player for Android TV, Google TV and Android. It
plays the playlists you add; it does not include any content.

## In short

- Rensi has no servers and no user accounts of its own. Its developer does not
  receive your data.
- There is no analytics, no advertising and no automatic crash reporting.
- Your data is stored on your device. It leaves the device only to reach the
  services described below.
- Google Drive and Trakt are optional and stay off until you connect them.

## What is stored on your device

- **Your playlists**: addresses, user names and passwords, the downloaded catalogue
  and the TV guide.
- **Your activity**: watch history and positions, favourites, My list, reminders,
  recent searches and settings. "Your year" and the surprises are worked out on the
  device from that history each time you open them: they store nothing else and
  nothing leaves it.
- **Accounts and keys you add**: Trakt and Google sessions, and your own TMDB or
  OpenSubtitles key.
- **Files**: downloaded videos and subtitles, images, backups and a diagnostic log
  of up to 2 MB.

User names, passwords, account sessions, keys and the parental PIN are kept in the
system's secure storage, and so is the address of each playlist. The addresses of TV
guides, and those of the videos in an M3U playlist, may also contain your credentials:
those are in the app's private storage, which other apps cannot read but which Rensi
does not encrypt. Rensi is excluded from Android's own cloud backup and device transfer.

## What leaves your device, to whom and when

Any server the app connects to can see your IP address, as with any internet
connection. Each service below applies its own privacy policy.

### Your playlist provider

Rensi connects directly to the servers you configure (playlists, TV guides and
backups restored from a web address) to download the catalogue, the guide and
artwork, and to play. The provider receives your credentials and the requests for
whatever you play. Playlists may also point to images or videos on other servers.
Many providers do not offer HTTPS; with them this traffic, credentials included,
is not encrypted.

### TMDB (artwork and information)

To show artwork, synopses, cast and recommendations, Rensi sends
[TMDB](https://www.themoviedb.org/privacy-policy) titles, years or identifiers of
films and series in your playlists, your activity or videos you import, the text you
type in search, and the app language. It does not send your name, your credentials or the address
of your playlists. If you choose Google Drive videos, titles taken from their file
names are looked up too. This is part of how the app works and there is currently
no switch to turn it off.

### GitHub (updates)

By default, once a day, Rensi asks GitHub whether there is a new version. You can
change this to weekly or never. A new version is downloaded only if you ask for it.

### Trakt (optional)

Only if you connect your account:

- **Sent to Trakt**: which films and episodes you start, pause and finish, with
  progress and date; what you mark as watched or not watched; and what you add to or
  remove from My list. Before uploading what was already on the device, Rensi shows
  it to you and asks.
- **Read from Trakt**: your user name, watched history, positions and watchlist.
- **Never sent**: live TV, anything played in incognito mode, and titles in hidden,
  locked or adult categories.

If you turn off "Send what I watch to Trakt" in Settings → Trakt, Rensi only receives:
it sends no activity to your account, and what you watch meanwhile is not sent later. If
your account was already connected in 2.24.0 with the option to record what you watch
turned off, updating to 2.24.1 or later leaves Rensi in this receive-only mode. Each kind
of sync can also be turned off separately. "Disconnect" removes the
session from the device and asks Trakt to revoke it. What was already sent stays in
your Trakt account, where you can delete it. See
[Trakt's privacy policy](https://trakt.tv/privacy).

### Google Drive (optional)

Only if you connect your account. There are two separate permissions:

1. **Backups** (`drive.file`): Rensi can only see and manage the files it creates.
   It keeps backups, labelled with your device's name, in a "Rensi IPTV" folder in
   your Drive. Automatic Drive backup is
   off until you turn it on. An optional preview feature syncs favourites, My list,
   history and settings between your devices through a file in the same folder.
   That file is not encrypted and contains no credentials or playlist addresses.
2. **Your videos**: either `drive.file`, limited to the videos and folders you pick
   in Google's own picker, or, if you prefer, `drive.readonly`, which lets Rensi read
   your whole Drive. Rensi uses it to list and play your videos and their subtitles.
   It never changes or deletes them, although Google's `drive.file` permission would
   technically allow it for the items you pick. Listing whole folders needs
   the permission to read your entire Drive (`drive.readonly`), which is requested only
   if you choose it.

Rensi also reads the email address or name of the connected account to show you
which one is in use.

**Use of Google data.** Google data is used only for the features above. It is
stored on your device and is not sent to the developer, sold, used for advertising,
used to train artificial intelligence models or read by people. The only information
derived from it that goes to third parties is the title of a video, taken from its
file name: to TMDB to find its artwork and, only if you use them, to Trakt
(what you watch) and OpenSubtitles (subtitle search).

Rensi IPTV's use and transfer to any other app of information received from Google
APIs will adhere to the
[Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy),
including the Limited Use requirements.

"Unlink" removes the permission from that device. To withdraw it for all your
devices, use the revoke option in Rensi or
[your Google Account](https://myaccount.google.com/permissions). Your files stay in
your Drive until you delete them.

### OpenSubtitles (optional)

If online subtitle search is available and you use it, OpenSubtitles.com receives the
title or identifier, season, episode and subtitle languages.

### The assistant (optional)

It is off until you enter your own DeepSeek or ChatGPT (OpenAI) key in Settings →
Accounts → Assistant. When you ask it something, Rensi sends the service you chose only
what is needed to answer that request, out of this list:

- your request, as you say or type it;
- from your catalogue: titles, genres, years, ratings, language and running time, and a
  title's details when looked up (plot, cast, director and release date);
- category names from your playlist, up to 60. Your provider writes them;
- what you have watched and how far, the last watched episode of a series, what you
  saved to My List and the titles on your wish list;
- the name and value of your settings, except parental-control ones, which are not sent;
- how many playlists you have and of which kind, never their names;
- the app language, whether it is a TV or a phone, and the date.

Anything you have hidden or protected with the PIN (categories, channels and their
titles) is never sent, not even after you enter the PIN: the PIN lets you see it on
screen, not send it out. Your playlist address, username, password, playlist name, video
addresses and PIN are not sent. Your latest requests (up to 6) are stored only on the
device so you can repeat them, are not included in the backup and are deleted with
"Clear conversation"; answers are not stored. When you enter the key from your phone, it
travels to the TV over your home network, unencrypted inside that network. The daily request counter stays on the device. The key is stored only on that
device, is not included in backups or diagnostics, and you can remove it at any time. The
service bills its use separately and handles what it receives under its own policy:
[DeepSeek](https://www.deepseek.com/privacy) or [OpenAI](https://openai.com/policies/privacy-policy).

### Your home network

- **Casting**: your phone finds and controls your TV directly over your local
  network, without going through the internet. A TV that accepts casting announces its
  name, an identifier and its local address on that network. The phone sends the TV
  what to play, including the video address, which may contain your credentials.
  The control connection is encrypted; a video file sent from the phone itself is
  not.
- **History between your devices**: when a paired phone and TV connect, they exchange
  over that encrypted connection which films and episodes you have started and how far
  you got, so you can continue on either one. From version 2.24.2, neither the phone nor
  the TV includes titles in hidden, locked or adult categories. In 2.24.1 and earlier the
  phone does include them. What a TV received before stays on it until you delete it, for
  example by clearing the history on that TV.
- **Keeping playback going without the phone**: off by default. If you turn it on and
  accept it for a TV, that TV stores your provider credentials in its secure storage.
  You can make it forget them; the TV deletes them the next time the phone connects
  to it.
- **Set-up, backup transfer and reports by QR code**: the app opens a temporary page
  on your local network while the screen is open. That page is not encrypted, so use
  it on a network you trust.

### Your device's system and other apps

- On Android TV, Rensi can publish titles and artwork from your playlists, and what you
  were watching, on the home screen. You can turn this off in Settings. Titles are also
  available to the system's search. Hidden and locked titles are left out.
- Voice search asks for the microphone permission only when you start it; if you never use
  it, it is never requested. Your device's speech service (usually Google's) listens and
  turns your voice into text under its own policy, and may send the audio to its servers.
  Rensi does not receive, record or store the audio: it receives only the text and treats
  it like text you type in search.
- When you press Trailer, Rensi asks YouTube (Google) whether the video still exists,
  sending only the video's identifier, and then opens YouTube with that video or with a
  search for the title and year.
- When you open a trailer, share something or play in another app, that app receives
  what it needs; an external player receives the video address, which may contain your
  credentials.
- The phone-state permission is used only to pause casting during a call. Rensi does
  not read numbers or call history.

## Backups

| Backup | What it contains |
|---|---|
| With a password (device or Drive) | Playlists with their credentials, settings, favourites, history, reminders, the Trakt session, your keys and a hash of the PIN. Encrypted with AES-256. Without the password it cannot be restored |
| On the device, without a password | The same, **unencrypted**. The app warns you. Anyone who opens the file can read your credentials |
| Sent out of the device without a password (Google Drive, your phone, another app) | Playlist names, settings, favourites, history and reminders, unencrypted. No credentials, account sessions or PIN |
| "Send my settings to the TV", from your phone to a paired TV | The same as a backup with a password: playlists with their credentials, settings, favourites, history, reminders, the Trakt session, your TMDB and OpenSubtitles keys and a hash of the PIN. It needs no password: it travels over your local network encrypted with AES-256, only when you ask for it, and is saved on the TV once it is accepted there |

The permission for Google Drive is not included in any backup.

Rensi makes a weekly automatic backup on the device, without a password, and keeps the
last five. It is on by default and can be turned off. On phones and TVs it goes to the
Downloads folder unless you choose another place, so **it remains after uninstalling
the app** and other apps with access to that folder may read it. If Android does not
allow writing there, it goes to the app's own folder, which is deleted on uninstall. On
some devices, mainly TVs, each backup in Downloads has a second copy with the same
content, ending in `.srt`, in the "Para reinstalar" subfolder, so that it can be found
after reinstalling.

## Diagnostics

The diagnostic log stays on the device. Rensi removes known credentials, servers and
addresses from it as it is written. A report leaves the device only if you export it
or open it in GitHub, where issues are public: read it before you publish it.

## Parental control and children

The PIN locks categories and settings on the device. It is stored as a salted hash,
never as the number itself. It is a barrier for the home, not strong encryption. If
you forget it, the way out is to clear the app's data.

Rensi is not directed at children under 13. The developer does not knowingly collect
data from children, or from anyone else.

## How to delete your data

- **A playlist**: deleting it also deletes its credentials, catalogue, history,
  favourites and downloads.
- **History**: Settings → Clear all history.
- **Trakt and Google Drive**: disconnect them in Settings. Delete what is already in
  those services from the services themselves.
- **Everything on the device**: clear the app's data in Android settings, or uninstall
  Rensi. Then delete any backup or report you saved outside the app, including the
  "Rensi" folder in Downloads.

The developer holds no data about you, so there is nothing to request or delete
on that side.

## Changes and contact

Changes are published in this file with a new date; its
[history](https://github.com/breisnerlopez/rensi-iptv/commits/main/PRIVACY_POLICY.md) is
public. For questions, [open an issue](https://github.com/breisnerlopez/rensi-iptv/issues).
Issues are public: do not include passwords or playlist addresses.

## Third-party notices

This product uses the TMDB API but is not endorsed or certified by TMDB.

Rensi IPTV uses Trakt but is not endorsed or certified by Trakt.
