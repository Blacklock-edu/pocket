# Pocket

Two native iPhone apps built from this repo, replacing the separate web apps.

**Pocket** (`edu.blacklock.pocket`): Videos, Music, Settings.

| Tab | Was | What it does |
|---|---|---|
| **Videos** | quiettube-plus / quiettube-phone | Talks to YouTube directly from the phone (no server, no Tailscale, no userscript). Native player with AirPlay and Picture in Picture. Quality menu (Auto, 144p–2160p, Sound only) with Wi-Fi and mobile-data defaults. Keeps playing with the screen off. **Downloads** (480/720/1080p, or audio only) play offline. SponsorBlock, chapters, comments, Up next, watch later, history, resume position. |
| **Music** | offline-music | Spotify-style library (recent albums, Albums / Songs / Artists, album and artist pages tinted by their artwork, per-song artwork, Play next / Add to queue) over real files in Files › On My iPhone › Pocket › Music. Native lock-screen controls. Import files or album folders, share audio from any app, or drop folders into the `Import` folder. |
| **Settings** | | Accent colour, playback and quality options, SponsorBlock per category, YouTube sign-in and channel, followed channels, storage, debug log. |

**Tools** (`edu.blacklock.tools`): one tab per tool.

| Tab | Was | What it does |
|---|---|---|
| **Koine** | koine | Koine Greek by NT word frequency: lessons, FSRS reviews, readable verses with tap-for-gloss, IPA (modern/Erasmian), spoken by the iPhone's Greek voice. Fully offline. |
| **Earwise** | earwise | Native, styled like the web version (same fonts, note colours, piano, panels), with its own synth on AVAudioEngine. |
| **Remote** | claude-remote | Native terminal (SwiftTerm) for Claude Code tmux sessions over Tailscale. Needs the claude-remote server on the computer. |
| **Prompter** | camera-prompter | Teleprompter camera with voice follow (SpeechAnalyzer on iOS 26+). |

These tools used to live inside Pocket. To move their data: Pocket › Settings › Tools app › **Prepare data**, then Tools › **Import** (offered on first launch).

Music and video share one player, so there is a single Now Playing session and one set of lock-screen and AirPods controls.

## Install

Every push to `main` is built by GitHub Actions on macOS. The unsigned `Pocket.ipa` and `Tools.ipa` are attached to the [`latest` release](../../releases/tag/latest).

SideStore source with both apps (updates show up in SideStore):

```
https://github.com/Blacklock-edu/pocket/releases/download/latest/source.json
```

Install it with **SideStore** (refreshes itself on the phone, no computer needed after setup), **AltStore**, or **Sideloadly**. These sign it with your Apple ID. With a free Apple ID the signature lasts 7 days, so SideStore or AltStore's background refresh is what removes the weekly reinstall. Updating to a new build keeps your data, as long as the bundle IDs stay the same. With a free Apple ID you can have 3 sideloaded apps active at once (SideStore counts as one).

## YouTube account

Settings › YouTube account › **Sign in to YouTube** opens Google's sign-in page in the app. If Google refuses it, export `cookies.txt` for youtube.com from a desktop browser (for example the same one quiettube-plus used) and pick it with **Import cookies.txt**. Cookies stay in the app's private storage and are only sent to youtube.com. Playback and downloads never use the account.

After signing in, Settings › YouTube account › **Channel** switches between your main channel and brand-account channels, for their subscriptions and recommendations.

Followed channels work without signing in (they use RSS). You can also import Google Takeout's `subscriptions.csv`.

## Build locally (macOS)

```sh
brew install xcodegen
xcodegen generate
open Pocket.xcodeproj
```

## Licenses

Koine data: SBLGNT text (SBL), MorphGNT (CC BY-SA 3.0), Dodson glosses (CC0), Meta MMS-TTS Greek voice (CC BY-NC 4.0, non-commercial). Prompter Cam and Earwise fonts: SIL OFL (licences in `Resources/Fonts`). Terminal: SwiftTerm (MIT).
