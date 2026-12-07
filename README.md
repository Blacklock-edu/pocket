# Pocket

One iPhone app with a tab bar, replacing four separate web apps:

| Tab | Was | What's new as a native app |
|---|---|---|
| **Videos** | quiettube-plus / quiettube-phone | Talks to YouTube directly from the phone (no server, no Tailscale, no userscript). Native player with AirPlay and Picture in Picture. Keeps playing with the screen off. **Downloads** (video at 480/720/1080p, or audio only) keep going with the app closed and play offline. SponsorBlock, chapters, comments, Up next, watch later, history, resume position. |
| **Music** | offline-music | Real files in Files › On My iPhone › Pocket › Music, not browser storage that iOS can wipe. Reads title, artist, album and artwork tags. Native lock-screen controls, so next and previous always work. Import files or album folders, share audio from any app, or drop folders into the `Import` folder. |
| **Ear** | earwise | Bundled and works offline. Plays even with the silent switch on. Progress is backed up by the app. |
| **Settings** | | Accent colour, playback options, SponsorBlock per category, YouTube sign-in, followed channels, storage, debug log. |

Music and video share one player, so there is a single Now Playing session and one set of lock-screen and AirPods controls.

## Install

Every push to `main` is built by GitHub Actions on macOS. The unsigned `Pocket.ipa` is attached to the [`latest` release](../../releases/tag/latest).

Install it with **SideStore** (refreshes itself on the phone, no computer needed after setup), **AltStore**, or **Sideloadly**. These sign it with your Apple ID. With a free Apple ID the signature lasts 7 days, so SideStore or AltStore's background refresh is what removes the weekly reinstall. Updating to a new build keeps your data, as long as the bundle ID (`edu.blacklock.pocket`) stays the same.

## YouTube account

Settings › YouTube account › **Sign in to YouTube** opens Google's sign-in page in the app. If Google refuses it, export `cookies.txt` for youtube.com from a desktop browser (for example the same one quiettube-plus used) and pick it with **Import cookies.txt**. Cookies stay in the app's private storage and are only sent to youtube.com. Playback and downloads never use the account.

Followed channels work without signing in (they use RSS). You can also import Google Takeout's `subscriptions.csv`.

## Build locally (macOS)

```sh
brew install xcodegen
xcodegen generate
open Pocket.xcodeproj
```
