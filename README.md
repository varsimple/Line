<p align="center">
  <img src="Line/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" height="96" alt="Line app icon">
</p>

# Line

A native iPhone music player built with SwiftUI. Discover music through VK and keep your favorites, playlists and downloaded collection on your device.

**Version 0.0.3 (unreleased) · iOS 17.4+ · Swift 5 · SwiftUI · AVFoundation**

The app currently has a Russian-language interface. This repository's documentation is in English.

## Features

- **Local library:** import audio from Files, favorite tracks, and create playlists.
- **Favorites first:** the Music tab opens Favorites by default. Change track order using the three-dot handle or the Move Up / Move Down menu actions.
- **Overview:** personal recommendation cards, VK Mix, charts and discovery sections. Open a card to load its track list; the overview does not expand every list in the feed.
- **Dedicated search:** VK popularity-ordered track results, separate release/user-playlist categories and independent pagination; local library search remains available.
- **Genres:** searchable multi-selection with custom names and frequent choices; matching VK collections provide tracks in their author’s order, with a visible source label. This is not a global genre popularity chart. Tracks, albums and playlists stay in their respective result categories.
- **Discovery:** start a personal mix or a track-based mix from a song's menu.
- **Artists and releases:** browse artist tracks and releases separately, with pagination and album metadata lookup.
- **Offline collection:** liking a track adds it to local Favorites and queues a download. Audio, artwork and metadata are stored locally.
- **Playback:** mini/full players with buffer progress, preparation of the next two tracks, shuffle without repeats within a cycle, retryable unavailable media, seeking, background audio and lock-screen commands.
- **Equalizer:** persistent ten-band controls, fourteen presets and −12 to +12 dB preamp from the full player; iOS 27+ supports both downloaded and streaming HLS audio through the native audio tap.
- **Listening profile:** local listening totals, track/artist rankings, selectable periods and tappable charts. Available VK lyrics can be opened from the player.
- **Mac companion:** a menu-bar **L** app can rebuild, sign and reinstall Line on a paired iPhone over Wi-Fi every three days.

**VK library sync:** new hearts add VK tracks to your VK music; removing a heart removes the linked copy. A persistent account-scoped queue retries failed changes. VK CAPTCHA/validation opens a manual verification screen, after which pending work resumes. Music → profile → Music and VK sync provides migration of existing favorites and confirmed cleanup of music on the VK page. The integration uses unofficial web endpoints, which may change.

## Run on your iPhone

1. Open `Line.xcodeproj` in Xcode.
2. Select your development team under **Signing & Capabilities**. Use a unique bundle identifier if needed.
3. Select your paired iPhone and run the app.
4. Open **Overview** (`Обзор`), connect VK, sign in on the embedded VK page, then tap **I've signed in — continue** (`Я вошёл — продолжить`).

To regenerate the Xcode project after adding source files:

```sh
xcodegen generate
```

You can also use Line with imported audio without connecting VK. See [Setup](docs/SETUP.md) for signing, Wi-Fi pairing and the optional Mac companion.

## How it works

Overview and chart metadata are cached per VK account and refreshed without clearing existing results. Context-specific shimmer placeholders cover initial loads. Each bottom tab returns to its root when tapped.

The iOS app talks directly to VK and plays audio through AVPlayer. A read-method allowlist prevents library mutations. WebKit stores the web session; Keychain stores the session credentials. Favorites, playlist order, downloaded-file references and music relationships are persisted in the app's local library.

Overview, search and collection pages have separate loading responsibilities. Search cancels stale requests, while collection pages load their own continuation when scrolled. See [Architecture](docs/ARCHITECTURE.md).

## Documentation

| Document | Contents |
| --- | --- |
| [Implemented features](docs/FEATURES.md) | Current behavior, verification and known gaps |
| [Architecture](docs/ARCHITECTURE.md) | Components, data flow, storage and pagination |
| [Setup](docs/SETUP.md) | iPhone setup, signing and Mac updater configuration |
| [Testing](docs/TESTING.md) | Build commands, checks and manual scenarios |
| [Changelog](CHANGELOG.md) | Initial public snapshot |

## Checks

```sh
swiftc Line/Models.swift Line/VKCatalogParser.swift Tests/CatalogChecks.swift -o /tmp/line-catalog-checks
/tmp/line-catalog-checks

swiftc MacUpdater/UpdateSchedule.swift Tests/UpdateScheduleChecks.swift -o /tmp/line-schedule-checks
/tmp/line-schedule-checks
```

Build for the iOS Simulator SDK without signing:

```sh
xcodebuild -project Line.xcodeproj -scheme Line \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/line-build CODE_SIGNING_ALLOWED=NO build
```

## Current limitations

- VK availability and response formats depend on its web service and the signed-in account.
- The queue and playback position are not restored after restarting the app.
- Exporting audio with rewritten embedded tags is not implemented; Line keeps metadata in its own library.
- HLS download support is implemented but needs broader device testing. The verified download scenario used a direct audio file.
- Free development-profile renewal still depends on Xcode and Apple's account services. The companion verifies that the profile expiration actually advances and displays any failure. It rebuilds the configured local checkout; it does not fetch changes from GitHub.

## Project assets and references

The app icon was generated with the built-in image generation tool. Its source and prompt are in [Design](Design/). `TestAudio/` contains an original synthesized test track, not music fetched from VK.

VK web-request formats were researched using [Audiopad](https://github.com/vissh/vkui-audiopad) and [SoundHub VK](https://github.com/WebSofter/soundhub_vk). Line's native Swift client is implemented in this repository. Line is an independent project and is not affiliated with VK.
